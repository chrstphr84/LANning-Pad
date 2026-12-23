import Foundation
import Security

/// Checks that a downloaded app was signed by the same certificate as the running one.
/// The running app's designated requirement (its bundle ID plus its signing certificate)
/// is what the download must meet, so nothing about the expected signer comes from the download.
enum SignatureCheck {
    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ s: String) { errorDescription = s }
    }

    static func requireSameSigner(_ app: URL) throws {
        var me: SecCode?
        var mine: SecStaticCode?
        guard SecCodeCopySelf([], &me) == errSecSuccess, let me,
              SecCodeCopyStaticCode(me, [], &mine) == errSecSuccess, let mine else {
            throw Failure("Couldn't read this copy's own signature.")
        }
        // An ad-hoc copy's requirement is its own exact hash, which no new version can meet.
        var info: CFDictionary?
        SecCodeCopySigningInformation(mine, SecCSFlags(rawValue: kSecCSSigningInformation), &info)
        let certs = (info as? [String: Any])?[kSecCodeInfoCertificates as String] as? [Any]
        guard let certs, !certs.isEmpty else {
            throw Failure("This copy of LANning Pad isn't signed, so it can't check an update. Download the new version from the release page instead.")
        }

        var requirement: SecRequirement?
        guard SecCodeCopyDesignatedRequirement(mine, [], &requirement) == errSecSuccess, let requirement else {
            throw Failure("Couldn't read this copy's signing requirement.")
        }
        var downloaded: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &downloaded) == errSecSuccess, let downloaded else {
            throw Failure("The download isn't a signed app.")
        }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        let status = SecStaticCodeCheckValidity(downloaded, flags, requirement)
        guard status == errSecSuccess else {
            let why = SecCopyErrorMessageString(status, nil) as String? ?? "error \(status)"
            throw Failure("The download isn't signed by LANning Pad's publisher (\(why)). Nothing was installed.")
        }
    }
}
