import Foundation
import SkillsBarCore

extension DashboardLoader {
    func qualitySignal(from result: CommandResult, root: URL, command rawCommand: String) -> MetricSignal {
        let command = Self.copyCommand(root: root, command: rawCommand)
        guard result.exitCode == 0, let payload = result.json else {
            return MetricSignal(
                score: nil,
                detail: "Blocked: \(result.shortFailure)",
                source: "Local SDK package verify",
                command: command
            )
        }
        let status = payload.firstString(for: ["status"]) ?? "unknown"
        return MetricSignal(
            score: status == "success" ? 100 : 70,
            detail: "Package verify reported \(status).",
            source: "Local SDK package verify",
            command: command
        )
    }

    func impactSignal(from result: CommandResult, root: URL, command rawCommand: String) -> MetricSignal {
        let command = Self.copyCommand(root: root, command: rawCommand)
        guard result.exitCode == 0, let payload = result.json else {
            return MetricSignal(
                score: nil,
                detail: "Blocked: \(result.shortFailure)",
                source: "Local SDK scenario-quality",
                command: command
            )
        }
        let total = payload.firstInt(for: ["scenario_count", "case_count", "total"])
        let ready = payload.firstInt(for: ["promotion_ready_count", "passed_count", "ready_count"])
        if let total, let ready, total > 0 {
            let score = Int((Double(ready) / Double(total) * 100.0).rounded())
            return MetricSignal(
                score: score,
                detail: "\(ready)/\(total) eval scenarios available.",
                source: "Local SDK scenario-quality",
                command: command,
                statusOverride: "\(ready)/\(total)"
            )
        }
        let status = payload.firstString(for: ["status"]) ?? "success"
        return MetricSignal(
            score: nil,
            detail: "Inspect: scenario-quality returned \(status), but count fields were unavailable.",
            source: "Local SDK scenario-quality",
            command: command
        )
    }

    func securitySignal(from result: CommandResult, root: URL, command rawCommand: String) -> SecuritySignal {
        let inspectCommand = Self.copyCommand(root: root, command: rawCommand)
        guard result.exitCode == 0, let payload = result.json else {
            return SecuritySignal(
                score: nil,
                status: "Pending",
                detail: "Blocked: \(result.shortFailure)",
                sourceLabel: "Local SDK",
                segmentCount: 0,
                inspectCommand: inspectCommand
            )
        }
        let receiptPath = ["data", "skills_sdk_risk_mode_taxonomy", "receipt"]
        let status = payload.string(at: receiptPath + ["status"]) ?? payload.firstString(for: ["status"]) ?? "success"
        let detectedModes = Set(payload.stringArray(at: receiptPath + ["detected_modes"]))
        let detectedRows = payload.arrayOfDictionaries(at: receiptPath + ["mode_results"]).filter { row in
            guard (row["status"] as? String) == "detected" else { return false }
            guard !detectedModes.isEmpty, let mode = row["mode"] as? String else { return true }
            return detectedModes.contains(mode)
        }
        let severities = detectedRows.compactMap { $0["severity"] as? String }
        if !detectedRows.isEmpty {
            let score = securityScore(for: severities)
            let detail = "\(detectedRows.count) risk modes: \(severitySummary(for: severities))."
            return SecuritySignal(
                score: score,
                status: "Flagged",
                detail: detail,
                sourceLabel: "Local SDK risk-modes",
                segmentCount: min(max(detectedRows.count, 1), 5),
                inspectCommand: inspectCommand
            )
        }
        let detail = "No risk mode signals detected."
        return SecuritySignal(
            score: status == "success" ? 100 : 70,
            status: status == "success" ? "Passed" : status.capitalized,
            detail: detail,
            sourceLabel: "Local SDK risk-modes",
            segmentCount: status == "success" ? 4 : 2,
            inspectCommand: inspectCommand
        )
    }

    private func securityScore(for severities: [String]) -> Int {
        let penalty = severities.reduce(0) { total, severity in
            switch severity.lowercased() {
            case "critical": return total + 35
            case "high": return total + 15
            case "medium": return total + 8
            case "low": return total + 4
            default: return total + 10
            }
        }
        return max(0, 100 - penalty)
    }

    private func severitySummary(for severities: [String]) -> String {
        let grouped = Dictionary(grouping: severities.map { $0.lowercased() }, by: { $0 })
        let order = ["critical", "high", "medium", "low"]
        let parts = order.compactMap { severity -> String? in
            guard let count = grouped[severity]?.count, count > 0 else { return nil }
            return "\(count) \(severity)"
        }
        return parts.isEmpty ? "severity unavailable" : parts.joined(separator: ", ")
    }
}
