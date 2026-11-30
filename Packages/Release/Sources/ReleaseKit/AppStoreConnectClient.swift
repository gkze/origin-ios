public import AppStoreConnectAPI
public import Foundation
public import OpenAPIRuntime

/// The one way to build an App Store Connect client, used by the CLI and by tests, so tests
/// exercise the production decoding configuration.
public enum AppStoreConnectClient {
    public static func make(
        key: AppStoreConnectKey,
        transport: any ClientTransport,
        serverURL: URL? = nil
    ) throws -> any APIProtocol {
        Client(
            serverURL: try serverURL ?? Servers.Server1.url(),
            configuration: Configuration(dateTranscoder: AppStoreConnectDateTranscoder()),
            transport: transport,
            middlewares: [AppStoreConnectErrorMiddleware(), AppStoreConnectAuthMiddleware(key: key)]
        )
    }
}

/// Decodes App Store Connect timestamps.
///
/// App Store Connect sends milliseconds and a numeric offset, such as
/// `2027-11-30T01:13:10.000+00:00`, which OpenAPIRuntime's default transcoder rejects. Whole-second
/// timestamps are accepted too, so a field that omits the fraction doesn't fail a whole response.
public struct AppStoreConnectDateTranscoder: DateTranscoder {
    private static let fractional = ISO8601DateTranscoder.iso8601WithFractionalSeconds
    private static let whole = ISO8601DateTranscoder.iso8601

    public init() {}

    public func encode(_ date: Date) throws -> String {
        try Self.fractional.encode(date)
    }

    public func decode(_ string: String) throws -> Date {
        if let date = try? Self.fractional.decode(string) { return date }
        return try Self.whole.decode(string)
    }
}
