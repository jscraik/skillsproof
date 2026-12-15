import AppKit
import SwiftUI

struct TesslRegistryPresentation {
    let isLive: Bool
    let hasRegistrySnapshot: Bool
    let isHistorical: Bool
    let hasCurrentCandidateDigest: Bool
    let statusLabel: String
    let statusTone: StatusTone
    let compactCaption: String
    let versionText: String
    let observedText: String

    init(dashboard: SkillDashboard, now: Date = Date()) {
        isLive = dashboard.tessl.dataOrigin == .liveCLI
        hasRegistrySnapshot = dashboard.tessl.registryScore != nil
            || dashboard.tessl.registryVersion != nil
            || dashboard.tessl.registryQualityScore != nil
            || dashboard.tessl.registryImpactScore != nil
            || dashboard.tessl.registrySecurityLabel != nil
        isHistorical = dashboard.tessl.dataOrigin == .cached
            || dashboard.tessl.dataOrigin == .fixture
            || (dashboard.tessl.dataOrigin == .unavailable && hasRegistrySnapshot)
        hasCurrentCandidateDigest = dashboard.pipeline.orderedReceipts
            .first(where: { $0.stage == .candidateBaseline })?.evidenceStatus == .passed

        if dashboard.registryPath.isEmpty {
            statusLabel = "NOT LINKED"
            statusTone = .pending
        } else if isLive {
            statusLabel = "LIVE"
            statusTone = .advisory
        } else if !dashboard.tessl.cliAvailable {
            statusLabel = "CLI UNAVAILABLE"
            statusTone = hasRegistrySnapshot ? .pending : .warning
        } else if isHistorical {
            statusLabel = "LAST KNOWN"
            statusTone = .pending
        } else {
            statusLabel = "UNAVAILABLE"
            statusTone = .warning
        }

        compactCaption = dashboard.registryPath.isEmpty
            ? "Installed inventory · no registry identity established."
            : (!dashboard.tessl.cliAvailable && !hasRegistrySnapshot
                ? "No cached evidence · separate from local proof."
                : dashboard.registryEvidenceCaption)

        if let version = dashboard.tessl.registryVersion, !version.isEmpty {
            versionText = "v" + version.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
        } else {
            versionText = "version unavailable"
        }

        if let observation = dashboard.tessl.observedAt ?? (isLive ? dashboard.refreshedAt : nil),
           observation.timeIntervalSince1970 > 0,
           now.timeIntervalSince(observation) >= 0 {
            let elapsed = now.timeIntervalSince(observation)
            if elapsed < 60 {
                observedText = "observed \(max(1, Int(elapsed.rounded())))s ago"
            } else if elapsed < 3_600 {
                observedText = "observed \(Int(elapsed / 60))m ago"
            } else {
                observedText = "observed \(Int(elapsed / 3_600))h ago"
            }
        } else {
            observedText = "last observation unavailable"
        }
    }
}
