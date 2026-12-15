import Foundation
import SkillsBarCore

extension DashboardLoader {
    func findRepoRoot() throws -> URL {
        if let explicit = environment["AGENT_SKILLS_ROOT"], !explicit.isEmpty {
            return URL(fileURLWithPath: explicit)
        }
        var candidate = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        for _ in 0..<8 {
            if FileManager.default.fileExists(atPath: candidate.appendingPathComponent("Skills/agent-ops/improve-agent-native/SKILL.md").path) {
                return candidate
            }
            candidate.deleteLastPathComponent()
        }
        if !InstalledSkillDiscovery.paths(home: homeDirectory).isEmpty { return homeDirectory }
        throw SkillsBarError.missingRepoRoot
    }

    func findSelectedSkillPath(root: URL) throws -> String {
        let rawPath = environment["AGENT_SKILL_PATH"]
            ?? environment["SELECTED_SKILL_PATH"]
            ?? storedSkillPath
            ?? InstalledSkillDiscovery.paths(home: homeDirectory).first
            ?? Self.defaultSkillPath
        let installedPaths = InstalledSkillDiscovery.paths(home: homeDirectory)
        if installedPaths.contains(rawPath) { return rawPath }
        let resolvedRoot = root.standardizedFileURL.resolvingSymlinksInPath()
        let skillsRoot = resolvedRoot.appendingPathComponent("Skills")
            .standardizedFileURL
            .resolvingSymlinksInPath()
        let candidateURL = rawPath.hasPrefix("/")
            ? URL(fileURLWithPath: rawPath)
            : resolvedRoot.appendingPathComponent(rawPath)
        let selectedURL = candidateURL.standardizedFileURL.resolvingSymlinksInPath()
        guard selectedURL.lastPathComponent == "SKILL.md",
              Self.isContained(selectedURL, beneath: skillsRoot),
              FileManager.default.fileExists(atPath: selectedURL.path) else {
            if let installed = installedPaths.first { return installed }
            let fallback = root.appendingPathComponent(Self.defaultSkillPath)
            guard FileManager.default.fileExists(atPath: fallback.path) else { throw SkillsBarError.missingRepoRoot }
            return Self.defaultSkillPath
        }
        let rootPrefix = resolvedRoot.path.hasSuffix("/") ? resolvedRoot.path : resolvedRoot.path + "/"
        guard selectedURL.path.hasPrefix(rootPrefix) else { return Self.defaultSkillPath }
        return String(selectedURL.path.dropFirst(rootPrefix.count))
    }

