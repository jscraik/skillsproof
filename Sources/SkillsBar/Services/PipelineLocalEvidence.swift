import Foundation
import SkillsBarCore

extension PipelineEvidenceLoader {
    func identityReceipt(_ decision: CandidateIdentity.Decision) -> PipelineStageReceipt {
        let digest = decision.candidate?.digest
        let command = DashboardLoader.copyCommand(
            root: root,
            command: DashboardLoader.packageBuildCommand(for: selectedSkillPath)
        )
        return PipelineStageReceipt(
            stage: .candidateBaseline,
            candidateFingerprint: evidenceFingerprint,
            evidenceStatus: digest == nil ? .blocked : .passed,
            stageScore: digest == nil ? nil : 100,
            command: command,
            receiptPath: nil,
            modelProfile: digest,
            observedAt: digest == nil ? nil : observedAt,
            nextAction: decision.action
        )
    }
    func mechanicalReceipt(candidate: CandidateIdentity?) -> PipelineStageReceipt {
        let packagePassed = packageVerifyPassed
        let auditPassed = strictAuditPassed
        let status: PipelineEvidenceStatus
        if candidate == nil {
            status = .unproven
        } else if packagePassed && auditPassed {
            status = .passed
        } else if packagePassed || auditPassed {
            status = .reviewRequired
        } else {
            status = .blocked
        }
        return PipelineStageReceipt(
            stage: .mechanicalValidation,
            candidateFingerprint: evidenceFingerprint,
            evidenceStatus: status,
            stageScore: status == .passed ? 100 : (packagePassed || auditPassed ? 50 : nil),
            command: DashboardLoader.copyCommand(
                root: root,
                command: DashboardLoader.mechanicalEvidenceCommand(for: selectedSkillPath)
            ),
            receiptPath: nil,
            modelProfile: "local-package",
            observedAt: packagePassed || auditPassed ? observedAt : nil,
            nextAction: "Package verify \(packagePassed ? "passed" : "missing") · strict audit \(auditPassed ? "passed" : "missing")",
            completedChecks: [packagePassed, auditPassed].filter { $0 }.count,
            requiredChecks: 2
        )
    }

    func securityReceipt(candidate: CandidateIdentity?) -> PipelineStageReceipt {
        let resultDigest = checks.securityRiskModes.json?.string(
            at: ["data", "skills_sdk_risk_mode_taxonomy", "package_digest"]
        )
        let command = DashboardLoader.copyCommand(
            root: root,
            command: DashboardLoader.securityCommand(for: selectedSkillPath)
        )
        guard let candidate else {
            return PipelineStageReceipt(
                stage: .securityReview,
                candidateFingerprint: evidenceFingerprint,
                evidenceStatus: .unproven,
                stageScore: nil,
                command: command,
                receiptPath: nil,
                modelProfile: "local-security",
                observedAt: nil,
                nextAction: "Canonical digest required before security evidence"
            )
        }
        guard commandSucceeded(checks.securityRiskModes), resultDigest == candidate.digest else {
            return PipelineStageReceipt(
                stage: .securityReview,
                candidateFingerprint: evidenceFingerprint,
                evidenceStatus: resultDigest == nil ? .blocked : .stale,
                stageScore: nil,
                command: command,
                receiptPath: nil,
                modelProfile: "local-security",
                observedAt: nil,
                nextAction: resultDigest == nil
                    ? "Candidate-bound security receipt unavailable"
                    : "Security receipt belongs to a different package digest"
            )
        }

        let rows = checks.securityRiskModes.json?.arrayOfDictionaries(
            at: ["data", "skills_sdk_risk_mode_taxonomy", "receipt", "mode_results"]
        ) ?? []
        let detected = rows.filter { ($0["status"] as? String) == "detected" }
        let severe = detected.filter {
            let severity = ($0["severity"] as? String)?.lowercased()
            return severity == "critical" || severity == "high"
        }
        let governedLane = securityLaneReceipt(candidate: candidate)
        let governedPath = path(from: governedLane)
        let governedAction: String
        let cleanStatus: PipelineEvidenceStatus
        switch governedLane {
        case .passed:
            cleanStatus = .passed
            governedAction = "Full governed security receipt is current"
        case .stale:
            cleanStatus = .stale
            governedAction = "Full governed security receipt belongs to a different package digest"
        case let .blocked(_, reason):
            cleanStatus = .blocked
            governedAction = reason
        case let .unproven(reason):
            cleanStatus = .unproven
            governedAction = reason
        }
        let evidenceStatus: PipelineEvidenceStatus = severe.isEmpty ? cleanStatus : .reviewRequired
        return PipelineStageReceipt(
            stage: .securityReview,
            candidateFingerprint: evidenceFingerprint,
            evidenceStatus: evidenceStatus,
            stageScore: evidenceStatus == .passed ? 100 : (severe.isEmpty ? nil : max(0, 100 - severe.count * 20)),
            command: command,
            receiptPath: governedPath,
            modelProfile: "local-security",
            observedAt: evidenceStatus.isCurrentEvidence ? observedAt : nil,
            nextAction: severe.isEmpty
                ? governedAction
                : "Review \(severe.count) critical/high security finding\(severe.count == 1 ? "" : "s") · \(governedAction.lowercased())"
        )
    }

