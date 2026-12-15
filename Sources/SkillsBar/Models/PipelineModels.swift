import Foundation
import CryptoKit

enum PipelineStage: String, CaseIterable, Identifiable {
    case candidateBaseline
    case mechanicalValidation
    case securityReview
    case evalPreparation
    case ossLocal
    case ossCloud
    case tesslStaging
    case tesslLiveRegistry
    case liveScoreAndRuntime

    var id: String { rawValue }

    var title: String {
        switch self {
        case .candidateBaseline: return "Candidate identity"
        case .mechanicalValidation: return "Mechanical validation"
        case .securityReview: return "Security & guardrails"
        case .evalPreparation: return "Eval preparation"
        case .ossLocal: return "Eval local proof"
        case .ossCloud: return "Eval cloud proof"
        case .tesslStaging: return "Tessl staging"
        case .tesslLiveRegistry: return "Tessl publication & registry"
        case .liveScoreAndRuntime: return "Runtime truth"
        }
    }

    var compactTitle: String {
        switch self {
        case .candidateBaseline: return "Identity"
        case .mechanicalValidation: return "Validation"
        case .securityReview: return "Security"
        case .evalPreparation: return "Eval prep"
        case .ossLocal: return "Local eval"
        case .ossCloud: return "Cloud eval"
        case .tesslStaging: return "Staging"
        case .tesslLiveRegistry: return "Publication"
        case .liveScoreAndRuntime: return "Runtime"
        }
    }

    var number: Int {
        Self.allCases.firstIndex(of: self).map { $0 + 1 } ?? 0
    }

    var supportingText: String {
        switch self {
        case .candidateBaseline:
            return "Canonical package identity is required before downstream proof."
        case .mechanicalValidation:
            return "Applicable plugin and skill structure, metadata, resources, references and presentation require evidence. An SDK structural pass alone is partial validation."
        case .securityReview:
            return "Governed risk-mode evidence must be current for this candidate."
        case .evalPreparation:
            return "Scenario inputs, scorer quality, and calibration must be ready."
        case .ossLocal:
            return "Eval local proof must be bound to the candidate digest."
        case .ossCloud:
            return "Eval cloud proof must use the same scenario identities."
        case .tesslStaging:
            return "Staging requires local proof, a dry run, and handoff readiness."
        case .tesslLiveRegistry:
            return "Publication and live registry observation remain separate proofs."
        case .liveScoreAndRuntime:
            return "Installed digest, doctor status, and observed behavior must agree."
        }
    }

    var weight: Int {
        switch self {
        case .candidateBaseline, .mechanicalValidation, .evalPreparation, .tesslStaging, .tesslLiveRegistry:
            return 10
        case .securityReview, .ossLocal, .ossCloud:
            return 15
        case .liveScoreAndRuntime:
            return 5
        }
    }
}

enum PipelineEvidenceStatus: Equatable {
    case passed
    case reviewRequired
    case blocked
    case held
    case unproven
    case stale

    var isCurrentEvidence: Bool {
        self == .passed || self == .reviewRequired || self == .blocked
    }

    var label: String {
        switch self {
        case .passed: return "Passed"
        case .reviewRequired: return "Review required"
        case .blocked: return "Blocked"
        case .held: return "Held"
        case .unproven: return "Unproven"
        case .stale: return "Stale"
        }
    }

    var tone: StatusTone {
        switch self {
        case .passed: return .positive
        case .reviewRequired: return .warning
        case .blocked: return .danger
        case .held, .unproven, .stale: return .pending
        }
    }
}

struct PipelineStageReceipt: Equatable, Identifiable {
    let stage: PipelineStage
    let candidateFingerprint: String
    let evidenceStatus: PipelineEvidenceStatus
    let stageScore: Int?
    let command: String
    let receiptPath: String?
    let modelProfile: String?
    let observedAt: Date?
    let nextAction: String
    let completedChecks: Int?
    let requiredChecks: Int?

