import Foundation
import SkillsBarCore

func normalizeSemanticVersion(_ value: String) -> String {
    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
    guard trimmed.lowercased().hasPrefix("v") else { return trimmed }
    return String(trimmed.dropFirst())
}

struct RegistryMetricPresentation {
    static func percentTone(_ value: Int?) -> StatusTone {
        guard let value else { return .pending }
        if value >= 80 { return .positive }
        if value >= 60 { return .warning }
        return .danger
    }
}

struct TesslRegistryMetadata {
    let score: Int?
    let version: String?
    let qualityScore: Int?
    let impactScore: Int?
    let securityLabel: String?
    let evalCount: Int?
    let improvementMultiplier: Double?
    let visibility: String?

    init(payload: JSONNode?, registryPath: String? = nil) {
        let containers = Self.canonicalContainers(from: payload?.value, registryPath: registryPath)
        score = Self.score(from: containers)
        version = Self.string(in: containers, keys: ["latestVersion", "version", "latest_version", "published_version", "package_version"])
        qualityScore = Self.percent(from: containers, key: "quality")
        impactScore = Self.percent(from: containers, key: "impact")
        securityLabel = Self.string(in: containers, keys: ["security"])
        evalCount = Self.number(in: containers, keys: ["count"]).map { Int($0) }
        improvementMultiplier = Self.number(in: containers, keys: ["improvementMultiplier"])
        let rawVisibility = Self.string(in: containers, keys: ["visibility", "accessLevel", "access_level", "access"])?.lowercased()
        visibility = rawVisibility == "private" || rawVisibility == "public" ? rawVisibility : nil
    }

    private static func score(from containers: [[String: Any]]) -> Int? {
        for key in ["aggregate", "validated_score", "validation_score", "quality_score", "score", "rating"] {
            guard let rawScore = number(in: containers, keys: [key]) else { continue }
            let normalizedScore = rawScore <= 1.0 ? rawScore * 100.0 : rawScore
            let score = Int(normalizedScore.rounded())
            if (0...100).contains(score) { return score }
        }
        return nil
    }

    private static func percent(from containers: [[String: Any]], key: String) -> Int? {
        guard let rawValue = number(in: containers, keys: [key]) else { return nil }
        let normalizedValue = rawValue <= 1.0 ? rawValue * 100.0 : rawValue
        let value = Int(normalizedValue.rounded())
        return (0...100).contains(value) ? value : nil
    }

    private static func canonicalContainers(from value: Any?, registryPath: String?) -> [[String: Any]] {
        guard let root = value as? [String: Any] else { return [] }
        var containers: [[String: Any]] = []

        func appendResult(_ result: [String: Any]) {
            containers.append(result)
            if let scores = result["scores"] as? [String: Any] {
                containers.append(scores)
                if let evaluations = scores["evals"] as? [String: Any] {
                    containers.append(evaluations)
                }
            }
        }

        if let requested = registryPath {
            var candidates = root["results"] as? [[String: Any]] ?? []
            if let data = root["data"] as? [String: Any], let result = data["result"] as? [String: Any] {
                candidates.append(result)
            }
            if let result = root["result"] as? [String: Any] { candidates.append(result) }
            if let data = root["data"] as? [String: Any] { candidates.append(data) }
            candidates.append(root)
            if let selected = candidates.first(where: {
                ($0["fullName"] as? String)?.caseInsensitiveCompare(requested) == .orderedSame
            }) { appendResult(selected) }
            return containers
        }
        if let data = root["data"] as? [String: Any], let result = data["result"] as? [String: Any] {
            appendResult(result)
        }
        if let result = root["result"] as? [String: Any] { appendResult(result) }
        if let data = root["data"] as? [String: Any] { containers.append(data) }
        if let results = root["results"] as? [[String: Any]] {
            let selected = results.first
            if let selected { appendResult(selected) }
        }
        containers.append(root)
        return containers
    }

    private static func string(in containers: [[String: Any]], keys: [String]) -> String? {
        for container in containers {
            for key in keys {
                if let value = container[key] as? String { return value }
            }
        }
        return nil
    }

