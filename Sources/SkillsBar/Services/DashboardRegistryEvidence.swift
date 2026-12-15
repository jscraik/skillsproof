import Foundation
import SkillsBarCore

extension DashboardLoader {
    func tesslSignal(root: URL, registryPath: String) async -> TesslSignal {
        await Task.detached(priority: .utility) {
            tesslSignalSync(root: root, registryPath: registryPath)
        }.value
    }

    func tesslSignalSync(root: URL, registryPath: String) -> TesslSignal {
        if let fixture = tesslFixtureSignal(registryPath: registryPath) {
            return fixture
        }

        let tessl = Self.tesslCommand(environment: environment)
        let cachedRegistry = TesslRegistryCache().load(registryPath: registryPath)?.cachedSignal
        let cachedVersion = TesslSessionCache.shared.version(for: tessl) ?? cachedRegistry?.cliVersion
        let version: String
        if let cachedVersion {
            version = cachedVersion
        } else {
            let versionResult = Shell.run("\(tessl) --version", cwd: root, timeout: 5)
            guard versionResult.exitCode == 0 else {
                if let cached = TesslRegistryCache().load(registryPath: registryPath) {
                    return cached.cachedSignal
                }
                return TesslSignal(
                    ok: false,
                    cliAvailable: false,
                    authenticated: false,
                    displayStatus: "CLI missing",
                    detail: "Tessl CLI was not found on PATH.",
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
                )
            }
            version = versionResult.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            TesslSessionCache.shared.store(version: version, for: tessl)
        }

        let searchCommand = "\(tessl) search --json --type skills \(Self.shellQuoted(registryPath))"
        let search = Shell.run(searchCommand, cwd: root, timeout: 20)
        guard search.exitCode == 0 else {
            let cliMissing = search.exitCode == 127
                || search.combinedOutput.localizedCaseInsensitiveContains("not found")
            if cliMissing, let cachedRegistry {
                return cachedRegistry
            }
            let authExpired = search.combinedOutput.localizedCaseInsensitiveContains("401")
                || search.combinedOutput.localizedCaseInsensitiveContains("login")
                || search.combinedOutput.localizedCaseInsensitiveContains("auth")
            return TesslSignal(
                ok: false,
                cliAvailable: !cliMissing,
                authenticated: !cliMissing && !authExpired,
                displayStatus: cliMissing ? "CLI missing" : (authExpired ? "Auth expired" : "Search blocked"),
                detail: search.shortFailure,
                cliVersion: version.isEmpty ? nil : version,
                registryScore: nil,
                registryVersion: nil,
                registryQualityScore: nil,
                registryImpactScore: nil,
                registrySecurityLabel: nil,
                registryEvalCount: nil,
                registryImprovementMultiplier: nil,
                registryVisibility: nil,
                recoveryCommand: cliMissing
                    ? "tessl --version"
                    : (authExpired ? "tessl login" : "tessl search --type skills \(registryPath)")
            )
        }
        let metadata = TesslRegistryMetadata(payload: search.json, registryPath: registryPath)
        let detailVisibility: String?
        if metadata.visibility == nil {
            let detail = Shell.run("\(tessl) plugin info \(Self.shellQuoted(registryPath))", cwd: root, timeout: 20)
            detailVisibility = detail.exitCode == 0 ? Self.tesslVisibility(fromPluginInfo: detail.stdout) : nil
        } else {
            detailVisibility = nil
        }

        let signal = TesslSignal(
            ok: true,
            cliAvailable: true,
            authenticated: true,
            displayStatus: metadata.score == nil ? "Connected" : "Scored",
            detail: metadata.score.map { "Registry returned score \($0); local evidence remains separate." } ?? "Registry search returned metadata for this authenticated Tessl session.",
            cliVersion: version.isEmpty ? nil : version,
            registryScore: metadata.score,
            registryVersion: metadata.version,
            registryQualityScore: metadata.qualityScore,
            registryImpactScore: metadata.impactScore,
            registrySecurityLabel: metadata.securityLabel,
            registryEvalCount: metadata.evalCount,
            registryImprovementMultiplier: metadata.improvementMultiplier,
            registryVisibility: detailVisibility ?? metadata.visibility,
            dataOrigin: .liveCLI,
            recoveryCommand: "tessl install \(registryPath)"
        )
        TesslRegistryCache().save(registryPath: registryPath, signal: signal)
        return signal
    }

    func tesslFixtureSignal(registryPath: String) -> TesslSignal? {
        #if DEBUG
        guard environment["TESSL_REGISTRY_FIXTURE"] == "1"
                || environment["TESSL_REGISTRY_FIXTURE_SCORE"] != nil
                || environment["TESSL_REGISTRY_FIXTURE_MODE"] != nil else { return nil }
        let mode = environment["TESSL_REGISTRY_FIXTURE_MODE"] ?? "live"
        let rawScore = environment["TESSL_REGISTRY_FIXTURE_SCORE"]
        let score = rawScore.flatMap(Int.init).flatMap { (0...100).contains($0) ? $0 : nil }
        return TesslSignal(
            ok: mode != "cached",
            cliAvailable: mode != "cached",
            authenticated: mode != "cached",
            displayStatus: mode == "cached" ? "CLI unavailable" : (score == nil ? "Connected" : "Scored"),
            detail: mode == "cached"
                ? "The Tessl CLI is unavailable; showing the last known registry snapshot."
                : (score.map { "Fixture registry score \($0); local evidence remains separate." } ?? "Fixture registry metadata connected; local evidence remains separate."),
            cliVersion: mode == "cached" ? nil : (environment["TESSL_REGISTRY_FIXTURE_CLI_VERSION"] ?? "fixture"),
            registryScore: score,
            registryVersion: environment["TESSL_REGISTRY_FIXTURE_VERSION"],
            registryQualityScore: environment["TESSL_REGISTRY_FIXTURE_QUALITY"].flatMap(Int.init),
            registryImpactScore: environment["TESSL_REGISTRY_FIXTURE_IMPACT"].flatMap(Int.init),
            registrySecurityLabel: environment["TESSL_REGISTRY_FIXTURE_SECURITY"],
            registryEvalCount: environment["TESSL_REGISTRY_FIXTURE_EVALS"].flatMap(Int.init),
            registryImprovementMultiplier: environment["TESSL_REGISTRY_FIXTURE_MULTIPLIER"].flatMap(Double.init),
            registryVisibility: environment["TESSL_REGISTRY_FIXTURE_VISIBILITY"] ?? "Private",
            dataOrigin: .fixture,
            recoveryCommand: "tessl install \(registryPath)"
        )
        #else
        return nil
        #endif
    }
}