    init(
        stage: PipelineStage,
        candidateFingerprint: String,
        evidenceStatus: PipelineEvidenceStatus,
        stageScore: Int?,
        command: String,
        receiptPath: String?,
        modelProfile: String?,
        observedAt: Date?,
        nextAction: String,
        completedChecks: Int? = nil,
        requiredChecks: Int? = nil
    ) {
        self.stage = stage
        self.candidateFingerprint = candidateFingerprint
        self.evidenceStatus = evidenceStatus
        self.stageScore = stageScore
        self.command = command
        self.receiptPath = receiptPath
        self.modelProfile = modelProfile
        self.observedAt = observedAt
        self.nextAction = nextAction
        self.completedChecks = completedChecks
        self.requiredChecks = requiredChecks
    }

    var id: PipelineStage { stage }

    /// A short, stable label for dense pipeline rows. The full `nextAction`
    /// remains available to accessibility, help, and diagnostic surfaces.
    var compactActionLabel: String {
        let normalized = nextAction.lowercased()
        if normalized.contains("package digest") {
            return "Digest required"
        }
        if normalized.contains("execution receipt") {
            return "Receipt required"
        }
        if normalized.contains("same scenario") {
            return "Scenario binding required"
        }
        if normalized.contains("profile") {
            return "Profile required"
        }
        if normalized.contains("current package") {
            return "Digest required"
        }
        return nextAction.trimmingCharacters(in: CharacterSet(charactersIn: "."))
    }
}

struct PipelineCandidate: Equatable {
    let fingerprint: String
    let governedInputPaths: [String]
    let observedAt: Date
    let stageReceipts: [PipelineStageReceipt]

    init(
        fingerprint: String,
        governedInputPaths: [String],
        observedAt: Date,
        stageReceipts: [PipelineStageReceipt]
    ) {
        self.fingerprint = fingerprint
        self.governedInputPaths = governedInputPaths.sorted()
        self.observedAt = observedAt
        self.stageReceipts = Self.gatedReceipts(
            fingerprint: fingerprint,
            receipts: stageReceipts
        )
    }

    var postureScore: Int {
        orderedReceipts.reduce(0) { total, receipt in
            total + contribution(for: receipt)
        }
    }

    var evidencedStageCount: Int {
        orderedReceipts.filter(isCurrent).count
    }

    var activeReceipt: PipelineStageReceipt? {
        orderedReceipts.first { $0.evidenceStatus != .passed }
    }

    var orderedReceipts: [PipelineStageReceipt] {
        PipelineStage.allCases.compactMap { stage in
            stageReceipts.first(where: { $0.stage == stage })
        }
    }

    func isCurrent(_ receipt: PipelineStageReceipt) -> Bool {
        receipt.candidateFingerprint == fingerprint && receipt.evidenceStatus.isCurrentEvidence
    }

    func contribution(for receipt: PipelineStageReceipt) -> Int {
        guard isCurrent(receipt), let score = receipt.stageScore else { return 0 }
        return Int((Double(receipt.stage.weight * min(max(score, 0), 100)) / 100.0).rounded())
    }