    private static func number(in containers: [[String: Any]], keys: [String]) -> Double? {
        for container in containers {
            for key in keys {
                if let value = container[key] as? NSNumber { return value.doubleValue }
                if let value = container[key] as? Double { return value }
                if let value = container[key] as? Int { return Double(value) }
            }
        }
        return nil
    }
}

enum TesslDataOrigin: Equatable {
    case unavailable
    case liveCLI
    case cached
    case fixture
}

struct TesslSignal {
    var ok: Bool
    var cliAvailable: Bool
    var authenticated: Bool
    var displayStatus: String
    var detail: String
    var cliVersion: String?
    var registryScore: Int?
    var registryVersion: String?
    var registryQualityScore: Int?
    var registryImpactScore: Int?
    var registrySecurityLabel: String?
    var registryEvalCount: Int?
    var registryImprovementMultiplier: Double?
    var registryVisibility: String?
    /// The registry observation time is distinct from the local dashboard refresh.
    /// Cached snapshots must retain their original observation time so the UI does
    /// not present stale external data as freshly observed.
    var observedAt: Date? = nil
    var dataOrigin: TesslDataOrigin = .unavailable
    var recoveryCommand: String

    var registryVisibilityDisplay: String? {
        guard let registryVisibility else { return nil }
        let value = registryVisibility.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        return value.prefix(1).uppercased() + value.dropFirst().lowercased()
    }
    var compactDetail: String {
        if ok, let registryVersion { return "Registry metadata v\(registryVersion); local evidence remains separate." }
        if ok { return "Registry metadata connected; local evidence remains separate." }
        if !cliAvailable { return "Tessl CLI is not available on PATH." }
        if !authenticated { return "\(cliVersionLabel) · login unlocks registry search." }
        return detail
    }
    var registryDetailLine: String {
        if ok {
            var parts: [String] = []
            if let registryVersion { parts.append("v\(registryVersion)") }
            if let registryScore { parts.append("score \(registryScore)") }
            parts.append("separate proof")
            return parts.joined(separator: " · ")
        }
        return compactDetail
    }
    var cliVersionLabel: String {
        cliVersion.map { "tessl \($0)" } ?? "tessl CLI detected"
    }
    var versionBadge: String {
        cliVersion.map { "tessl \($0)" } ?? (cliAvailable ? "tessl CLI" : "no tessl")
    }
    var compactVersionBadge: String {
        cliVersion.map { "tessl \($0)" } ?? (cliAvailable ? "tessl" : "no tessl")
    }
    var tone: StatusTone {
        if ok { return .positive }
        if cliAvailable { return .warning }
        return .pending
    }
    var registryStatusLabel: String {
        if ok, registryScore != nil { return "Loaded" }
        return displayStatus
    }
    var registryStatusTone: StatusTone {
        if ok { return .pending }
        return tone
    }
    var actionTitle: String {
        if ok { return "Open Tessl registry" }
        if cliAvailable { return "Log in to Tessl" }
        return "Copy install help"
    }
    var copiedActionTitle: String {
        if ok { return "Open Tessl registry" }
        return "Copied \(recoveryCommand)"
    }
    var actionHelp: String {
        if ok { return "Open Tessl registry" }
        if cliAvailable { return "Open Terminal and run \(recoveryCommand)" }
        return "Copy \(recoveryCommand) to the clipboard"
    }
    var installLabel: String {
        ok ? "Install" : "Login"
    }
    var blockerSummary: String {
        if ok { return "registry ok" }
        if !cliAvailable { return "CLI missing" }
        if !authenticated { return "auth expired" }
        return displayStatus.lowercased()
    }
    var compactBlockerSummary: String {
        if ok { return "registry ok" }
        if !cliAvailable { return "no CLI" }
        if !authenticated { return "auth exp" }
        return displayStatus.lowercased()
    }
    var nextStepSentence: String {
        if ok { return "Registry metadata is available." }
        return "Run \(recoveryCommand); local Q/I/S stays current."
    }
    var registryResultLabel: String {
        if let registryScore { return "\(registryScore)" }
        if ok { return "Registry OK" }
        if !cliAvailable { return "No CLI" }
        if !authenticated { return "Locked" }
        return "Blocked"
    }
    var registryVersionDisplay: String {
        registryVersion.map { "v\($0)" } ?? "version --"
    }
    var registryScoreTone: StatusTone {
        guard let registryScore else { return ok ? .pending : tone }
        if registryScore >= 80 { return .positive }
        if registryScore >= 60 { return .warning }
        return .danger
    }
    var registryImpactDisplay: String {
        if let registryImprovementMultiplier {
            return "\(String(format: "%.2f", registryImprovementMultiplier))x"
        }
        if let registryImpactScore {
            return "\(registryImpactScore)%"
        }
        return "--"
    }
    var registryImpactTone: StatusTone {
        if let registryImprovementMultiplier {
            return registryImprovementMultiplier >= 1 ? .positive : .danger
        }
        guard let registryImpactScore else { return .pending }
        if registryImpactScore >= 80 { return .positive }
        if registryImpactScore >= 60 { return .warning }
        return .danger
    }
    var registrySecurityDisplay: String {
        guard let registrySecurityLabel else { return ok ? "Loaded" : displayStatus }
        if registrySecurityLabel.localizedCaseInsensitiveContains("pass") {
            return "Passed"
        }
        if registrySecurityLabel.localizedCaseInsensitiveContains("low") {
            return "Passed"
        }
        return registrySecurityLabel.capitalized
    }
    var registrySecurityTone: StatusTone {
        guard registrySecurityLabel != nil else { return tone }
        return SecurityDisposition(label: registrySecurityLabel).tone
    }
    var evidenceRequiresReview: Bool {
        guard ok else { return false }
        if SecurityDisposition(label: registrySecurityLabel).requiresReview { return true }
        return [registryScore, registryQualityScore, registryImpactScore]
            .compactMap { $0 }
            .contains { $0 < 80 }
    }
    func driftLabel(localScore: Int?) -> String {
        guard let localScore else { return "--" }
        if let registryScore {
            let delta = registryScore - localScore
            if delta > 0 { return "+\(delta)" }
            return "\(delta)"
        }
        if ok { return "No score" }
        return "--"
    }
    func registryRelationLabel(localScore: Int?) -> String {
        guard localScore != nil else { return "local score pending" }
        guard let localScore, let registryScore else { return "No registry score" }
        let delta = registryScore - localScore
        if delta == 0 { return "Matches local" }
        if delta > 0 { return "\(delta) above local" }
        return "\(abs(delta)) below local"
    }
    func registryComparisonDetail(localScore: Int?) -> String {
        if ok, let breakdown = registryBreakdownLine {
            if localScore == nil {
                return breakdown
            }
            return "\(breakdown) · \(registryRelationLabel(localScore: localScore))"
        }
        if ok {
            return "Registry metadata · \(registryRelationLabel(localScore: localScore))"
        }
        return nextStepSentence
    }
    func headerBadgeLabel(localScore: Int?) -> String? {
        guard ok, let registryScore else { return nil }
        return "Tessl \(registryScore) \(driftLabel(localScore: localScore))"
    }
    func headerBadgeTone(localScore: Int?) -> StatusTone {
        guard ok else { return .pending }
        guard let localScore, let registryScore else { return .positive }
        if registryScore < localScore { return .warning }
        return .positive
    }
    var registryBreakdownLine: String? {
        guard ok else { return nil }
        var parts: [String] = []
        if let registryQualityScore { parts.append("Q\(registryQualityScore)") }
        if let registryImpactScore { parts.append("I\(registryImpactScore)") }
        if let registrySecurityLabel { parts.append("S:\(registrySecurityLabel.uppercased())") }
        if let registryEvalCount { parts.append("E\(registryEvalCount)") }
        if let registryImprovementMultiplier {
            parts.append("x\(String(format: "%.2f", registryImprovementMultiplier))")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }
}
