import AppKit
import SwiftUI

struct ReleaseEvidenceView: View {
    @Environment(\.skillsBarSnapshotStage) private var snapshotStage
    let dashboard: SkillDashboard
    let isRefreshing: Bool
    let isFixture: Bool
    let availableSkillPaths: [String]
    let selectedSkillPath: String
    let isSkillSelectionPinned: Bool
    let onSelectSkill: ((String) -> Void)?
    let onRefresh: (() -> Void)?

    init(
        dashboard: SkillDashboard,
        isRefreshing: Bool,
        isFixture: Bool = false,
        availableSkillPaths: [String] = [],
        selectedSkillPath: String? = nil,
        isSkillSelectionPinned: Bool = false,
        onSelectSkill: ((String) -> Void)? = nil,
        onRefresh: (() -> Void)? = nil
    ) {
        self.dashboard = dashboard
        self.isRefreshing = isRefreshing
        self.isFixture = isFixture
        self.availableSkillPaths = availableSkillPaths
        self.selectedSkillPath = selectedSkillPath ?? dashboard.fleet.selectedSkillPath
        self.isSkillSelectionPinned = isSkillSelectionPinned
        self.onSelectSkill = onSelectSkill
        self.onRefresh = onRefresh
    }

    var body: some View {
        PrototypePopover(dashboard: dashboard, isRefreshing: isRefreshing, isFixture: isFixture,
                         paths: availableSkillPaths, selectedPath: selectedSkillPath,
                         pinned: isSkillSelectionPinned, onSelect: onSelectSkill, onRefresh: onRefresh,
                         initialStage: snapshotStage)
    }
}

struct SkillVersionText {
    private let version: String

    init(_ raw: String) {
        version = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
    }

    private var isDeclared: Bool { !version.isEmpty && version.lowercased() != "unknown" }
    var label: String { isDeclared ? "v\(version)" : "—" }
    var accessibilityLabel: String { isDeclared ? "Skill version \(version)" : "Skill version not declared" }
    var help: String {
        isDeclared ? accessibilityLabel : "No version declared in this skill. Plugin versions appear in Select skill."
    }
}

struct ReleaseHeader<Actions: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    let dashboard: SkillDashboard
    let isRefreshing: Bool
    let isFixture: Bool
    let actions: Actions

    init(
        dashboard: SkillDashboard,
        isRefreshing: Bool,
        isFixture: Bool,
        @ViewBuilder actions: () -> Actions
    ) {
        self.dashboard = dashboard
        self.isRefreshing = isRefreshing
        self.isFixture = isFixture
        self.actions = actions()
    }

    private var statusLabel: String {
        if !isRefreshing, dashboard.pipeline.orderedReceipts.contains(where: { $0.evidenceStatus == .stale }) {
            return "Evidence stale"
        }
        switch status {
        case .current: return "Up to date"
        case .attention: return "Needs attention"
        case .blocked: return "Blocked"
        case .refreshing: return "Refreshing"
        case .unavailable: return "Unavailable"
        }
    }
    private var status: MenuBarStatus { .resolve(dashboard: dashboard, isRefreshing: isRefreshing) }
    private var statusColor: Color {
        if colorScheme == .light {
            if status == .refreshing { return .focusInfoInk }
            if status == .attention { return .focusWarningInk }
        }
        return status.color
    }

    private var statusAccessibilityLabel: String {
        status.label
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ReleaseSkillLogo(size: 48)
            VStack(alignment: .leading, spacing: 4) {
                Text("SkillsProof")
                    .releaseFont(12, weight: .regular, relativeTo: .caption)
                    .foregroundStyle(.bodyText)
                Text("Every step. Every fault. One glance.")
                    .releaseFont(10, weight: .regular, relativeTo: .caption)
                    .foregroundStyle(.bodyText)
                Text(dashboard.displayName)
                    .releaseFont(16, weight: .medium, relativeTo: .headline)
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .help(dashboard.displayName)
                HStack(spacing: 8) {
                    StatusBadge(text: isFixture ? "Demo" : "Local", tone: .advisory)
                    Text(SkillVersionText(dashboard.version).label)
                        .releaseFont(13, weight: .regular, relativeTo: .caption)
                        .foregroundStyle(.bodyText).monospacedDigit().fixedSize()
                        .accessibilityLabel(SkillVersionText(dashboard.version).accessibilityLabel)
                        .help(SkillVersionText(dashboard.version).help)
                    HStack(spacing: 5) {
                        Circle().fill(statusColor).frame(width: 8, height: 8)
                        Text(statusLabel)
                            .releaseFont(13, weight: .medium, relativeTo: .caption)
                            .foregroundStyle(statusColor)
                    }
                    .accessibilityLabel(statusAccessibilityLabel)
                    .fixedSize()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .layoutPriority(1)
            actions
        }
        .accessibilityElement(children: .contain)
    }
}