    func installedDashboard(root: URL, skillPath: String) throws -> SkillDashboard {
        let skillURL = URL(fileURLWithPath: skillPath)
        let metadata = try SkillMetadata.load(from: skillURL)
        let inspect = "sed -n '1,120p' \(Self.shellQuoted(skillPath))"
        let notice = "Installed copy found. Locate its checked source package to establish SDK evidence."
        var dashboard = SkillDashboard.placeholder
        dashboard.displayName = metadata.name
        dashboard.version = metadata.version
        dashboard.description = metadata.description
        dashboard.repoPath = root.path
        dashboard.registryPath = ""
        dashboard.installCommand = ""
        dashboard.localEvidenceCommand = inspect
        dashboard.reviewedText = "Installed skill inventory"
        dashboard.deltaText = "Installed copy"
        dashboard.quality = MetricSignal(score: nil, detail: notice, source: "Installed inventory", command: inspect)
        dashboard.impact = MetricSignal(score: nil, detail: notice, source: "Installed inventory", command: inspect)
        dashboard.security = SecuritySignal(score: nil, status: "Pending", detail: notice, sourceLabel: "Installed inventory", segmentCount: 0, inspectCommand: inspect)
        dashboard.tessl.displayStatus = "Not linked"
        dashboard.tessl.detail = "No registry identity established for this installed copy."
        dashboard.tessl.recoveryCommand = ""
        let paths = InstalledSkillDiscovery.paths(home: homeDirectory)
        dashboard.fleet = FleetSignal(
            skillCount: paths.count, groupCount: 0, largestGroupName: "installed", largestGroupCount: paths.count,
            metadataCount: 0, referencesCount: 0, evalsCount: 0,
            selectedSkillPath: skillPath, inventoryCommand: inspect
        )
        // A filesystem fingerprint distinguishes refreshes; it cannot clear a gate.
        let fingerprint = PipelineCandidate.fingerprint(for: [skillURL], root: skillURL.deletingLastPathComponent())
            ?? "unreadable-installed-copy"
        dashboard.pipeline = PipelineCandidate(
            fingerprint: fingerprint, governedInputPaths: [skillPath], observedAt: Date(),
            stageReceipts: PipelineStage.allCases.map { stage in
                PipelineStageReceipt(stage: stage, candidateFingerprint: fingerprint, evidenceStatus: .unproven,
                    stageScore: nil, command: inspect, receiptPath: nil, modelProfile: nil,
                    observedAt: nil, nextAction: notice)
            }
        )
        if let link = InstalledSourceEvidence.link(skill: skillURL, home: homeDirectory) {
            let observation = InstalledSourceEvidence.observe(link: link, skill: skillURL)
            let capture = observation.capture
            let boundFingerprint = capture.map { "sha256:" + $0.candidate.content_sha256 } ?? fingerprint
            dashboard.pipeline = PipelineCandidate(
                fingerprint: boundFingerprint, governedInputPaths: [skillPath], observedAt: Date(),
                stageReceipts: PipelineStage.allCases.map { stage in
                    let linked = stage == .candidateBaseline || stage == .mechanicalValidation
                    return PipelineStageReceipt(
                        stage: stage, candidateFingerprint: boundFingerprint,
                        evidenceStatus: stage == .candidateBaseline ? observation.identityStatus
                            : (stage == .mechanicalValidation ? observation.validationStatus : .unproven),
                        stageScore: nil, command: observation.command,
                        receiptPath: linked ? (observation.sourceReview != nil ? link.source_review_path : link.validation_path) : nil,
                        modelProfile: linked ? (observation.sourceReview != nil ? "skillsbar-source-review/v1" : (link.package_kind == "skill" ? "skills-sdk/runtime-copy-comparison/v1" : "skills-sdk/plugin-package-validation/v1")) : nil,
                        observedAt: linked && observation.status == .passed ? Date() : nil,
                        nextAction: linked
                            ? (stage == .candidateBaseline && capture != nil
                                ? (observation.sourceReview.map {
                                    "Exact SDK candidate binding verified · owner and maintainer: \($0.owner) · \($0.rights_basis). Supplied provenance recorded; \($0.revision_boundary)"
                                } ?? "SDK candidate binding verified against installed copy · provenance, rights and ownership evidence still required for Identity clearance")
                                : observation.detail + (observation.sourceReview.map {
                                    observation.validationApproved
                                        ? " Candidate-bound child content and plugin presentation checks passed; root documentation reviewed. Scorer calibration and evaluation remain separate."
                                        : " Source review finding: " + $0.validation_findings.joined(separator: " · ")
                                } ?? " Full Validation still requires applicable quality, reference and presentation evidence."))
                            : "No Skills SDK \(stage.title.lowercased()) receipt linked. Structural validation does not establish this proof."
                    )
                }
            )
            dashboard.localEvidenceCommand = observation.command
            dashboard.quality.detail = observation.detail
            dashboard.quality.source = link.package_kind == "skill" ? "Skills SDK standalone comparison" : "Skills SDK plugin structure"
            dashboard.quality.command = observation.command
            dashboard.security.detail = "No candidate-bound security and permission review is linked. Source binding and Validation do not establish Security."
            dashboard.security.sourceLabel = "Skills SDK security evidence required"
            dashboard.impact.detail = "No matched local or cloud evaluation evidence is linked for this candidate."
            dashboard.reviewedText = observation.status == .stale ? "Skills SDK source drift" : "Skills SDK checked source"
        }
        dashboard.refreshedAt = Date()
        // Registry observations are independent of installed-copy lifecycle proof.
        let requestedRegistryPath = "jscraik/\(metadata.name)"
        let registry = installedRegistryLookup?(root, requestedRegistryPath)
            ?? tesslSignalSync(root: root, registryPath: requestedRegistryPath)
        dashboard.tessl = registry
        if registry.registryVersion != nil || registry.registryScore != nil {
            dashboard.registryPath = requestedRegistryPath
        }
        return dashboard
    }

