import Foundation

extension SkillDashboard {
    static let placeholder = SkillDashboard(
        displayName: "improve-agent-native",
        version: "0.2.0",
        description: "Audit agent-native readiness for this skill.",
        registryPath: "jscraik/improve-agent-native",
        repoPath: DashboardLoader.defaultRepoRoot.path,
        installCommand: "tessl install jscraik/improve-agent-native",
        localEvidenceCommand: DashboardLoader.localEvidenceCommand(root: DashboardLoader.defaultRepoRoot),
        reviewedText: "Local SDK evidence",
        deltaText: "Local SDK",
        quality: MetricSignal(
            score: nil,
            detail: "Run package verify to populate quality.",
            source: "Local SDK package verify",
            command: DashboardLoader.copyCommand(root: DashboardLoader.defaultRepoRoot, command: DashboardLoader.packageCommand)
        ),
        impact: MetricSignal(
            score: nil,
            detail: "Run scenario-quality to populate impact.",
            source: "Local SDK scenario-quality",
            command: DashboardLoader.copyCommand(root: DashboardLoader.defaultRepoRoot, command: DashboardLoader.impactCommand)
        ),
        security: SecuritySignal(
            score: nil,
            status: "Pending",
            detail: "Run risk-modes to populate security.",
            sourceLabel: "Local SDK",
            segmentCount: 0,
            inspectCommand: DashboardLoader.copyCommand(root: DashboardLoader.defaultRepoRoot, command: DashboardLoader.securityCommand)
        ),
        tessl: TesslSignal(
            ok: false,
            cliAvailable: false,
            authenticated: false,
            displayStatus: "Not fetched",
            detail: "Tessl has not been probed yet.",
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
        ),
        fleet: FleetSignal.placeholder,
        pipeline: .unproven(),
        refreshedAt: Date(),
        error: nil
    )

    static let reviewFixture = makeReviewFixture(
        tessl: TesslSignal(
            ok: true,
            cliAvailable: true,
            authenticated: true,
            displayStatus: "Scored",
            detail: "Registry metadata loaded from the Tessl CLI; local evidence remains separate.",
            cliVersion: "fixture",
            registryScore: 66,
            registryVersion: "0.2.0",
            registryQualityScore: 100,
            registryImpactScore: 63,
            registrySecurityLabel: "Passed",
            registryEvalCount: 68,
            registryImprovementMultiplier: 1.28,
            registryVisibility: "Private",
            dataOrigin: .liveCLI,
            recoveryCommand: "tessl install jscraik/improve-agent-native"
        )
    )

    static let reviewNoCLIFixture = makeReviewFixture(
        tessl: TesslSignal(
            ok: false,
            cliAvailable: false,
            authenticated: false,
            displayStatus: "CLI unavailable",
            detail: "The Tessl CLI is unavailable; showing the last known registry snapshot.",
            cliVersion: nil,
            registryScore: 66,
            registryVersion: "0.2.0",
            registryQualityScore: 100,
            registryImpactScore: 63,
            registrySecurityLabel: "Passed",
            registryEvalCount: 68,
            registryImprovementMultiplier: 1.28,
            registryVisibility: "Private",
            dataOrigin: .cached,
            recoveryCommand: "tessl doctor"
        )
    )

