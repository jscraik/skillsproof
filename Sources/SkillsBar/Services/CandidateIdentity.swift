import Foundation
import SkillsBarCore

/// Only a successful, read-only SDK build for the selected source can issue this identity.
/// The source fingerprint used to detect edits during collection remains independent.
struct CandidateIdentity: Sendable {
    let digest: String
    let version: String?

    enum Decision {
        case eligible(CandidateIdentity)
        case blocked(String)

        var candidate: CandidateIdentity? {
            guard case .eligible(let identity) = self else { return nil }
            return identity
        }

        var action: String {
            switch self {
            case .eligible: return "Canonical package digest established"
            case .blocked(let reason): return reason
            }
        }
    }

    private init(digest: String, version: String?) {
        self.digest = digest
        self.version = version
    }

    static func evaluate(_ result: CommandResult, selectedSkillPath: String) -> Decision {
        guard result.exitCode == 0 else {
            let detail = result.shortFailure.trimmingCharacters(in: .whitespacesAndNewlines)
            return .blocked(detail.isEmpty
                ? "Automatic identity command exited with status \(result.exitCode)"
                : "Automatic identity command failed: \(detail)")
        }
        guard let payload = ReceiptDecoder.decode(stdout: result.stdout).node else {
            return .blocked("Automatic identity command returned unreadable JSON")
        }
        guard payload.string(at: ["status"]) == "success" else {
            return .blocked("Automatic identity command did not report success")
        }
        return validateBuild(payload, selectedSkillPath: selectedSkillPath)
    }

    private static func validateBuild(_ payload: JSONNode, selectedSkillPath: String) -> Decision {
        let path = ["data", "skills_sdk_package_build"]
        guard payload.string(at: path + ["status"]) == "built" else {
            return .blocked("Automatic identity command did not build a package digest")
        }
        guard payload.string(at: path + ["canonical_source_path"]) == selectedSkillPath else {
            return .blocked("Automatic identity result referred to a different skill source")
        }
        guard payload.bool(at: path + ["mutation_performed"]) == false else {
            return .blocked("Automatic identity result did not confirm a read-only check")
        }
        return validateDigest(payload, at: path)
    }

    private static func validateDigest(_ payload: JSONNode, at path: [String]) -> Decision {
        guard let digest = payload.string(at: path + ["package_digest"]), isPackageDigest(digest) else {
            return .blocked("Automatic identity command returned an invalid package digest")
        }
        return .eligible(CandidateIdentity(digest: digest, version: payload.string(at: path + ["version"])))
    }

    static func isPackageDigest(_ value: String) -> Bool {
        value.utf8.count == 71 && value.range(of: #"^sha256:[0-9a-f]{64}$"#, options: .regularExpression) != nil
    }

    func binds(_ digests: [String]) -> Bool {
        !digests.isEmpty && digests.allSatisfy { $0 == digest }
    }
}
