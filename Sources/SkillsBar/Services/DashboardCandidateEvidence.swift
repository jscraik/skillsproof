import Foundation
import SkillsBarCore

extension DashboardLoader {
    static func pipelineCandidate(
        root: URL,
        selectedSkillPath: String,
        evidenceFingerprint: String,
        quality: MetricSignal,
        security: SecuritySignal,
        impact: MetricSignal = MetricSignal(
            score: nil,
            detail: "Scenario readiness unavailable.",
            source: "Local SDK scenario-quality",
            command: ""
        ),
        observedAt: Date = Date()
    ) -> PipelineCandidate {
        let governedInputs = governedInputURLs(root: root, selectedSkillPath: selectedSkillPath)
        let governedPaths = governedInputs.map {
            $0.path.replacingOccurrences(of: root.path + "/", with: "")
        }
        let identityCommand = copyCommand(root: root, command: Self.sdkStartCommand(for: selectedSkillPath))
        let packageCommand = copyCommand(root: root, command: Self.packageCommand(for: selectedSkillPath))
        let impactCommand = copyCommand(root: root, command: Self.impactCommand(for: selectedSkillPath))
        let securityCommand = copyCommand(root: root, command: Self.securityCommand(for: selectedSkillPath))
        guard !governedInputs.isEmpty,
              let fingerprint = PipelineCandidate.fingerprint(for: governedInputs, root: root) else {
            return .unproven(
                fingerprint: "unreadable-candidate",
                governedInputPaths: governedPaths,
                observedAt: observedAt,
                commands: [
                    .candidateBaseline: identityCommand,
                    .mechanicalValidation: packageCommand,
                    .securityReview: securityCommand,
                    .evalPreparation: impactCommand
                ]
            )
        }
        let mechanicalStatus: PipelineEvidenceStatus
        if quality.score == 100 {
            mechanicalStatus = .passed
        } else if quality.score != nil {
            mechanicalStatus = .reviewRequired
        } else {
            mechanicalStatus = .unproven
        }
        let preparationStatus: PipelineEvidenceStatus = impact.score == nil ? .unproven : .passed
        let securityStatus: PipelineEvidenceStatus
        switch security.disposition {
        case .passed: securityStatus = .passed
        case .advisory, .flagged: securityStatus = .reviewRequired
        case .failed: securityStatus = .blocked
        case .pending: securityStatus = .unproven
        }

        return PipelineCandidate(
            fingerprint: fingerprint,
            governedInputPaths: governedPaths,
            observedAt: observedAt,
            stageReceipts: [
                PipelineStageReceipt(
                    stage: .candidateBaseline,
                    candidateFingerprint: evidenceFingerprint,
                    evidenceStatus: .reviewRequired,
                    stageScore: nil,
                    command: identityCommand,
                    receiptPath: nil,
                    modelProfile: "local-identity",
                    observedAt: observedAt,
                    nextAction: "Canonical package digest missing"
                ),
                PipelineStageReceipt(
                    stage: .mechanicalValidation,
                    candidateFingerprint: evidenceFingerprint,
                    evidenceStatus: mechanicalStatus,
                    stageScore: quality.score == nil ? nil : 50,
                    command: packageCommand,
                    receiptPath: nil,
                    modelProfile: "local-package",
                    observedAt: quality.score == nil ? nil : observedAt,
                    nextAction: quality.score == 100
                        ? "Package verify passed · Strict audit missing"
                        : "Package verification unavailable · Strict audit missing"
                ),
                PipelineStageReceipt(
                    stage: .securityReview,
                    candidateFingerprint: evidenceFingerprint,
                    evidenceStatus: securityStatus,
                    stageScore: security.score,
                    command: securityCommand,
                    receiptPath: nil,
                    modelProfile: "local-security",
                    observedAt: security.score == nil ? nil : observedAt,
                    nextAction: security.score == nil
                        ? "Risk taxonomy unavailable · full receipt missing"
                        : "Risk taxonomy observed early · full receipt missing"
                ),
                PipelineStageReceipt(
                    stage: .evalPreparation,
                    candidateFingerprint: evidenceFingerprint,
                    evidenceStatus: preparationStatus,
                    stageScore: impact.score == nil ? nil : 50,
                    command: impactCommand,
                    receiptPath: nil,
                    modelProfile: "eval-preparation",
                    observedAt: impact.score == nil ? nil : observedAt,
                    nextAction: impact.score == nil
                        ? "Scenario readiness unavailable · scorer & calibration missing"
                        : "Scenario readiness \(impact.statusLabel) · scorer & calibration missing"
                ),
                unprovenReceipt(
                    .ossLocal,
                    fingerprint: fingerprint,
                    modelProfile: "oss-local",
                    nextAction: "Eval local profile · Unproven"
                ),
                unprovenReceipt(
                    .ossCloud,
                    fingerprint: fingerprint,
                    modelProfile: "oss-cloud",
                    nextAction: "Eval cloud profile · Same scenario IDs required"
                ),
                unprovenReceipt(
                    .tesslStaging,
                    fingerprint: fingerprint,
                    modelProfile: "tessl-staging",
                    nextAction: "Local proof · dry run · handoff"
                ),
                unprovenReceipt(
                    .tesslLiveRegistry,
                    fingerprint: fingerprint,
                    modelProfile: "tessl-live",
                    nextAction: "Publish receipt · registry visibility"
                ),
                unprovenReceipt(
                    .liveScoreAndRuntime,
                    fingerprint: fingerprint,
                    modelProfile: "live-runtime",
                    nextAction: "Installed digest · doctor · observed behavior"
                )
            ]
        )
    }