    func fleetSignal(root: URL, selectedSkillPath: String) -> FleetSignal {
        let skillsRoot = root.appendingPathComponent("Skills")
        let fileManager = FileManager.default
        guard let enumerator = fileManager.enumerator(
            at: skillsRoot,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return FleetSignal(
                skillCount: 0,
                groupCount: 0,
                largestGroupName: "missing",
                largestGroupCount: 0,
                metadataCount: 0,
                referencesCount: 0,
                evalsCount: 0,
                selectedSkillPath: selectedSkillPath,
                inventoryCommand: Self.copyCommand(root: root, command: Self.allSkillsInventoryCommand)
            )
        }

        var groups: [String: Int] = [:]
        var skillCount = 0
        var metadataCount = 0
        var referencesCount = 0
        var evalsCount = 0
        for case let url as URL in enumerator where url.lastPathComponent == "SKILL.md" {
            skillCount += 1
            let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
            if text.contains("\nmetadata:") || text.hasPrefix("metadata:") {
                metadataCount += 1
            }
            let referencesURL = url.deletingLastPathComponent().appendingPathComponent("references")
            var isDirectory: ObjCBool = false
            if fileManager.fileExists(atPath: referencesURL.path, isDirectory: &isDirectory), isDirectory.boolValue {
                referencesCount += 1
                if fileManager.fileExists(atPath: referencesURL.appendingPathComponent("evals.yaml").path) {
                    evalsCount += 1
                }
            }
            let relative = url.path.replacingOccurrences(of: root.path + "/", with: "")
            let parts = relative.split(separator: "/")
            let group = parts.dropFirst().first.map(String.init) ?? "unknown"
            groups[group, default: 0] += 1
        }
        let largest = groups.sorted { lhs, rhs in
            if lhs.value == rhs.value { return lhs.key < rhs.key }
            return lhs.value > rhs.value
        }.first

        return FleetSignal(
            skillCount: skillCount,
            groupCount: groups.count,
            largestGroupName: largest?.key ?? "none",
            largestGroupCount: largest?.value ?? 0,
            metadataCount: metadataCount,
            referencesCount: referencesCount,
            evalsCount: evalsCount,
            selectedSkillPath: selectedSkillPath,
            inventoryCommand: Self.copyCommand(root: root, command: Self.allSkillsInventoryCommand)
        )
    }
}

struct SkillMetadata {
    var name: String
    var version: String
    var description: String

    static func load(from url: URL) throws -> SkillMetadata {
        let text = try String(contentsOf: url, encoding: .utf8)
        return SkillMetadata(
            name: value("name", in: text) ?? "improve-agent-native",
            version: metadataVersion(in: text) ?? "unknown",
            description: value("description", in: text) ?? "No description found."
        )
    }

    private static func value(_ key: String, in text: String) -> String? {
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let raw = String(line)
            if raw.hasPrefix("\(key):") {
                return clean(raw.replacingOccurrences(of: "\(key):", with: ""))
            }
        }
        return nil
    }

    private static func metadataVersion(in text: String) -> String? {
        var inMetadata = false
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let raw = String(line)
            if raw == "metadata:" { inMetadata = true; continue }
            if inMetadata, raw.hasPrefix("  version:") {
                return clean(raw.replacingOccurrences(of: "  version:", with: ""))
            }
            if inMetadata, !raw.hasPrefix(" ") { inMetadata = false }
        }
        return nil
    }

    private static func clean(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
    }
}

enum SkillsBarError: LocalizedError {
    case missingRepoRoot
    var errorDescription: String? {
        "Could not find agent-skills data repo. Set AGENT_SKILLS_ROOT."
    }
}
