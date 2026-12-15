import Foundation
import SkillsBarCore

extension PipelineEvidenceLoader {
    func boundGate(_ gateID: String, candidate: CandidateIdentity) -> ReceiptState {
        let chainPath = handoffDirectory.appendingPathComponent("gate-chain.json")
        guard let chain = loadObject(chainPath),
              chain["schema_version"] as? String == "skills-sdk.gate-chain.v1",
              let gates = chain["gates"] as? [[String: Any]],
              gateChainIsCanonical(gates, through: gateID),
              let gate = gates.first(where: { ($0["id"] as? String) == gateID }),
              (gate["status"] as? String) == "pass",
              let rawReceiptPath = gate["receipt_path"] as? String,
              let receiptURL = safeURL(rawReceiptPath) else {
            return .unproven(reason: "Missing governed \(gateID) gate-chain entry")
        }
        return validateReleaseReceipt(receiptURL, expectedGate: gateID, candidate: candidate)
    }

    func combinedGate(
        _ gateIDs: [String],
        candidate: CandidateIdentity,
        expectedScenarioIDs: [String]
    ) -> ReceiptState {
        guard !expectedScenarioIDs.isEmpty else {
            return .unproven(reason: "Candidate-bound scenario identities are required before Tessl staging")
        }
        var paths: [String] = []
        let expected = expectedScenarioIDs.sorted()
        for gateID in gateIDs {
            let state = boundGate(gateID, candidate: candidate)
            switch state {
            case let .passed(path, scenarioIDs):
                guard scenarioIDs.sorted() == expected else {
                    return .blocked(path: path, reason: "\(gateID) scenario IDs do not match Eval local proof")
                }
                paths.append(path)
            case .stale:
                return state
            case .blocked:
                return state
            case .unproven:
                return state
            }
        }
        return .passed(path: paths.joined(separator: ", "), scenarioIDs: expected)
    }

    func publicationGate(candidate: CandidateIdentity) -> ReceiptState {
        let combined = releaseReceipt(named: "tessl_live_registry", candidate: candidate)
        if case .passed = combined {
            guard registryReceiptBindsCandidate(candidate: candidate) else {
                return .blocked(
                    path: path(from: combined) ?? "",
                    reason: "Live Tessl registry receipt lacks an explicit candidate package digest"
                )
            }
            return registryObservationBlocker(candidate: candidate).map {
                .blocked(path: path(from: combined) ?? "", reason: $0)
            } ?? combined
        }
        let publication = releaseReceipt(named: "tessl_publication", candidate: candidate)
        let score = releaseReceipt(named: "tessl_score", candidate: candidate)
        guard case let .passed(publicationPath, publicationIDs) = publication,
              case let .passed(scorePath, scoreIDs) = score else {
            if case .stale = publication { return publication }
            if case .stale = score { return score }
            return .unproven(reason: "Candidate-bound Tessl publication and score receipts are required")
        }
        if let blocker = registryObservationBlocker(candidate: candidate) {
            return .blocked(
                path: [publicationPath, scorePath].joined(separator: ", "),
                reason: blocker
            )
        }
        return .passed(
            path: [publicationPath, scorePath].joined(separator: ", "),
            scenarioIDs: Array(Set(publicationIDs + scoreIDs)).sorted()
        )
    }

    private func registryReceiptBindsCandidate(candidate: CandidateIdentity) -> Bool {
        let receiptURL = handoffDirectory.appendingPathComponent("release-gate-tessl_live_registry.json")
        guard let receipt = loadObject(receiptURL),
              let refs = receipt["evidence_refs"] as? [String] else { return false }
        var documents: [Any] = [receipt]
        for ref in refs {
            guard let url = safeURL(ref), let object = loadObject(url) else { return false }
            documents.append(object)
        }
        let registryDigests = documents.flatMap { collectStrings(named: "registry_package_digest", in: $0) }
        return candidate.binds(registryDigests)
    }

    private func releaseReceipt(named gateID: String, candidate: CandidateIdentity) -> ReceiptState {
        let url = handoffDirectory.appendingPathComponent("release-gate-\(gateID).json")
        guard fileManager.fileExists(atPath: url.path) else {
            return .unproven(reason: "Missing \(gateID) receipt")
        }
        return validateReleaseReceipt(url, expectedGate: gateID, candidate: candidate)
    }

