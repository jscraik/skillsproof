import Foundation
import SkillsBarCore

/// Reconciles read-only live SDK checks with durable, candidate-bound receipts.
///
/// The loader deliberately does not execute provider evals, Tessl publication, or
/// runtime installation/proof commands. Those lanes are admitted only from
/// durable receipts that carry the current canonical package digest.
struct PipelineEvidenceLoader {
    struct LocalChecks {
        let packageBuild: CommandResult
        let strictAudit: CommandResult
        let packageVerify: CommandResult
        let securityRiskModes: CommandResult
        let scenarioQuality: CommandResult
        let scorerQuality: CommandResult
        let scorerCalibration: CommandResult
    }

    enum ReceiptState {
        case passed(path: String, scenarioIDs: [String])
        case blocked(path: String, reason: String)
        case stale(path: String)
        case unproven(reason: String)
    }

    let root: URL
    let selectedSkillPath: String
    let evidenceFingerprint: String
    let checks: LocalChecks
    let tessl: TesslSignal
    let observedAt: Date
    let fileManager: FileManager

    init(
        root: URL,
        selectedSkillPath: String,
        evidenceFingerprint: String,
        checks: LocalChecks,
        tessl: TesslSignal,
        observedAt: Date = Date(),
        fileManager: FileManager = .default
    ) {
        self.root = root.standardizedFileURL
        self.selectedSkillPath = selectedSkillPath
        self.evidenceFingerprint = evidenceFingerprint
        self.checks = checks
        self.tessl = tessl
        self.observedAt = observedAt
        self.fileManager = fileManager
    }

    func stageReceipts() -> [PipelineStageReceipt] {
        let decision = CandidateIdentity.evaluate(checks.packageBuild, selectedSkillPath: selectedSkillPath)
        let candidate = decision.candidate
        let identity = identityReceipt(decision)
        let mechanical = mechanicalReceipt(candidate: candidate)
        let security = securityReceipt(candidate: candidate)
        let preparation = preparationReceipt(candidate: candidate)

        guard let candidate else {
            return [identity, mechanical, security, preparation] + [
                unproven(.ossLocal, profile: "oss-local", action: "Current package digest required before Eval local proof"),
                unproven(.ossCloud, profile: "oss-cloud", action: "Current package digest required before Eval cloud proof"),
                unproven(.tesslStaging, profile: "tessl-staging", action: "Current package digest required before Tessl staging"),
                unproven(.tesslLiveRegistry, profile: "tessl-live", action: "Current package digest required before publication proof"),
                unproven(.liveScoreAndRuntime, profile: "live-runtime", action: "Current package digest required before runtime proof")
            ]
        }

        let local = boundGate("oss_local", candidate: candidate)
        let cloud = boundGate("oss_cloud", candidate: candidate)
        let localIDs = scenarioIDs(from: local)
        let cloudState: ReceiptState
        if case let .passed(path, cloudIDs) = cloud,
           !localIDs.isEmpty,
           cloudIDs.sorted() == localIDs.sorted() {
            cloudState = .passed(path: path, scenarioIDs: cloudIDs)
        } else if case let .passed(path, _) = cloud {
            cloudState = .blocked(path: path, reason: "Eval cloud scenario IDs do not match Eval local proof")
        } else {
            cloudState = cloud
        }
        let staging = combinedGate(
            ["tessl_local_proof", "tessl_dry_run", "handoff_readiness"],
            candidate: candidate,
            expectedScenarioIDs: localIDs
        )
        let publication = publicationGate(candidate: candidate)
        let runtime = runtimeGate(candidate: candidate)

        return [
            identity,
            mechanical,
            security,
            preparation,
            receipt(
                stage: .ossLocal,
                state: local,
                profile: "oss-local",
                passedAction: "Candidate-bound Eval local proof is current"
            ),
            receipt(
                stage: .ossCloud,
                state: cloudState,
                profile: "oss-cloud",
                passedAction: "Candidate-bound Eval cloud proof uses the same scenarios"
            ),
            receipt(
                stage: .tesslStaging,
                state: staging,
                profile: "tessl-staging",
                passedAction: "Local proof, dry run, and handoff are candidate-bound"
            ),
            receipt(
                stage: .tesslLiveRegistry,
                state: publication,
                profile: "tessl-live",
                passedAction: "Publication receipt and live registry observation are current"
            ),
            receipt(
                stage: .liveScoreAndRuntime,
                state: runtime,
                profile: "live-runtime",
                passedAction: "Installed digest and observed runtime behavior are current"
            )
        ]
    }