    private static func gatedReceipts(
        fingerprint: String,
        receipts: [PipelineStageReceipt]
    ) -> [PipelineStageReceipt] {
        var receiptByStage = Dictionary(uniqueKeysWithValues: receipts.map { ($0.stage, $0) })
        var earlierStagePassed = true

        for stage in PipelineStage.allCases {
            guard var receipt = receiptByStage[stage] else {
                receiptByStage[stage] = PipelineStageReceipt(
                    stage: stage,
                    candidateFingerprint: fingerprint,
                    evidenceStatus: .unproven,
                    stageScore: nil,
                    command: "",
                    receiptPath: nil,
                    modelProfile: nil,
                    observedAt: nil,
                    nextAction: "Evidence receipt missing for \(stage.title.lowercased())"
                )
                earlierStagePassed = false
                continue
            }
            let receiptMatchesCandidate = receipt.candidateFingerprint == fingerprint
            if !receiptMatchesCandidate {
                receipt = PipelineStageReceipt(
                    stage: stage,
                    candidateFingerprint: receipt.candidateFingerprint,
                    evidenceStatus: .stale,
                    stageScore: receipt.stageScore,
                    command: receipt.command,
                    receiptPath: receipt.receiptPath,
                    modelProfile: receipt.modelProfile,
                    observedAt: receipt.observedAt,
                    nextAction: receipt.nextAction,
                    completedChecks: receipt.completedChecks,
                    requiredChecks: receipt.requiredChecks
                )
            } else if !earlierStagePassed,
                      receipt.evidenceStatus == .passed
                        || receipt.evidenceStatus == .reviewRequired
                        || receipt.evidenceStatus == .blocked {
                receipt = PipelineStageReceipt(
                    stage: stage,
                    candidateFingerprint: receipt.candidateFingerprint,
                    evidenceStatus: .held,
                    stageScore: receipt.stageScore,
                    command: receipt.command,
                    receiptPath: receipt.receiptPath,
                    modelProfile: receipt.modelProfile,
                    observedAt: receipt.observedAt,
                    nextAction: receipt.nextAction,
                    completedChecks: receipt.completedChecks,
                    requiredChecks: receipt.requiredChecks
                )
            }
            receiptByStage[stage] = receipt
            earlierStagePassed = earlierStagePassed && receipt.evidenceStatus == .passed
        }
        return PipelineStage.allCases.compactMap { receiptByStage[$0] }
    }

    static func fingerprint(for paths: [URL], root: URL) -> String? {
        var records: [String] = []
        records.reserveCapacity(paths.count)
        for path in paths.sorted(by: { $0.path < $1.path }) {
            let relative = path.path.replacingOccurrences(of: root.path + "/", with: "")
            guard let contents = try? Data(contentsOf: path) else { return nil }
            records.append(relative + "\u{0}" + SHA256.hash(data: contents).map { String(format: "%02x", $0) }.joined())
        }
        return SHA256.hash(data: Data(records.joined(separator: "\n").utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }

    static func unproven(
        fingerprint: String = "pending-candidate",
        governedInputPaths: [String] = [],
        observedAt: Date = Date(),
        commands: [PipelineStage: String] = [:]
    ) -> PipelineCandidate {
        PipelineCandidate(
            fingerprint: fingerprint,
            governedInputPaths: governedInputPaths,
            observedAt: observedAt,
            stageReceipts: PipelineStage.allCases.map { stage in
                PipelineStageReceipt(
                    stage: stage,
                    candidateFingerprint: fingerprint,
                    evidenceStatus: .unproven,
                    stageScore: nil,
                    command: commands[stage] ?? "",
                    receiptPath: nil,
                    modelProfile: nil,
                    observedAt: nil,
                    nextAction: "Establish \(stage.title.lowercased())."
                )
            }
        )
    }
}

/// The compact pipeline layout is derived from the evidence-backed candidate,
/// never from a visual gate number. It keeps completed evidence, the active
/// blocker, and later proof in their respective sequential sections.
struct PipelinePresentation: Equatable {
    let completedReceipts: [PipelineStageReceipt]
    let focusedReceipts: [PipelineStageReceipt]
    let remainingLocalReceipts: [PipelineStageReceipt]
    let remainingDeliveryReceipts: [PipelineStageReceipt]

    init(candidate: PipelineCandidate) {
        let receipts = candidate.orderedReceipts
        guard let activeIndex = receipts.firstIndex(where: { $0.evidenceStatus != .passed }) else {
            completedReceipts = receipts
            focusedReceipts = []
            remainingLocalReceipts = []
            remainingDeliveryReceipts = []
            return
        }

        let focusedEnd = min(activeIndex + 2, receipts.count)
        let remainingReceipts = Array(receipts.dropFirst(focusedEnd))

        completedReceipts = Array(receipts.prefix(activeIndex))
        focusedReceipts = Array(receipts[activeIndex..<focusedEnd])
        remainingLocalReceipts = remainingReceipts.filter { $0.stage.number <= PipelineStage.ossCloud.number }
        remainingDeliveryReceipts = remainingReceipts.filter { $0.stage.number > PipelineStage.ossCloud.number }
    }
}