    static func productionPipelineCandidate(
        root: URL,
        selectedSkillPath: String,
        evidenceFingerprint: String,
        checks: PipelineEvidenceLoader.LocalChecks,
        tessl: TesslSignal,
        observedAt: Date = Date()
    ) -> PipelineCandidate {
        let governedInputs = governedInputURLs(root: root, selectedSkillPath: selectedSkillPath)
        let governedPaths = governedInputs.map {
            $0.path.replacingOccurrences(of: root.path + "/", with: "")
        }
        guard !governedInputs.isEmpty,
              let fingerprint = PipelineCandidate.fingerprint(for: governedInputs, root: root) else {
            return .unproven(fingerprint: "unreadable-candidate", governedInputPaths: governedPaths, observedAt: observedAt)
        }
        let evidence = PipelineEvidenceLoader(
            root: root,
            selectedSkillPath: selectedSkillPath,
            evidenceFingerprint: evidenceFingerprint,
            checks: checks,
            tessl: tessl,
            observedAt: observedAt
        )
        return PipelineCandidate(
            fingerprint: fingerprint,
            governedInputPaths: governedPaths,
            observedAt: observedAt,
            stageReceipts: evidence.stageReceipts()
        )
    }

    private static func unprovenReceipt(
        _ stage: PipelineStage,
        fingerprint: String,
        modelProfile: String,
        nextAction: String
    ) -> PipelineStageReceipt {
        PipelineStageReceipt(
            stage: stage,
            candidateFingerprint: fingerprint,
            evidenceStatus: .unproven,
            stageScore: nil,
            command: "",
            receiptPath: nil,
            modelProfile: modelProfile,
            observedAt: nil,
            nextAction: nextAction
        )
    }

    static func candidateFingerprint(root: URL, selectedSkillPath: String) -> String {
        PipelineCandidate.fingerprint(
            for: governedInputURLs(root: root, selectedSkillPath: selectedSkillPath),
            root: root
        ) ?? "unreadable-candidate"
    }

    static func isContained(_ child: URL, beneath parent: URL) -> Bool {
        let parentPath = parent.path.hasSuffix("/") ? parent.path : parent.path + "/"
        return child.path == parent.path || child.path.hasPrefix(parentPath)
    }

    private static func governedInputURLs(root: URL, selectedSkillPath: String) -> [URL] {
        let resolvedRoot = root.standardizedFileURL.resolvingSymlinksInPath()
        let skillsRoot = resolvedRoot.appendingPathComponent("Skills")
            .standardizedFileURL
            .resolvingSymlinksInPath()
        let skillURL = resolvedRoot.appendingPathComponent(selectedSkillPath)
            .standardizedFileURL
            .resolvingSymlinksInPath()
        guard isContained(skillURL, beneath: skillsRoot),
              FileManager.default.fileExists(atPath: skillURL.path) else { return [] }
        let skillDirectory = skillURL.deletingLastPathComponent()
        guard let enumerator = FileManager.default.enumerator(
            at: skillDirectory,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return [skillURL] }
        let packageFiles = enumerator.compactMap { $0 as? URL }
            .map { $0.standardizedFileURL.resolvingSymlinksInPath() }
            .filter { url in
                guard isContained(url, beneath: skillsRoot),
                      let values = try? url.resourceValues(forKeys: [.isRegularFileKey]),
                      values.isRegularFile == true else { return false }
                return url != skillURL
            }
        return ([skillURL] + packageFiles)
        .filter { FileManager.default.fileExists(atPath: $0.path) }
        .reduce(into: [URL]()) { result, url in
            if !result.contains(where: { $0.path == url.path }) { result.append(url) }
        }
        .sorted { $0.path < $1.path }
    }
}