    func receipt(
        stage: PipelineStage,
        state: ReceiptState,
        profile: String,
        passedAction: String
    ) -> PipelineStageReceipt {
        let status: PipelineEvidenceStatus
        let path: String?
        let action: String
        let date: Date?
        switch state {
        case let .passed(receiptPath, _):
            status = .passed
            path = receiptPath
            action = passedAction
            date = observedAt
        case let .blocked(receiptPath, reason):
            status = .blocked
            path = receiptPath.isEmpty ? nil : receiptPath
            action = reason
            date = observedAt
        case let .stale(receiptPath):
            status = .stale
            path = receiptPath
            action = "Receipt belongs to a different package digest"
            date = nil
        case let .unproven(reason):
            status = .unproven
            path = nil
            action = reason
            date = nil
        }
        return PipelineStageReceipt(
            stage: stage,
            candidateFingerprint: evidenceFingerprint,
            evidenceStatus: status,
            stageScore: status == .passed ? 100 : nil,
            command: "",
            receiptPath: path,
            modelProfile: profile,
            observedAt: date,
            nextAction: action
        )
    }

    func unproven(_ stage: PipelineStage, profile: String, action: String) -> PipelineStageReceipt {
        PipelineStageReceipt(
            stage: stage,
            candidateFingerprint: evidenceFingerprint,
            evidenceStatus: .unproven,
            stageScore: nil,
            command: "",
            receiptPath: nil,
            modelProfile: profile,
            observedAt: nil,
            nextAction: action
        )
    }

    var handoffDirectory: URL {
        let skillName = URL(fileURLWithPath: selectedSkillPath).deletingLastPathComponent().lastPathComponent
        return root.appendingPathComponent(".harness/evidence/handoff").appendingPathComponent(skillName)
    }

    func safeURL(_ rawPath: String) -> URL? {
        guard !rawPath.isEmpty else { return nil }
        let candidate = (rawPath.hasPrefix("/")
            ? URL(fileURLWithPath: rawPath)
            : root.appendingPathComponent(rawPath)).standardizedFileURL.resolvingSymlinksInPath()
        let resolvedRoot = root.resolvingSymlinksInPath()
        let rootPath = resolvedRoot.path.hasSuffix("/") ? resolvedRoot.path : resolvedRoot.path + "/"
        guard candidate.path.hasPrefix(rootPath) else { return nil }
        return candidate
    }

    func loadObject(_ url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return object
    }

    func relativePath(_ url: URL) -> String {
        url.standardizedFileURL.path.replacingOccurrences(of: root.path + "/", with: "")
    }

    func nonblank(_ value: Any?) -> Bool {
        guard let string = value as? String else { return false }
        return !string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func collectStrings(named key: String, in value: Any) -> [String] {
        if let dictionary = value as? [String: Any] {
            return dictionary.flatMap { name, child -> [String] in
                var values = name == key ? strings(from: child) : []
                values.append(contentsOf: collectStrings(named: key, in: child))
                return values
            }
        }
        if let array = value as? [Any] {
            return array.flatMap { collectStrings(named: key, in: $0) }
        }
        return []
    }

    func scenarioIDs(in value: Any) -> [String] {
        collectStrings(named: "scenario_ids", in: value)
            + collectStrings(named: "case_ids", in: value)
    }

    private func strings(from value: Any) -> [String] {
        if let string = value as? String { return [string] }
        if let strings = value as? [String] { return strings }
        return []
    }

    private func scenarioIDs(from state: ReceiptState) -> [String] {
        if case let .passed(_, ids) = state { return ids }
        return []
    }

    func path(from state: ReceiptState) -> String? {
        switch state {
        case let .passed(path, _), let .blocked(path, _), let .stale(path): return path
        case .unproven: return nil
        }
    }

    static func isPassStatus(_ value: String) -> Bool {
        ["pass", "passed", "success"].contains(value.lowercased())
    }
}
