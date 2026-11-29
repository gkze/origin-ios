public enum ReleaseError: Error, Equatable, CustomStringConvertible {
    case appStoreConnect(operation: String, status: Int, details: [String])
    case bundleIDNotRegistered(String)
    case appRecordMissing(bundleID: String)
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
        case let .appStoreConnect(operation, status, details):
            "App Store Connect \(operation) failed (HTTP \(status))"
                + (details.isEmpty ? "." : ":\n  " + details.joined(separator: "\n  "))
        case let .bundleIDNotRegistered(bundleID):
            "Bundle ID \(bundleID) is not registered. Register it under Certificates, Identifiers & Profiles › Identifiers."
        case let .appRecordMissing(bundleID):
            "No App Store Connect app uses \(bundleID). Create it in App Store Connect › Apps › New App first."
        case .noMatchingDistributionCertificate:
            "No active Apple Distribution certificate matches ORIGIN_DISTRIBUTION_KEY. Run `origin-release create-certificate`."
        case let .profileHasNoContent(name):
            "Provisioning profile '\(name)' came back without content."
        case let .appBundle(detail):
            "App bundle: \(detail)"
        case let .toolchain(detail):
            "Toolchain metadata: \(detail)"
        case let .signing(detail):
            "Signing failed: \(detail)"
        case let .upload(detail):
            "Upload failed: \(detail)"
        case let .processingFailed(errors):
            "App Store Connect rejected the build:\n  " + errors.joined(separator: "\n  ")
        case let .processingTimedOut(lastState):
            "App Store Connect is still processing the upload (last state: \(lastState)). Check TestFlight later."
        }
    }
}
