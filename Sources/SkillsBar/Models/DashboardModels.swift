import Foundation

struct SkillDashboard {
    var displayName: String
    var version: String
    var description: String
    var registryPath: String
    var repoPath: String
    var installCommand: String
    var localEvidenceCommand: String
    var reviewedText: String
    var deltaText: String
    var quality: MetricSignal
    var impact: MetricSignal
    var security: SecuritySignal
    var tessl: TesslSignal
    var fleet: FleetSignal
    var pipeline: PipelineCandidate
    var refreshedAt: Date
    var error: String?

    var score: Int? {
        guard let qualityScore = quality.score,
              let impactScore = impact.score,
              let securityScore = security.score else { return nil }
        return Int((Double(qualityScore + impactScore + securityScore) / 3.0).rounded())
    }

    var scoreText: String { score.map(String.init) ?? "--" }
    var summaryLine: String { description }
    var scoreTone: StatusTone {
        guard let score else { return .pending }
        if score >= 80 { return .positive }
        if score >= 60 { return .warning }
        return .danger
    }
    var scoreCaption: String {
        "Local"
    }
    var scoreSourceLine: String {
        score == nil ? "Q/I/S pending" : "Q\(quality.formulaValue) I\(impact.formulaValue) S\(security.formulaValue)"
    }
    var localImpactDisplay: String {
        impact.ratioLabel ?? (impact.score == nil ? "Not run" : impact.statusLabel)
    }
    var registryURL: URL? {
        guard !registryPath.isEmpty else { return nil }
        let escaped = registryPath
            .split(separator: "/")
            .map { String($0).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0) }
            .joined(separator: "/")
        return URL(string: "https://tessl.io/registry/\(escaped)")
    }
    var registrySearchCommand: String {
        "tessl search --json --type skills \(registryPath)"
    }
    var registryEvidenceCaption: String {
        switch tessl.dataOrigin {
        case .liveCLI:
            guard let registryVersion = tessl.registryVersion?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !registryVersion.isEmpty else {
                return "Live Tessl registry data · candidate identity not verified."
            }
            if normalizeSemanticVersion(registryVersion) == normalizeSemanticVersion(version) {
                return "Version matches local declaration · package identity unverified."
            }
            return "Live Tessl registry · v\(normalizeSemanticVersion(registryVersion)) differs from local v\(normalizeSemanticVersion(version))."
        case .cached, .fixture:
            return "Historical external baseline · not proof for this candidate."
        case .unavailable:
            if !tessl.cliAvailable {
                let hasCachedRegistryData = tessl.registryScore != nil
                    || tessl.registryVersion != nil
                    || tessl.registryQualityScore != nil
                    || tessl.registryImpactScore != nil
                    || tessl.registrySecurityLabel != nil
                return hasCachedRegistryData
                    ? "Historical external baseline · not proof for this candidate."
                    : "Tessl CLI unavailable · no registry evidence cached."
            }
            return "Registry comparison unavailable · not proof for this candidate."
        }
    }
    var registryVersionMatchesCandidate: Bool {
        guard tessl.dataOrigin == .liveCLI, let registryVersion = tessl.registryVersion else { return false }
        return normalizeSemanticVersion(registryVersion) == normalizeSemanticVersion(version)
    }
    var reviewInspectCommand: String {
        security.inspectCommand
    }
    var selectedSkillInspectCommand: String {
        if fleet.selectedSkillPath.hasPrefix("/") {
            return "sed -n '1,120p' \(globalShellQuoted(fleet.selectedSkillPath))"
        }
        return "cd \(globalShellQuoted(repoPath)) && sed -n '1,120p' \(globalShellQuoted(fleet.selectedSkillPath))"
    }
    var emblemBadgeLabel: String {
        if security.disposition.requiresReview {
            return security.statusDisplay
        }
        if score == nil {
            return "Local pending"
        }
        return "Local score"
    }
    var emblemBadgeSystemName: String {
        if security.disposition.requiresReview || scoreTone != .positive {
            return "exclamationmark.shield.fill"
        }
        if score == nil {
            return "clock"
        }
        return "checkmark.seal.fill"
    }
    var emblemBadgeTone: StatusTone {
        if security.disposition.requiresReview {
            return security.tone
        }
        if score == nil {
            return .pending
        }
        return scoreTone
    }
    var verdictTitle: String {
        switch security.disposition {
        case .failed, .flagged: return "Needs review"
        case .advisory: return "Advisory review"
        case .pending, .passed: break
        }
        if score == nil { return "Local pending" }
        if scoreTone != .positive { return "Needs review" }
        return "Skills SDK"
    }
    var verdictDetail: String {
        if security.disposition.requiresReview && !tessl.ok {
            return "Security review required · \(tessl.blockerSummary)"
        }
        if security.disposition == .advisory {
            return "Security advisory needs inspection"
        }
        if security.disposition == .flagged || security.disposition == .failed {
            return "\(security.statusDisplay) need inspection"
        }
        if scoreTone != .positive {
            return "Local score needs review"
        }
        if !tessl.ok {
            return "Current improve-agent-native run · \(tessl.blockerSummary)"
        }
        return "Local SDK evidence and Tessl registry checks available"
    }
    var provenanceLine: String {
        let tesslState = tessl.ok ? "loaded" : tessl.compactBlockerSummary
        return "SDK \(compactScoreBreakdownLine) · \(tessl.compactVersionBadge) · 5m · \(tesslState)"
    }
    var scoreBreakdownLine: String {
        "Q \(quality.formulaValue) · I \(impact.formulaValue) · S \(security.formulaValue)"
    }
    var compactScoreBreakdownLine: String {
        "Q\(quality.formulaValue) I\(impact.formulaValue) S\(security.formulaValue)"
    }
    var localComparisonDetail: String {
        let impactValue = impact.score == nil ? "--" : impact.formulaValue
        return "Q\(quality.formulaValue) I\(impactValue) S\(security.formulaValue)"
    }
    var refreshedTimeText: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter.string(from: refreshedAt)
    }

    func withError(_ message: String) -> SkillDashboard {
        var copy = self
        copy.error = message
        copy.tessl = TesslSignal(
            ok: false,
            cliAvailable: false,
            authenticated: false,
            displayStatus: "Blocked",
            detail: message,
            cliVersion: nil,
            registryScore: nil,
            registryVersion: nil,
            registryQualityScore: nil,
            registryImpactScore: nil,
            registrySecurityLabel: nil,
            registryEvalCount: nil,
            registryImprovementMultiplier: nil,
            registryVisibility: nil,
            recoveryCommand: "tessl doctor"
        )
        return copy
    }
}

private func globalShellQuoted(_ value: String) -> String {
    "'\(value.replacingOccurrences(of: "'", with: "'\\''"))'"
}
