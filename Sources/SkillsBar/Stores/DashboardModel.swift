import Foundation
import OSLog
import Darwin

private let refreshLogger = Logger(
    subsystem: Bundle.main.bundleIdentifier ?? "local.jscraik.skillsbar",
    category: "Refresh"
)

@MainActor
final class DashboardModel: ObservableObject {
    @Published var dashboard: SkillDashboard
    @Published var isRefreshing = false
    @Published private(set) var pendingSelectionPath: String?
    @Published private(set) var hasLoadedEvidence: Bool
    @Published private(set) var availableSkillPaths: [String] = []
    private let refreshIntervalNanoseconds: UInt64 = 5 * 60 * 1_000_000_000
    // Scans can traverse every supporting file beside SKILL.md. Poll at a
    // calm cadence and move that work off the main actor so an open menu stays
    // responsive while local evidence is changing.
    private let sourceChangePollNanoseconds: UInt64 = 750_000_000
    private let sourceChangeDebounceNanoseconds: UInt64 = 350_000_000
    private var refreshLoopTask: Task<Void, Never>?
    private var sourceChangeTask: Task<Void, Never>?
    private var sourceChangeDebounceTask: Task<Void, Never>?
    private var observedSkillDirectory: String?
    private var observedSkillSourceSignature: String?
    private var refreshQueued = false
    private var order = DashboardRefreshOrder()
    private let inventory: (URL) async -> [String]
    private let saveSelection: (String) -> Void
    private let source: DashboardDataSource

    init(
        dashboard: SkillDashboard? = nil,
        autorefresh: Bool = true,
        source: DashboardDataSource = DashboardDataSource(),
        inventory: @escaping (URL) async -> [String] = DashboardModel.discoverPaths,
        saveSelection: @escaping (String) -> Void = {
            UserDefaults.standard.set($0, forKey: DashboardLoader.selectedSkillDefaultsKey)
        }
    ) {
        self.inventory = inventory
        self.saveSelection = saveSelection
        self.source = source
        self.dashboard = dashboard ?? source.initialDashboard
        self.hasLoadedEvidence = dashboard != nil || source.usesReviewFixture
        if autorefresh && !source.usesReviewFixture {
            Task { await refresh() }
            startRefreshLoop()
            startSourceChangeObserver()
        }
    }

    deinit {
        refreshLoopTask?.cancel()
        sourceChangeTask?.cancel()
        sourceChangeDebounceTask?.cancel()
    }

    var menuTitle: String {
        return "Skills SDK"
    }

    func refresh() async {
        guard !isRefreshing else {
            refreshQueued = true
            return
        }
        isRefreshing = true
        defer { isRefreshing = false }
        repeat {
            refreshQueued = false
            let request = order.begin()
            await loadEvidence(for: request)
        } while refreshQueued
    }

    private func loadEvidence(for request: UUID) async {
        let start = Date()
        refreshLogger.info("Evidence refresh started")
        do {
            let result = try await source.load { [weak self] local in
                self?.publishLocal(local, request: request, start: start)
            }
            switch order.accept(.final(result.fleet.selectedSkillPath), from: request) {
            case .ignore:
                return
            case .publish:
                publish(result)
            case .finishWithoutPublishing:
                pendingSelectionPath = nil
                return
            }
            await updateInventory(for: request, root: URL(fileURLWithPath: result.repoPath))
            guard order.generation == request else { return }
            refreshLogger.info("Evidence refresh completed in \(Int(-start.timeIntervalSinceNow * 1_000), privacy: .public) ms")
        } catch {
            guard order.accept(.failure, from: request) == .publish else { return }
            publish(SkillDashboard.placeholder.withError(error.localizedDescription))
            refreshLogger.error("Evidence refresh failed after \(Int(-start.timeIntervalSinceNow * 1_000), privacy: .public) ms")
        }
    }

    private func publishLocal(_ local: SkillDashboard, request: UUID, start: Date) {
        guard order.accept(.local(local.fleet.selectedSkillPath), from: request) == .publish else { return }
        publish(local)
        refreshLogger.info("Local evidence ready in \(Int(-start.timeIntervalSinceNow * 1_000), privacy: .public) ms")
    }

    private func publish(_ value: SkillDashboard) {
        dashboard = value
        pendingSelectionPath = nil
        hasLoadedEvidence = true
    }

    private func updateInventory(for request: UUID, root: URL) async {
        let paths = await inventory(root)
        guard order.generation == request else { return }
        availableSkillPaths = paths
        await recordSelectedSkillDirectory()
    }