    /// Opt-in visual-composition fixture for the reference popover. It is only
    /// selected by `SKILLSBAR_REVIEW_FIXTURE=reference`; normal and live
    /// evidence always retain their real active stage and provenance.
    static let visualReferenceFixture: SkillDashboard = {
        var dashboard = reviewFixture
        let fingerprint = "visual-reference-fixture-v1"
        let observedAt = Date()

        dashboard.version = "0.3.3"
        dashboard.tessl = TesslSignal(
            ok: true,
            cliAvailable: true,
            authenticated: true,
            displayStatus: "Live registry",
            detail: "Visual composition fixture; local evidence remains separate.",
            cliVersion: "fixture",
            registryScore: 100,
            registryVersion: "0.3.3",
            registryQualityScore: 100,
            registryImpactScore: 100,
            registrySecurityLabel: "Passed",
            registryEvalCount: nil,
            registryImprovementMultiplier: nil,
            registryVisibility: nil,
            dataOrigin: .liveCLI,
            recoveryCommand: "tessl search --json --type skills jscraik/improve-agent-native"
        )
        dashboard.pipeline = PipelineCandidate(
            fingerprint: fingerprint,
            governedInputPaths: dashboard.pipeline.governedInputPaths,
            observedAt: observedAt,
            stageReceipts: PipelineStage.allCases.map { stage in
                let passed = stage.number < PipelineStage.ossLocal.number
                let status: PipelineEvidenceStatus = passed ? .passed : (stage == .ossLocal ? .blocked : .unproven)
                let action: String
                switch stage {
                case .ossLocal:
                    action = "Execution receipt required"
                case .ossCloud:
                    action = "Candidate + scenario binding required"
                default:
                    action = passed ? "Current for this candidate" : "Evidence not yet established"
                }
                return PipelineStageReceipt(
                    stage: stage,
                    candidateFingerprint: fingerprint,
                    evidenceStatus: status,
                    stageScore: passed ? 100 : nil,
                    command: stage == .ossLocal
                        ? "skills eval run --candidate . --scenario-set ./scenarios --bind --out ./evidence/local-proof.json"
                        : "",
                    receiptPath: passed ? "visual:gate-\(stage.number)" : nil,
                    modelProfile: stage == .ossLocal ? "oss-local" : nil,
                    observedAt: passed ? observedAt : nil,
                    nextAction: action
                )
            }
        )
        dashboard.refreshedAt = observedAt
        return dashboard
    }()

