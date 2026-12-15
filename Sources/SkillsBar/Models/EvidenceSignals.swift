import Foundation
import SwiftUI

enum StatusTone: Equatable {
    case positive
    case advisory
    case pending
    case warning
    case danger

    var color: Color {
        switch self {
        case .positive: return .successAccent
        case .advisory: return .advisoryAccent
        case .pending: return .pendingAccent
        case .warning: return .warningAccent
        case .danger: return .dangerAccent
        }
    }

    var panelColor: Color {
        switch self {
        case .positive: return Color.successAccent.opacity(0.16)
        case .advisory: return Color.advisoryAccent.opacity(0.16)
        case .pending: return Color.pendingAccent.opacity(0.12)
        case .warning: return Color.warningAccent.opacity(0.16)
        case .danger: return Color.dangerAccent.opacity(0.16)
        }
    }
}

enum SecurityDisposition: Equatable {
    case pending
    case passed
    case advisory
    case flagged
    case failed

    init(label: String?) {
        guard let label else {
            self = .pending
            return
        }
        let normalized = label.lowercased()
        if normalized.contains("not passed")
            || normalized.contains("not_passed")
            || normalized.contains("fail")
            || normalized.contains("critical")
            || normalized.contains("unsafe")
            || normalized.contains("error") {
            self = .failed
        } else if normalized.contains("flag")
            || normalized.contains("warning")
            || normalized.contains("high") {
            self = .flagged
        } else if normalized.contains("advisory")
            || normalized.contains("moderate") {
            self = .advisory
        } else if normalized.contains("pass")
            || normalized.contains("clean")
            || normalized.contains("safe")
            || normalized == "low" {
            self = .passed
        } else {
            self = .pending
        }
    }

    var tone: StatusTone {
        switch self {
        case .pending: return .pending
        case .passed: return .positive
        case .advisory: return .advisory
        case .flagged: return .warning
        case .failed: return .danger
        }
    }

    var requiresReview: Bool {
        self == .advisory || self == .flagged || self == .failed
    }
}

struct FleetSignal {
    var skillCount: Int
    var groupCount: Int
    var largestGroupName: String
    var largestGroupCount: Int
    var metadataCount: Int
    var referencesCount: Int
    var evalsCount: Int
    var selectedSkillPath: String
    var inventoryCommand: String

    static let placeholder = FleetSignal(
        skillCount: 0,
        groupCount: 0,
        largestGroupName: "unknown",
        largestGroupCount: 0,
        metadataCount: 0,
        referencesCount: 0,
        evalsCount: 0,
        selectedSkillPath: "Skills/agent-ops/improve-agent-native/SKILL.md",
        inventoryCommand: DashboardLoader.copyCommand(root: DashboardLoader.defaultRepoRoot, command: DashboardLoader.allSkillsInventoryCommand)
    )

    var title: String {
        skillCount > 0 ? "\(skillCount) local skills" : "Skill inventory pending"
    }

    var scanMode: String {
        "inventory"
    }

    var detail: String {
        guard skillCount > 0 else { return "Discovering Skills/**/SKILL.md before deeper checks." }
        return "\(groupCount) groups · meta \(coverage(metadataCount)) · refs \(coverage(referencesCount)) · evals \(coverage(evalsCount))"
    }
    var compactLine: String {
        guard skillCount > 0 else { return "Discovering local skills inventory" }
        return "\(skillCount) skills · \(groupCount) groups · \(largestGroupName) \(largestGroupCount)"
    }

    var tone: StatusTone {
        guard skillCount > 0 else { return .pending }
        if evalsCount < skillCount || referencesCount < skillCount || metadataCount < skillCount { return .warning }
        return .positive
    }

    private func coverage(_ count: Int) -> String {
        guard skillCount > 0 else { return "--" }
        return "\(count)/\(skillCount)"
    }
}