    private static func discoverPaths(root: URL) async -> [String] {
        await Task.detached(priority: .utility) {
            DashboardLoader.discoverSkillPaths(root: root)
                + InstalledSkillDiscovery.paths(home: FileManager.default.homeDirectoryForCurrentUser)
        }.value
    }

    var isSkillSelectionPinned: Bool {
        DashboardLoader.selectionIsPinnedByEnvironment
    }

    var usesReviewFixture: Bool {
        source.usesReviewFixture
    }

    func selectSkill(path: String) {
        guard !isSkillSelectionPinned else { return }
        order.select(path)
        sourceChangeDebounceTask?.cancel()
        pendingSelectionPath = path
        saveSelection(path)
        observedSkillDirectory = nil
        observedSkillSourceSignature = nil
        if isRefreshing {
            refreshQueued = true
        } else {
            let generation = order.generation
            Task {
                guard generation == order.generation else { return }
                await refresh()
            }
        }
    }

    private func startRefreshLoop() {
        refreshLoopTask?.cancel()
        refreshLoopTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: self?.refreshIntervalNanoseconds ?? 300_000_000_000)
                guard !Task.isCancelled else { return }
                await self?.refresh()
            }
        }
    }

    private func startSourceChangeObserver() {
        sourceChangeTask?.cancel()
        sourceChangeTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: self?.sourceChangePollNanoseconds ?? 10 * 1_000_000_000)
                guard !Task.isCancelled else { return }
                await self?.queueRefreshIfSelectedSkillChanged()
            }
        }
    }

    private func queueRefreshIfSelectedSkillChanged() async {
        guard await selectedSkillChanged() else { return }
        sourceChangeDebounceTask?.cancel()
        sourceChangeDebounceTask = Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(nanoseconds: sourceChangeDebounceNanoseconds)
            guard !Task.isCancelled else { return }
            await refresh()
        }
    }

    func refreshIfSelectedSkillChanged() async {
        guard await selectedSkillChanged() else { return }
        await refresh()
    }

    private func selectedSkillChanged() async -> Bool {
        guard pendingSelectionPath == nil else { return false }
        let generation = order.generation
        let directories = selectedSkillDirectories()
        let key = directories.map(\.path).joined(separator: "\n")
        let currentSignature = await Self.selectedSkillSourceSignature(in: directories)
        guard generation == order.generation else { return false }
        guard observedSkillDirectory == key,
              let previousSignature = observedSkillSourceSignature else {
            let changed = observedSkillDirectory != nil
            observedSkillDirectory = key
            observedSkillSourceSignature = currentSignature
            return changed
        }
        guard currentSignature != previousSignature else { return false }
        observedSkillSourceSignature = currentSignature
        return true
    }

    private func recordSelectedSkillDirectory() async {
        let generation = order.generation
        let directories = selectedSkillDirectories()
        let signature = await Self.selectedSkillSourceSignature(in: directories)
        guard generation == order.generation else { return }
        observedSkillDirectory = directories.map(\.path).joined(separator: "\n")
        observedSkillSourceSignature = signature
    }

    private func selectedSkillDirectories() -> [URL] {
        let skill = InstalledSkillDiscovery.skillURL(
            path: dashboard.fleet.selectedSkillPath, root: URL(fileURLWithPath: dashboard.repoPath)
        )
        let linked = dashboard.fleet.selectedSkillPath.hasPrefix("/")
            ? InstalledSourceEvidence.watchDirectories(skill: skill, home: FileManager.default.homeDirectoryForCurrentUser) : []
        return [skill.deletingLastPathComponent()] + linked
    }

    private nonisolated static func selectedSkillSourceSignature(in directories: [URL]) async -> String {
        await Task.detached(priority: .utility) {
            directories.map { sourceChangeSignature(in: $0) }.joined(separator: "\n")
        }.value
    }

    /// Schedules SDK re-verification; this metadata observation never proves bytes.
    nonisolated static func sourceChangeSignature(in directory: URL) -> String {
        var paths = [directory]
        if let enumerator = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil, options: []) {
            paths += enumerator.compactMap { $0 as? URL }
        }
        return paths.sorted { $0.path < $1.path }.map { url in
            var info = stat()
            guard lstat(url.path, &info) == 0 else { return "missing:\(url.path)" }
            return "\(url.path)|\(info.st_mode)|\(info.st_size)|\(info.st_ino)|\(info.st_mtimespec.tv_sec).\(info.st_mtimespec.tv_nsec)|\(info.st_ctimespec.tv_sec).\(info.st_ctimespec.tv_nsec)"
        }.joined(separator: "\n")
    }
}