    private func securityLaneReceipt(candidate: CandidateIdentity) -> ReceiptState {
        let skillName = URL(fileURLWithPath: selectedSkillPath).deletingLastPathComponent().lastPathComponent
        let url = root
            .appendingPathComponent(".harness/evidence/skills-sdk/oss-security")
            .appendingPathComponent("\(skillName)-security-lane-receipt.json")
        let relative = relativePath(url)
        guard let wrapper = loadObject(url),
              wrapper["status"] as? String == "success",
              let data = wrapper["data"] as? [String: Any],
              let lane = data["skills_sdk_security_lane"] as? [String: Any],
              let receipt = lane["receipt"] as? [String: Any],
              receipt["schema_version"] as? String == "skills-sdk.security-lane-receipt.v0",
              receipt["status"] as? String == "pass",
              let receiptDigest = receipt["package_digest"] as? String,
              let laneDigest = receipt["security_lane_digest"] as? String,
              CandidateIdentity.isPackageDigest(receiptDigest),
              CandidateIdentity.isPackageDigest(laneDigest),
              receipt["execution_performed"] as? Bool == false,
              receipt["network_accessed"] as? Bool == false,
              receipt["credentials_accessed"] as? Bool == false,
              receipt["mutation_performed"] as? Bool == false else {
            return .unproven(reason: "Full governed security receipt is missing or malformed")
        }
        guard receiptDigest == candidate.digest else {
            return .stale(path: relative)
        }
        return .passed(path: relative, scenarioIDs: [])
    }

    func preparationReceipt(candidate: CandidateIdentity?) -> PipelineStageReceipt {
        let scenario = scenarioQualityPassed
        let scorer = scorerQualityPassed
        let calibration = scorerCalibrationPassed
        let passedCount = [scenario, scorer, calibration].filter { $0 }.count
        let status: PipelineEvidenceStatus
        if candidate == nil { status = .unproven }
        else if passedCount == 3 { status = .passed }
        else if passedCount > 0 { status = .reviewRequired }
        else { status = .blocked }
        return PipelineStageReceipt(
            stage: .evalPreparation,
            candidateFingerprint: evidenceFingerprint,
            evidenceStatus: status,
            stageScore: passedCount == 0 ? nil : Int((Double(passedCount) / 3.0 * 100).rounded()),
            command: DashboardLoader.copyCommand(
                root: root,
                command: DashboardLoader.evalPreparationCommand(for: selectedSkillPath)
            ),
            receiptPath: nil,
            modelProfile: "eval-preparation",
            observedAt: passedCount == 0 ? nil : observedAt,
            nextAction: "Scenario \(scenario ? "passed" : "missing") · scorer \(scorer ? "passed" : "missing") · calibration \(calibration ? "passed" : "missing")",
            completedChecks: passedCount,
            requiredChecks: 3
        )
    }

    private var packageVerifyPassed: Bool {
        guard commandSucceeded(checks.packageVerify), let payload = checks.packageVerify.json else { return false }
        let checks = payload.arrayOfDictionaries(at: ["data", "skill_package_verification", "checks"])
        return payload.string(at: ["data", "skill_package_verification", "status"]) == "pass"
            && !checks.isEmpty
            && checks.allSatisfy { ($0["status"] as? String) == "pass" }
    }

    private var strictAuditPassed: Bool {
        guard commandSucceeded(checks.strictAudit), let payload = checks.strictAudit.json else { return false }
        let paths = [
            ["data", "diagnostics", "exit_code"],
            ["data", "security_gate", "exit_code"],
            ["data", "family_benchmarks", "exit_code"],
            ["data", "openclaw_guard", "exit_code"]
        ]
        return paths.allSatisfy { payload.int(at: $0) == 0 }
    }

    private var scenarioQualityPassed: Bool {
        guard commandSucceeded(checks.scenarioQuality), let payload = checks.scenarioQuality.json else { return false }
        let base = ["data", "skills_sdk_eval_scenario_quality"]
        guard payload.string(at: base + ["status"]) == "preview",
              payload.int(at: base + ["blocked_count"]) == 0,
              let count = payload.int(at: base + ["scenario_count"]),
              let ready = payload.int(at: base + ["promotion_ready_count"]),
              count > 0 else { return false }
        return count == ready
    }

    private var scorerQualityPassed: Bool {
        previewPassed(checks.scorerQuality, key: "skills_sdk_eval_scorer_quality")
    }

    private var scorerCalibrationPassed: Bool {
        previewPassed(checks.scorerCalibration, key: "skills_sdk_eval_scorer_calibration")
    }

    private func previewPassed(_ result: CommandResult, key: String) -> Bool {
        guard commandSucceeded(result), let payload = result.json else { return false }
        let base = ["data", key]
        return payload.string(at: base + ["status"]) == "preview"
            && payload.bool(at: base + ["ready"]) == true
            && payload.int(at: base + ["blocked_count"]) == 0
    }

    private func commandSucceeded(_ result: CommandResult) -> Bool {
        result.exitCode == 0 && result.json?.string(at: ["status"]) == "success"
    }
}