enum EvidenceAgeText {
    static func label(observedAt: Date, now: Date) -> String {
        guard observedAt.timeIntervalSince1970 > 0 else { return "Checked time unavailable" }
        let elapsed = now.timeIntervalSince(observedAt)
        if elapsed < 60 { return "Checked \(max(1, Int(elapsed.rounded())))s ago" }
        if elapsed < 3_600 { return "Checked \(Int(elapsed / 60))m ago" }
        return "Checked \(Int(elapsed / 3_600))h ago"
    }
}

struct ReleaseFooter: View {
    let dashboard: SkillDashboard
    let isRefreshing: Bool
    let onRefresh: (() -> Void)?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let refreshedText = EvidenceAgeText.label(observedAt: dashboard.refreshedAt, now: context.date)
            Button { onRefresh?() } label: {
                HStack(spacing: 10) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 18, weight: .regular))
                    Text(isRefreshing ? "Refreshing…" : refreshedText)
                        .releaseFont(12, weight: .regular, relativeTo: .caption)
                        .monospacedDigit()
                    Spacer()
                }
                .foregroundStyle(.bodyText)
                .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(FocusStageButtonStyle())
            .disabled(onRefresh == nil || isRefreshing)
            .help("Refresh local evidence and registry metadata")
            .accessibilityLabel("Refresh evidence")
            .accessibilityValue(isRefreshing ? "Refreshing" : refreshedText)
        }
    }
}

struct ReleaseUtilityActions: View {
    let dashboard: SkillDashboard
    @ObservedObject private var feedback = CopyFeedbackModel.shared

    var body: some View {
        Group {
            Button("Copy summary") { feedback.copy(diagnosticSummary, label: "Summary") }
            Button("Copy latest observation") { feedback.copy(historySummary, label: "Latest observation") }
            Button("Copy selected skill path") { feedback.copy(dashboard.fleet.selectedSkillPath, label: "Skill path") }
            Button("Copy model profile") { feedback.copy(profileSummary, label: "Model profile") }
            Divider()
            Button("Quit SkillsProof") { NSApp.terminate(nil) }
        }
    }

    private var diagnosticSummary: String {
        let active = dashboard.pipeline.activeReceipt.map { "Gate \($0.stage.number) \($0.stage.title): \($0.evidenceStatus.label)" } ?? "All gates passed"
        return [
            "SkillsProof diagnostic summary",
            "Skill: \(dashboard.displayName)",
            "Candidate: \(dashboard.pipeline.fingerprint)",
            active,
            "Tessl: \(dashboard.registryEvidenceCaption)"
        ].joined(separator: "\n")
    }

    private var historySummary: String {
        let observation = dashboard.refreshedAt.timeIntervalSince1970 > 0
            ? ISO8601DateFormatter().string(from: dashboard.refreshedAt)
            : "unavailable"
        return [
            "SkillsProof latest observation",
            "Observed at: \(observation)",
            "Active gate: \(dashboard.pipeline.activeReceipt?.stage.title ?? "All gates passed")",
            "Registry: \(dashboard.registryEvidenceCaption)"
        ].joined(separator: "\n")
    }

    private var profileSummary: String {
        let profile = dashboard.pipeline.activeReceipt?.modelProfile ?? "not declared"
        return [
            "SkillsProof selected profile",
            "Skill path: \(dashboard.fleet.selectedSkillPath)",
            "Model profile: \(profile)"
        ].joined(separator: "\n")
    }
}

private struct ReleaseSkillLogo: View {
    @Environment(\.colorScheme) private var colorScheme
    let size: CGFloat

    var body: some View {
        Group {
            if let image = SkillsSDKIconLoader.image {
                Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
            } else {
                Image(systemName: "doc.text")
                    .font(.system(size: size * 0.48, weight: .medium))
            }
        }
        .frame(width: size, height: size)
        .background(Color.releaseSurface)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder((colorScheme == .dark ? Color.white : .black).opacity(0.10), lineWidth: 1)
        )
    }
}

private struct ReleaseDivider: View {
    @Environment(\.displayScale) private var displayScale
    @Environment(\.colorSchemeContrast) private var contrast
    var body: some View {
        Rectangle().fill(Color.primary.opacity(contrast == .increased ? 0.4 : 0.11))
            .frame(height: contrast == .increased ? 1 : 1 / max(displayScale, 1))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
