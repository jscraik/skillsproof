import Foundation
import SkillsBarCore

struct DashboardLoader {
    var environment: [String: String] = ProcessInfo.processInfo.environment
    var homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    var storedSkillPath: String? = UserDefaults.standard.string(forKey: selectedSkillDefaultsKey)
    var installedRegistryLookup: (@Sendable (URL, String) -> TesslSignal)? = nil
    struct CandidateEvidenceBinding<Value> {
        let candidateFingerprint: String
        let evidence: Value
    }

    static var defaultRepoRoot: URL { resolvedDefaultRepoRoot() }

    static func resolvedDefaultRepoRoot(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL {
        let loader = DashboardLoader(environment: environment, homeDirectory: homeDirectory, storedSkillPath: nil)
        return (try? loader.findRepoRoot()) ?? homeDirectory
    }
    static let defaultSkillPath = "Skills/agent-ops/improve-agent-native/SKILL.md"
    static let selectedSkillDefaultsKey = "selectedSkillPath"
    static let packageCommand = "./bin/ask skills package verify Skills/agent-ops/improve-agent-native --json --robot"
    static let packageBuildCommand = "./bin/ask sdk package build Skills/agent-ops/improve-agent-native --json --robot"
    static let strictAuditCommand = "./bin/ask skills audit Skills/agent-ops/improve-agent-native --level strict --json --robot"
    static let impactCommand = "./bin/ask sdk eval scenario-quality Skills/agent-ops/improve-agent-native --preview --json --robot"
    static let scorerQualityCommand = "./bin/ask sdk eval scorer-quality Skills/agent-ops/improve-agent-native --preview --json --robot"
    static let scorerCalibrationCommand = "./bin/ask sdk eval scorer-calibration Skills/agent-ops/improve-agent-native --preview --json --robot"
    static let securityCommand = "./bin/ask sdk security risk-modes Skills/agent-ops/improve-agent-native --preview --json --robot"
    static let allSkillsInventoryCommand = "find Skills -name SKILL.md -print | sort"
    private static let localEvidenceCache = LocalEvidenceCache()
    static func packageCommand(for skillPath: String) -> String {
        "./bin/ask skills package verify \(shellQuoted(skillPath)) --json --robot"
    }

    static func packageBuildCommand(for skillPath: String) -> String {
        "./bin/ask sdk package build \(shellQuoted(skillPackagePath(for: skillPath))) --json --robot"
    }

    static func strictAuditCommand(for skillPath: String) -> String {
        "./bin/ask skills audit \(shellQuoted(skillPackagePath(for: skillPath))) --level strict --json --robot"
    }

    static func impactCommand(for skillPath: String) -> String {
        "./bin/ask sdk eval scenario-quality \(shellQuoted(skillPackagePath(for: skillPath))) --preview --json --robot"
    }

    static func scorerQualityCommand(for skillPath: String) -> String {
        "./bin/ask sdk eval scorer-quality \(shellQuoted(skillPath)) --preview --json --robot"
    }

    static func scorerCalibrationCommand(for skillPath: String) -> String {
        "./bin/ask sdk eval scorer-calibration \(shellQuoted(skillPath)) --preview --json --robot"
    }

    static func securityCommand(for skillPath: String) -> String {
        "./bin/ask sdk security risk-modes \(shellQuoted(skillPath)) --preview --json --robot"
    }

    static func sdkStartCommand(for skillPath: String) -> String {
        "./bin/ask sdk start \(shellQuoted(skillPackagePath(for: skillPath))) --json --robot"
    }

    static func mechanicalEvidenceCommand(for skillPath: String) -> String {
        labelledCommand([
            ("package verify", packageCommand(for: skillPath)),
            ("strict audit", strictAuditCommand(for: skillPath))
        ])
    }

    static func evalPreparationCommand(for skillPath: String) -> String {
        labelledCommand([
            ("scenario quality", impactCommand(for: skillPath)),
            ("scorer quality", scorerQualityCommand(for: skillPath)),
            ("scorer calibration", scorerCalibrationCommand(for: skillPath))
        ])
    }

    static func localEvidenceCommand(root: URL, skillPath: String = defaultSkillPath) -> String {
        copyCommand(root: root, command: labelledCommand([
            ("candidate package digest", packageBuildCommand(for: skillPath)),
            ("quality package verify", packageCommand(for: skillPath)),
            ("quality strict audit", strictAuditCommand(for: skillPath)),
            ("impact scenario-quality", impactCommand(for: skillPath)),
            ("impact scorer-quality", scorerQualityCommand(for: skillPath)),
            ("impact scorer-calibration", scorerCalibrationCommand(for: skillPath)),
            ("security risk-modes", securityCommand(for: skillPath))
        ]))
    }

    static func copyCommand(root: URL, command: String) -> String {
        "cd \(shellQuoted(root.path)) && \(command)"
    }

    static func tesslCommand(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        fileManager: FileManager = .default
    ) -> String {
        if let configured = environment["TESSL_BIN"], !configured.isEmpty {
            return shellQuoted(configured)
        }
        let localBinary = fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent(".local/bin/tessl")
        if fileManager.isExecutableFile(atPath: localBinary.path) {
            return shellQuoted(localBinary.path)
        }
        return "tessl"
    }

    static func tesslVisibility(fromPluginInfo output: String) -> String? {
        guard let line = output.split(separator: "\n").first(where: {
            $0.trimmingCharacters(in: .whitespaces).lowercased().hasPrefix("visibility")
        }) else { return nil }
        let value = line.dropFirst("Visibility".count).trimmingCharacters(in: .whitespaces).lowercased()
        return value == "private" || value == "public" ? value : nil
    }

    static var selectionIsPinnedByEnvironment: Bool {
        let environment = ProcessInfo.processInfo.environment
        return !(environment["AGENT_SKILL_PATH"] ?? environment["SELECTED_SKILL_PATH"] ?? "").isEmpty
    }

    static func discoverSkillPaths(root: URL) -> [String] {
        guard let enumerator = FileManager.default.enumerator(
            at: root.appendingPathComponent("Skills"),
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }
        return enumerator.compactMap { $0 as? URL }
            .filter { $0.lastPathComponent == "SKILL.md" }
            .compactMap { url in
                let components = url.pathComponents
                guard let skillsIndex = components.lastIndex(of: "Skills") else { return nil }
                return components[skillsIndex...].joined(separator: "/")
            }
            .sorted()
    }

    static func shellQuoted(_ value: String) -> String {
        "'\(value.replacingOccurrences(of: "'", with: "'\\''"))'"
    }

    private static func skillPackagePath(for skillPath: String) -> String {
        skillPath.hasSuffix("/SKILL.md")
            ? String(skillPath.dropLast("/SKILL.md".count))
            : skillPath
    }

    private static func labelledCommand(_ steps: [(String, String)]) -> String {
        steps.map { label, command in
            "printf '\\n== \(label) ==\\n'; \(command)"
        }.joined(separator: "; ")
    }

    func load(
        onLocalEvidence: (@MainActor (SkillDashboard) -> Void)? = nil
    ) async throws -> SkillDashboard {
        let root = try findRepoRoot()
        let selectedSkillPath = try findSelectedSkillPath(root: root)
        if selectedSkillPath.hasPrefix("/") {
            return try await Task.detached(priority: .utility) {
                try installedDashboard(root: root, skillPath: selectedSkillPath)
            }.value
        }
        let metadata = try SkillMetadata.load(from: root.appendingPathComponent(selectedSkillPath))
        let registryPath = "jscraik/\(metadata.name)"
        let packageBuildCommand = Self.packageBuildCommand(for: selectedSkillPath)
        let strictAuditCommand = Self.strictAuditCommand(for: selectedSkillPath)
        let packageCommand = Self.packageCommand(for: selectedSkillPath)
        let impactCommand = Self.impactCommand(for: selectedSkillPath)
        let scorerQualityCommand = Self.scorerQualityCommand(for: selectedSkillPath)
        let scorerCalibrationCommand = Self.scorerCalibrationCommand(for: selectedSkillPath)
        let securityCommand = Self.securityCommand(for: selectedSkillPath)

        async let tesslResult = tesslSignal(root: root, registryPath: registryPath)

        let fingerprint = Self.candidateFingerprint(root: root, selectedSkillPath: selectedSkillPath)
        let packageBuildResult = await run(root: root, command: packageBuildCommand)
        let cacheKey = "\(root.standardizedFileURL.path)::\(selectedSkillPath)"
        let identity = CandidateIdentity.evaluate(packageBuildResult, selectedSkillPath: selectedSkillPath)
        let digest = identity.candidate?.digest
        let cachedChecks = digest.flatMap {
            Self.localEvidenceCache.entry(for: cacheKey, packageDigest: $0)?.checks
        }
        let checks: PipelineEvidenceLoader.LocalChecks
        if let cachedChecks, Self.canReuse(cachedChecks) {
            checks = PipelineEvidenceLoader.LocalChecks(
                packageBuild: packageBuildResult,
                strictAudit: cachedChecks.strictAudit,
                packageVerify: cachedChecks.packageVerify,
                securityRiskModes: cachedChecks.securityRiskModes,
                scenarioQuality: cachedChecks.scenarioQuality,
                scorerQuality: cachedChecks.scorerQuality,
                scorerCalibration: cachedChecks.scorerCalibration
            )
        } else {
            async let strictAuditResult = run(root: root, command: strictAuditCommand)
            async let packageResult = run(root: root, command: packageCommand)
            async let scenarioResult = run(root: root, command: impactCommand)
            async let scorerQualityResult = run(root: root, command: scorerQualityCommand)
            async let scorerCalibrationResult = run(root: root, command: scorerCalibrationCommand)
            async let securityResult = run(root: root, command: securityCommand)
            checks = await PipelineEvidenceLoader.LocalChecks(
                packageBuild: packageBuildResult,
                strictAudit: strictAuditResult,
                packageVerify: packageResult,
                securityRiskModes: securityResult,
                scenarioQuality: scenarioResult,
                scorerQuality: scorerQualityResult,
                scorerCalibration: scorerCalibrationResult
            )
            if let digest {
                Self.localEvidenceCache.store(checks, packageDigest: digest, for: cacheKey)
            }
        }
        let quality = qualitySignal(from: checks.packageVerify, root: root, command: packageCommand)
        let impact = impactSignal(from: checks.scenarioQuality, root: root, command: impactCommand)
        let securitySignal = securitySignal(from: checks.securityRiskModes, root: root, command: securityCommand)
        let fleet = fleetSignal(root: root, selectedSkillPath: selectedSkillPath)
        if let onLocalEvidence {
            let cachedTessl = TesslRegistryCache().load(registryPath: registryPath)?.cachedSignal
                ?? Self.pendingTesslSignal(registryPath: registryPath)
            let localDashboard = makeDashboard(
                metadata: metadata,
                registryPath: registryPath,
                root: root,
                selectedSkillPath: selectedSkillPath,
                fingerprint: fingerprint,
                checks: checks,
                quality: quality,
                impact: impact,
                security: securitySignal,
                tessl: cachedTessl,
                fleet: fleet
            )
            await onLocalEvidence(localDashboard)
        }
        let tessl = await tesslResult
        return makeDashboard(
            metadata: metadata,
            registryPath: registryPath,
            root: root,
            selectedSkillPath: selectedSkillPath,
            fingerprint: fingerprint,
            checks: checks,
            quality: quality,
            impact: impact,
            security: securitySignal,
            tessl: tessl,
            fleet: fleet
        )
    }

    private func makeDashboard(
        metadata: SkillMetadata,
        registryPath: String,
        root: URL,
        selectedSkillPath: String,
        fingerprint: String,
        checks: PipelineEvidenceLoader.LocalChecks,
        quality: MetricSignal,
        impact: MetricSignal,
        security: SecuritySignal,
        tessl: TesslSignal,
        fleet: FleetSignal
    ) -> SkillDashboard {
        let pipeline = Self.productionPipelineCandidate(
            root: root,
            selectedSkillPath: selectedSkillPath,
            evidenceFingerprint: fingerprint,
            checks: checks,
            tessl: tessl
        )
        return SkillDashboard(
            displayName: metadata.name,
            version: metadata.version,
            description: metadata.description,
            registryPath: registryPath,
            repoPath: root.path,
            installCommand: "tessl install \(registryPath)",
            localEvidenceCommand: Self.localEvidenceCommand(root: root, skillPath: selectedSkillPath),
            reviewedText: "Local SDK evidence",
            deltaText: tessl.ok ? "Tessl" : "Local SDK",
            quality: quality,
            impact: impact,
            security: security,
            tessl: tessl,
            fleet: fleet,
            pipeline: pipeline,
            refreshedAt: Date(),
            error: nil
        )
    }

    private static func pendingTesslSignal(registryPath: String) -> TesslSignal {
        TesslSignal(
            ok: false,
            cliAvailable: true,
            authenticated: false,
            displayStatus: "Refreshing",
            detail: "Refreshing the live Tessl registry observation; local evidence is current independently.",
            cliVersion: nil,
            registryScore: nil,
            registryVersion: nil,
            registryQualityScore: nil,
            registryImpactScore: nil,
            registrySecurityLabel: nil,
            registryEvalCount: nil,
            registryImprovementMultiplier: nil,
            registryVisibility: nil,
            recoveryCommand: "tessl search --type skills \(registryPath)"
        )
    }

    private static func canReuse(_ checks: PipelineEvidenceLoader.LocalChecks) -> Bool {
        [
            checks.strictAudit,
            checks.packageVerify,
            checks.securityRiskModes,
            checks.scenarioQuality,
            checks.scorerQuality,
            checks.scorerCalibration
        ].allSatisfy { $0.exitCode == 0 }
    }

    func loadSync() throws -> SkillDashboard {
        let root = try findRepoRoot()
        let selectedSkillPath = try findSelectedSkillPath(root: root)
        if selectedSkillPath.hasPrefix("/") {
            return try installedDashboard(root: root, skillPath: selectedSkillPath)
        }
        let metadata = try SkillMetadata.load(from: root.appendingPathComponent(selectedSkillPath))
        let registryPath = "jscraik/\(metadata.name)"
        let packageBuildCommand = Self.packageBuildCommand(for: selectedSkillPath)
        let strictAuditCommand = Self.strictAuditCommand(for: selectedSkillPath)
        let packageCommand = Self.packageCommand(for: selectedSkillPath)
        let impactCommand = Self.impactCommand(for: selectedSkillPath)
        let scorerQualityCommand = Self.scorerQualityCommand(for: selectedSkillPath)
        let scorerCalibrationCommand = Self.scorerCalibrationCommand(for: selectedSkillPath)
        let securityCommand = Self.securityCommand(for: selectedSkillPath)
        let boundEvidence = Self.collectEvidence(root: root, selectedSkillPath: selectedSkillPath) {
            PipelineEvidenceLoader.LocalChecks(
                packageBuild: Shell.run(packageBuildCommand, cwd: root, timeout: 45),
                strictAudit: Shell.run(strictAuditCommand, cwd: root, timeout: 45),
                packageVerify: Shell.run(packageCommand, cwd: root, timeout: 45),
                securityRiskModes: Shell.run(securityCommand, cwd: root, timeout: 45),
                scenarioQuality: Shell.run(impactCommand, cwd: root, timeout: 45),
                scorerQuality: Shell.run(scorerQualityCommand, cwd: root, timeout: 45),
                scorerCalibration: Shell.run(scorerCalibrationCommand, cwd: root, timeout: 45)
            )
        }
        let checks = boundEvidence.evidence
        let quality = qualitySignal(from: checks.packageVerify, root: root, command: packageCommand)
        let impact = impactSignal(from: checks.scenarioQuality, root: root, command: impactCommand)
        let security = securitySignal(from: checks.securityRiskModes, root: root, command: securityCommand)
        let tessl = tesslSignalSync(root: root, registryPath: registryPath)
        let pipeline = Self.productionPipelineCandidate(
            root: root,
            selectedSkillPath: selectedSkillPath,
            evidenceFingerprint: boundEvidence.candidateFingerprint,
            checks: checks,
            tessl: tessl
        )
        return SkillDashboard(
            displayName: metadata.name,
            version: metadata.version,
            description: metadata.description,
            registryPath: registryPath,
            repoPath: root.path,
            installCommand: "tessl install \(registryPath)",
            localEvidenceCommand: Self.localEvidenceCommand(root: root, skillPath: selectedSkillPath),
            reviewedText: "Local SDK evidence",
            deltaText: "Local SDK",
            quality: quality,
            impact: impact,
            security: security,
            tessl: tessl,
            fleet: fleetSignal(root: root, selectedSkillPath: selectedSkillPath),
            pipeline: pipeline,
            refreshedAt: Date(),
            error: nil
        )
    }

    static func collectEvidence<Value>(
        root: URL,
        selectedSkillPath: String,
        _ collection: () throws -> Value
    ) rethrows -> CandidateEvidenceBinding<Value> {
        CandidateEvidenceBinding(
            candidateFingerprint: candidateFingerprint(root: root, selectedSkillPath: selectedSkillPath),
            evidence: try collection()
        )
    }

    private static func collectEvidenceAsync<Value>(
        root: URL,
        selectedSkillPath: String,
        _ collection: () async -> Value
    ) async -> CandidateEvidenceBinding<Value> {
        let fingerprint = candidateFingerprint(root: root, selectedSkillPath: selectedSkillPath)
        let evidence = await collection()
        return CandidateEvidenceBinding(
            candidateFingerprint: fingerprint,
            evidence: evidence
        )
    }

    private func run(root: URL, command: String) async -> CommandResult {
        await Task.detached(priority: .utility) { Shell.run(command, cwd: root, timeout: 45) }.value
    }
}