    private func validateReleaseReceipt(
        _ receiptURL: URL,
        expectedGate: String,
        candidate: CandidateIdentity
    ) -> ReceiptState {
        let relativeReceipt = relativePath(receiptURL)
        guard let receipt = loadObject(receiptURL),
              receipt["schema_version"] as? String == "skills-sdk.release-gate-receipt.v1",
              receipt["gate"] as? String == expectedGate,
              receipt["status"] as? String == "pass",
              nonblank(receipt["what_this_proves"]),
              nonblank(receipt["what_this_does_not_prove"]),
              let refs = receipt["evidence_refs"] as? [String],
              !refs.isEmpty else {
            return .unproven(reason: "Malformed \(expectedGate) release receipt")
        }

        var documents: [Any] = [receipt]
        for ref in refs {
            guard let url = safeURL(ref), let object = loadObject(url) else {
                return .blocked(path: relativeReceipt, reason: "Missing or unsafe evidence reference for \(expectedGate)")
            }
            documents.append(object)
        }
        let digests = documents.flatMap { collectStrings(named: "package_digest", in: $0) }
        guard !digests.isEmpty else {
            return .unproven(reason: "\(expectedGate) receipt is not bound to a package digest")
        }
        guard candidate.binds(digests) else {
            return .stale(path: relativeReceipt)
        }
        let receiptScenarioIDs = Array(Set(documents.flatMap { scenarioIDs(in: $0) })).sorted()
        let scenarioBoundGates = [
            "oss_local", "oss_cloud", "tessl_local_proof", "tessl_dry_run",
            "handoff_readiness", "tessl_score"
        ]
        if scenarioBoundGates.contains(expectedGate), receiptScenarioIDs.isEmpty {
            return .unproven(reason: "\(expectedGate) receipt does not identify its scenarios")
        }
        return .passed(path: relativeReceipt, scenarioIDs: receiptScenarioIDs)
    }

    func runtimeGate(candidate: CandidateIdentity) -> ReceiptState {
        let skillName = URL(fileURLWithPath: selectedSkillPath).deletingLastPathComponent().lastPathComponent
        let runtimeRoot = root
            .appendingPathComponent(".harness/evidence/runtime-proof")
            .appendingPathComponent(skillName)
        guard let enumerator = fileManager.enumerator(
            at: runtimeRoot,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return .unproven(reason: "Runtime proof directory is missing")
        }
        let cards = enumerator.compactMap { $0 as? URL }
            .filter { $0.lastPathComponent == "runtime-card.json" }
            .sorted { $0.path < $1.path }
        var sawMismatch: URL?
        var sawCurrentBlocked: (URL, String)?
        for cardURL in cards {
            guard let card = loadObject(cardURL),
                  String(describing: card["schema_version"] ?? "") == "1",
                  card["skill_handle"] as? String == skillName else { continue }
            let digests = collectStrings(named: "package_digest", in: card)
            guard !digests.isEmpty else { continue }
            guard candidate.binds(digests) else {
                sawMismatch = cardURL
                continue
            }
            let status = (card["runtime_status"] as? String ?? "").lowercased()
            let installedDigests = collectStrings(named: "installed_digest", in: card)
            let doctorStatuses = collectStrings(named: "doctor_status", in: card)
            let behaviorStatuses = collectStrings(named: "observed_behavior_status", in: card)
            let runtimeComplete = installedDigests == [candidate.digest]
                && doctorStatuses.contains(where: Self.isPassStatus)
                && behaviorStatuses.contains(where: Self.isPassStatus)
            if (status == "pass" || status == "passed" || status == "success"), runtimeComplete {
                return .passed(path: relativePath(cardURL), scenarioIDs: [])
            }
            sawCurrentBlocked = (
                cardURL,
                runtimeComplete
                    ? "Runtime receipt is \(status.isEmpty ? "not passed" : status)"
                    : "Runtime receipt lacks matching installed digest, doctor pass, or observed behavior"
            )
        }
        if let sawCurrentBlocked {
            return .blocked(path: relativePath(sawCurrentBlocked.0), reason: sawCurrentBlocked.1)
        }
        if let sawMismatch {
            return .stale(path: relativePath(sawMismatch))
        }
        return .unproven(reason: "No runtime card is bound to the current package digest")
    }

    private func gateChainIsCanonical(_ gates: [[String: Any]], through gateID: String) -> Bool {
        let canonical = [
            "sdk_start", "strict_audit", "package_verify", "security_risk_modes",
            "scenario_quality", "scorer_quality", "scorer_calibration", "oss_local",
            "oss_cloud", "tessl_local_proof", "tessl_dry_run", "handoff_readiness"
        ]
        guard let targetIndex = canonical.firstIndex(of: gateID) else { return false }
        let required = Array(gates.prefix(targetIndex + 1))
        let ids = required.compactMap { $0["id"] as? String }
        return ids == Array(canonical.prefix(targetIndex + 1))
            && required.allSatisfy { ($0["status"] as? String)?.lowercased() == "pass" }
    }

    private func registryObservationBlocker(candidate: CandidateIdentity) -> String? {
        guard tessl.ok, tessl.dataOrigin == .liveCLI else {
            return "Candidate receipt exists, but live Tessl registry confirmation is unavailable"
        }
        guard tessl.registryScore != nil else {
            return "Live Tessl registry confirmation has no score"
        }
        guard let visibility = tessl.registryVisibility?.lowercased(),
              visibility == "private" || visibility == "public" else {
            return "Live Tessl registry confirmation has no governed visibility"
        }
        guard let packageVersion = candidate.version,
              let registryVersion = tessl.registryVersion,
              normalizeSemanticVersion(packageVersion) == normalizeSemanticVersion(registryVersion) else {
            return "Live Tessl registry version does not match the current package version"
        }
        return nil
    }
}
