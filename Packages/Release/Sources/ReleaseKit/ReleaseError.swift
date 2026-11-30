public enum ReleaseError: Error, Equatable, CustomStringConvertible {
    case appStoreConnect(operation: String, status: Int, details: [String])
    case bundleIDNotRegistered(String)
    case appRecordMissing(bundleID: String)
    /// App Store Connect disagrees with an identifier pinned in `release.json`.
    case targetMismatch(field: String, configured: String, actual: String)
    case noMatchingDistributionCertificate
    case profileHasNoContent(name: String)
    case appBundle(String)
    case toolchain(String)
    case signing(String)
    case upload(String)
    case processingFailed([String])
    case processingTimedOut(lastState: String)

    public var description: String {
        switch self {
        case .appStoreConnect(let operation, let status, let details):
            "App Store Connect \(operation) failed (HTTP \(status))"
                + (details.isEmpty ? "." : ":\n  " + details.joined(separator: "\n  "))
        case .bundleIDNotRegistered(let bundleID):
            "Bundle ID \(bundleID) is not registered. "
                + "Register it under Certificates, Identifiers & Profiles › Identifiers."
        case .appRecordMissing(let bundleID):
            "No App Store Connect app uses \(bundleID). Create it in App Store Connect › Apps › New App first."
        case .targetMismatch(let field, let configured, let actual):
            "release.json pins \(field) \(configured), but App Store Connect reports \(actual) for this bundle ID."
        case .noMatchingDistributionCertificate:
            "No active Apple Distribution certificate matches ORIGIN_DISTRIBUTION_KEY. "
                + "Run `origin-release create-certificate`."
        case .profileHasNoContent(let name):
            "Provisioning profile '\(name)' came back without content."
        case .appBundle(let detail):
            "App bundle: \(detail)"
        case .toolchain(let detail):
            "Toolchain metadata: \(detail)"
        case .signing(let detail):
            "Signing failed: \(detail)"
        case .upload(let detail):
            "Upload failed: \(detail)"
        case .processingFailed(let errors):
            "App Store Connect rejected the build:\n  " + errors.joined(separator: "\n  ")
        case .processingTimedOut(let lastState):
            "App Store Connect is still processing the upload (last state: \(lastState)). Check TestFlight later."
        }
    }
}
