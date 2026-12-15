import Foundation
@testable import SkillsBar
import XCTest

private actor DelayedEvidence {
    private var callbacks: [DashboardDataSource.LocalEvidenceUpdate] = []

    func load(_ update: @escaping DashboardDataSource.LocalEvidenceUpdate) -> SkillDashboard {
        callbacks.append(update)
        return Self.dashboard("final-\(callbacks.count)")
    }

    func replay(_ index: Int) async {
        await callbacks[index](Self.dashboard("late-\(index)"))
    }

    private static func dashboard(_ name: String) -> SkillDashboard {
        var value = SkillDashboard.reviewFixture
        value.displayName = name
        value.repoPath = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        return value
    }
}

final class DashboardRefreshTests: XCTestCase {
    @MainActor
    func testDelayedLocalEvidenceCannotReplaceFinalEvidence() async {
        let delayed = DelayedEvidence()
        let source = DashboardDataSource(environment: [:], progressiveLoadAsync: { await delayed.load($0) })
        let model = DashboardModel(autorefresh: false, source: source, inventory: { _ in [] })
        await model.refresh()
        await model.refresh()
        XCTAssertEqual(model.dashboard.displayName, "final-2")
        for index in [0, 1] {
            await delayed.replay(index)
            XCTAssertEqual(model.dashboard.displayName, "final-2")
        }
    }

    func testMissingSelectionAllowsFallbackOnRetry() {
        var order = DashboardRefreshOrder()
        order.select("B")
        let missing = order.begin()
        XCTAssertEqual(order.accept(.local("A"), from: missing), .ignore)
        XCTAssertEqual(order.accept(.final("A"), from: missing), .finishWithoutPublishing)

        let retry = order.begin()
        XCTAssertEqual(order.accept(.final("B"), from: missing), .ignore)
        XCTAssertEqual(order.accept(.local("A"), from: retry), .publish)
        XCTAssertEqual(order.accept(.final("A"), from: retry), .publish)
    }

    func testCompletedSelectionAllowsFallbackOnNextRefresh() {
        for progressive in [false, true] {
            var order = DashboardRefreshOrder()
            order.select("A")
            let selected = order.begin()
            if progressive {
                XCTAssertEqual(order.accept(.local("A"), from: selected), .publish)
            }
            XCTAssertEqual(order.accept(.final("A"), from: selected), .publish)

            let fallback = order.begin()
            XCTAssertEqual(order.accept(.local("A"), from: selected), .ignore)
            XCTAssertEqual(order.accept(.local("B"), from: fallback), .publish)
            XCTAssertEqual(order.accept(.final("A"), from: selected), .ignore)
            XCTAssertEqual(order.accept(.final("B"), from: fallback), .publish)
        }
    }

    func testGeneratedSelectionInterleavings() {
        let late: [DashboardRefreshOrder.Update] = [.local("A"), .final("A"), .failure, .local("B"), .final("B")]
        for choices in [["B"], ["B", "A"], ["A"], ["B", "C", "B"]] {
            for first in late {
                for second in late {
                    checkOrdering(choices, late: [first, second])
                }
            }
        }
    }

    private func checkOrdering(_ choices: [String], late: [DashboardRefreshOrder.Update]) {
        var order = DashboardRefreshOrder()
        order.select("A")
        let old = order.begin()
        for path in choices { order.select(path) }
        for event in late { XCTAssertEqual(order.accept(event, from: old), .ignore) }
        let current = order.begin()
        let path = choices.last ?? "A"
        XCTAssertEqual(order.accept(.local("unrelated"), from: current), .ignore)
        XCTAssertEqual(order.accept(.local(path), from: current), .publish)
        for event in late { XCTAssertEqual(order.accept(event, from: old), .ignore) }
        XCTAssertEqual(order.accept(.final(path), from: current), .publish)
        for event in late { XCTAssertEqual(order.accept(event, from: current), .ignore) }
    }

    func testUnpinnedLocalResultBindsTheFinalAndFailureClosesPublication() {
        var order = DashboardRefreshOrder()
        let first = order.begin()
        XCTAssertEqual(order.accept(.local("A"), from: first), .publish)
        XCTAssertEqual(order.accept(.final("B"), from: first), .finishWithoutPublishing)
        XCTAssertEqual(order.accept(.local("A"), from: first), .ignore)
        let retry = order.begin()
        XCTAssertEqual(order.accept(.failure, from: retry), .publish)
        XCTAssertEqual(order.accept(.local("A"), from: retry), .ignore)
    }

    @MainActor
    func testSupersededFailureCannotClearPendingSelection() async throws {
        typealias Request = (DashboardDataSource.LocalEvidenceUpdate, CheckedContinuation<SkillDashboard, Error>)
        let (requests, sender) = AsyncStream<Request>.makeStream()
        let source = DashboardDataSource(environment: [:], progressiveLoadAsync: { update in
            try await withCheckedThrowingContinuation { reply in
                sender.yield((update, reply))
            }
        })
        let model = DashboardModel(autorefresh: false, source: source, inventory: { _ in [] }, saveSelection: { _ in })
        let refresh = Task {
            defer { sender.finish() }
            await model.refresh()
        }
        var iterator = requests.makeAsyncIterator()
        let first = await iterator.next()
        model.selectSkill(path: "B")
        model.selectSkill(path: "C")
        first?.1.resume(throwing: CocoaError(.fileReadUnknown))
        let next = await iterator.next()
        XCTAssertEqual(model.pendingSelectionPath, "C")
        XCTAssertFalse(model.hasLoadedEvidence)
        var value = SkillDashboard.reviewFixture
        value.repoPath = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        value.fleet.selectedSkillPath = "C"
        next?.0(value)
        XCTAssertNil(model.pendingSelectionPath)
        first?.0(.reviewFixture)
        XCTAssertEqual(model.dashboard.fleet.selectedSkillPath, "C")
        next?.1.resume(returning: value)
        await refresh.value
        first?.0(.reviewFixture)
        XCTAssertEqual(model.dashboard.fleet.selectedSkillPath, "C")
        XCTAssertNil(model.pendingSelectionPath)
        XCTAssertFalse(model.isRefreshing)
    }

    @MainActor
    func testSelectionInvalidatesSuspendedInventory() async {
        let (requests, sender) = AsyncStream<CheckedContinuation<[String], Never>>.makeStream()
        let source = DashboardDataSource(environment: [:], liveLoadAsync: { .reviewFixture })
        let model = DashboardModel(autorefresh: false, source: source, inventory: { _ in
            await withCheckedContinuation { sender.yield($0) }
        }, saveSelection: { _ in })
        let refresh = Task {
            defer { sender.finish() }
            await model.refresh()
        }
        var iterator = requests.makeAsyncIterator()
        let old = await iterator.next()
        model.selectSkill(path: "B")
        old?.resume(returning: ["obsolete"])
        await refresh.value
        XCTAssertTrue(model.availableSkillPaths.isEmpty)
        XCTAssertNil(model.pendingSelectionPath)
    }
}