    private static func makeReviewFixture(tessl: TesslSignal) -> SkillDashboard {
        SkillDashboard(
        displayName: "improve-agent-native",
        version: "0.2.0",
        description: "Live eval plugin for improve-agent-native.",
        registryPath: "jscraik/improve-agent-native",
        repoPath: DashboardLoader.defaultRepoRoot.path,
        installCommand: "tessl install jscraik/improve-agent-native",
        localEvidenceCommand: DashboardLoader.localEvidenceCommand(root: DashboardLoader.defaultRepoRoot),
        reviewedText: "Local SDK evidence",
        deltaText: "Local SDK",
        quality: MetricSignal(
            score: 100,
            detail: "Package verify reported success.",
            source: "Local SDK package verify",
            command: DashboardLoader.copyCommand(root: DashboardLoader.defaultRepoRoot, command: DashboardLoader.packageCommand)
        ),
        impact: MetricSignal(
            score: 100,
            detail: "71/71 eval scenarios available.",
            source: "Local SDK scenario-quality",
            command: DashboardLoader.copyCommand(root: DashboardLoader.defaultRepoRoot, command: DashboardLoader.impactCommand),
            statusOverride: "71/71"
        ),
        security: SecuritySignal(
            score: 35,
            status: "Flagged",
            detail: "3 risk modes: 1 critical, 2 high.",
            sourceLabel: "Local SDK risk-modes",
            segmentCount: 3,
            inspectCommand: DashboardLoader.copyCommand(
                root: DashboardLoader.defaultRepoRoot,
                command: DashboardLoader.securityCommand(for: DashboardLoader.defaultSkillPath)
            )
        ),
        tessl: tessl,
        fleet: FleetSignal(
            skillCount: 1,
            groupCount: 1,
            largestGroupName: "agent-ops",
            largestGroupCount: 1,
            metadataCount: 1,
            referencesCount: 1,
            evalsCount: 1,
            selectedSkillPath: DashboardLoader.defaultSkillPath,
            inventoryCommand: DashboardLoader.copyCommand(root: DashboardLoader.defaultRepoRoot, command: DashboardLoader.allSkillsInventoryCommand)
        ),
        pipeline: PipelineCandidate(
            fingerprint: "review-fixture-v1",
            governedInputPaths: [
                "Skills/agent-ops/improve-agent-native/SKILL.md",
                "Skills/agent-ops/improve-agent-native/references/risk-modes.md",
                "Skills/agent-ops/improve-agent-native/evals/scenarios.json"
            ],
            observedAt: Date(timeIntervalSince1970: 0),
            stageReceipts: [
                PipelineStageReceipt(
                    stage: .candidateBaseline,
                    candidateFingerprint: "review-fixture-v1",
                    evidenceStatus: .reviewRequired,
                    stageScore: nil,
                    command: DashboardLoader.copyCommand(
                        root: DashboardLoader.defaultRepoRoot,
                        command: DashboardLoader.sdkStartCommand(for: DashboardLoader.defaultSkillPath)
                    ),
                    receiptPath: nil,
                    modelProfile: "local-identity",
                    observedAt: Date(timeIntervalSince1970: 0),
                    nextAction: "Canonical package digest missing"
                ),
                PipelineStageReceipt(
                    stage: .mechanicalValidation,
                    candidateFingerprint: "review-fixture-v1",
                    evidenceStatus: .passed,
                    stageScore: 50,
                    command: DashboardLoader.copyCommand(root: DashboardLoader.defaultRepoRoot, command: DashboardLoader.packageCommand),
                    receiptPath: "fixture:package-verify",
                    modelProfile: "local-package",
                    observedAt: Date(timeIntervalSince1970: 0),
                    nextAction: "Package verify passed · Strict audit missing",
                    completedChecks: 1,
                    requiredChecks: 2
                ),
                PipelineStageReceipt(
                    stage: .securityReview,
                    candidateFingerprint: "review-fixture-v1",
                    evidenceStatus: .reviewRequired,
                    stageScore: 35,
                    command: DashboardLoader.copyCommand(
                        root: DashboardLoader.defaultRepoRoot,
                        command: DashboardLoader.securityCommand(for: DashboardLoader.defaultSkillPath)
                    ),
                    receiptPath: "fixture:risk-modes",
                    modelProfile: "local-security",
                    observedAt: Date(timeIntervalSince1970: 0),
                    nextAction: "Risk taxonomy observed early · full receipt missing"
                ),
                PipelineStageReceipt(
                    stage: .evalPreparation,
                    candidateFingerprint: "review-fixture-v1",
                    evidenceStatus: .passed,
                    stageScore: 50,
                    command: DashboardLoader.copyCommand(
                        root: DashboardLoader.defaultRepoRoot,
                        command: DashboardLoader.impactCommand(for: DashboardLoader.defaultSkillPath)
                    ),
                    receiptPath: "fixture:scenario-quality",
                    modelProfile: "eval-preparation",
                    observedAt: Date(timeIntervalSince1970: 0),
                    nextAction: "Scenario readiness 71 / 71 · scorer & calibration missing",
                    completedChecks: 1,
                    requiredChecks: 3
                ),
                PipelineStageReceipt(
                    stage: .ossLocal,
                    candidateFingerprint: "review-fixture-v1",
                    evidenceStatus: .unproven,
                    stageScore: nil,
                    command: "",
                    receiptPath: nil,
                    modelProfile: "oss-local",
                    observedAt: nil,
                    nextAction: "Eval local profile · Unproven"
                ),
                PipelineStageReceipt(
                    stage: .ossCloud,
                    candidateFingerprint: "review-fixture-v1",
                    evidenceStatus: .unproven,
                    stageScore: nil,
                    command: "",
                    receiptPath: nil,
                    modelProfile: "oss-cloud",
                    observedAt: nil,
                    nextAction: "Eval cloud profile · Same scenario IDs required"
                ),
                PipelineStageReceipt(
                    stage: .tesslStaging,
                    candidateFingerprint: "review-fixture-v1",
                    evidenceStatus: .unproven,
                    stageScore: nil,
                    command: "",
                    receiptPath: nil,
                    modelProfile: "tessl-staging",
                    observedAt: nil,
                    nextAction: "Local proof · dry run · handoff"
                ),
                PipelineStageReceipt(
                    stage: .tesslLiveRegistry,
                    candidateFingerprint: "review-fixture-v1",
                    evidenceStatus: .unproven,
                    stageScore: nil,
                    command: "",
                    receiptPath: nil,
                    modelProfile: "tessl-live",
                    observedAt: nil,
                    nextAction: "Publish receipt · registry visibility"
                ),
                PipelineStageReceipt(
                    stage: .liveScoreAndRuntime,
                    candidateFingerprint: "review-fixture-v1",
                    evidenceStatus: .unproven,
                    stageScore: nil,
                    command: "",
                    receiptPath: nil,
                    modelProfile: "live-runtime",
                    observedAt: nil,
                    nextAction: "Installed digest · doctor · observed behavior"
                )
            ]
        ),
        refreshedAt: Date(timeIntervalSince1970: 0),
        error: nil
        )
    }
}