struct MetricSignal {
    var score: Int?
    var detail: String
    var source: String
    var command: String
    var statusOverride: String? = nil
    var displayScore: String { score.map { "\($0)%" } ?? "--" }
    var statusLabel: String { statusOverride ?? score.map { "\($0)%" } ?? "Pending" }
    var formulaValue: String { score.map { "\($0)" } ?? "--" }
    var sourceShort: String {
        if source.localizedCaseInsensitiveContains("package") { return "package verify" }
        if source.localizedCaseInsensitiveContains("scenario") { return "scenario-quality" }
        return source
    }
    var scoreFraction: Double { min(max(Double(score ?? 0) / 100.0, 0), 1) }
    var ratioLabel: String? {
        guard let first = detail.split(separator: " ").first.map(String.init),
              first.contains("/") else { return nil }
        return first
    }
    var tone: StatusTone {
        guard let score else { return .pending }
        if score >= 80 { return .positive }
        if score >= 60 { return .warning }
        return .danger
    }
    var compactDetail: String {
        if score != nil {
            if source.localizedCaseInsensitiveContains("package") {
                return "Package verified"
            }
            if source.localizedCaseInsensitiveContains("scenario") {
                return detail
                    .replacingOccurrences(of: " eval scenarios available.", with: " scenarios")
                    .replacingOccurrences(of: "Average across ", with: "")
            }
            return detail
        }
        if source.localizedCaseInsensitiveContains("package") {
            return "No package score yet"
        }
        if source.localizedCaseInsensitiveContains("scenario") {
            return "Scenario check not run"
        }
        return "Waiting for verification"
    }
    var shortDetail: String {
        compactDetail
            .replacingOccurrences(of: " scenarios", with: " scen.")
            .replacingOccurrences(of: "Package verified", with: "package")
            .replacingOccurrences(of: "Scenario check not run", with: "not run")
            .replacingOccurrences(of: "No package score yet", with: "no score")
    }
}

struct SecuritySignal {
    var score: Int?
    var status: String
    var detail: String
    var sourceLabel: String
    var segmentCount: Int
    var inspectCommand: String
    var disposition: SecurityDisposition { SecurityDisposition(label: status) }
    var tone: StatusTone {
        if score == nil { return .pending }
        return disposition.tone
    }
    var compactDetail: String {
        if detail.hasPrefix("Run ") { return "Security scan pending" }
        return detail
            .replacingOccurrences(of: "; no mutation performed.", with: "")
            .replacingOccurrences(of: " signal(s)", with: "")
            .replacingOccurrences(of: "mode detected", with: "modes detected")
    }
    var riskLabel: String {
        if let score, score > 0, status.localizedCaseInsensitiveContains("flag") {
            return compactDetail.replacingOccurrences(of: " detected", with: "")
        }
        return status
    }
    var statusDisplay: String {
        if status.localizedCaseInsensitiveContains("flag") {
            if let count = Int(riskLabel.prefix { $0.isNumber }) {
                return "\(count) risks"
            }
            return riskLabel.replacingOccurrences(of: " risk modes", with: " risks")
        }
        return status
    }
    var detailLine: String {
        if status.localizedCaseInsensitiveContains("flag") {
            return "\(riskLabel) from \(sourceLabel) evidence"
        }
        return compactDetail
    }
    var formulaValue: String { score.map { "\($0)" } ?? "--" }
    var scoreMathLine: String {
        guard let score else { return "pending" }
        return "100 - \(max(0, 100 - score)) = \(score)"
    }
    var penaltyLine: String {
        guard let score else { return "pending" }
        let penalty = max(0, 100 - score)
        return penalty > 0 ? "-\(penalty)" : "no penalty"
    }
    var severityLine: String {
        if status.localizedCaseInsensitiveContains("flag") {
            let withoutModes = riskLabel
                .replacingOccurrences(of: " risk modes", with: "")
                .replacingOccurrences(of: ".", with: "")
            if let colonIndex = withoutModes.firstIndex(of: ":") {
                return String(withoutModes[withoutModes.index(after: colonIndex)...]).trimmingCharacters(in: .whitespaces)
            }
            return withoutModes
        }
        return compactDetail
    }
    var sourceBadge: String {
        status.localizedCaseInsensitiveContains("flag") ? "from \(sourceLabel) receipt" : sourceLabel
    }
    var accessibilityText: String {
        if status.localizedCaseInsensitiveContains("flag") {
            return "Security flagged. \(riskLabel) from \(sourceLabel) evidence."
        }
        return "Security \(status). \(compactDetail)."
    }
}
