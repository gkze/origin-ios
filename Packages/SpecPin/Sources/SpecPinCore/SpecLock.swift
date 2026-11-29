public import Foundation

/// The pin for one vendored API specification.
///
/// The lock file is the authority for which upstream document a generated
/// client was built from. `sha256` covers the exact bytes of the vendored
/// file, which are the upstream bytes (or the bytes of `archiveMember` when
/// the upstream source is a zip archive).
public struct SpecLock: Codable, Equatable, Sendable {
    /// Where `spec-pin update` downloads the specification from.
    public var source: URL
    /// Path of the specification inside the downloaded zip archive, when the
    /// source is an archive rather than the document itself.
    public var archiveMember: String?
    /// File name of the vendored specification, relative to the lock file.
    public var file: String
    /// Lowercase hex SHA-256 of the vendored specification's bytes.
    public var sha256: String
    /// When the vendored bytes were downloaded, in ISO 8601.
    public var retrieved: String

    public init(source: URL, archiveMember: String?, file: String, sha256: String, retrieved: String) {
        self.source = source
        self.archiveMember = archiveMember
        self.file = file
        self.sha256 = sha256
        self.retrieved = retrieved
    }

    public static func decode(from data: Data) throws -> Self {
        try JSONDecoder().decode(Self.self, from: data)
    }

    /// Stable encoding so lock updates produce minimal diffs.
    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        var data = try encoder.encode(self)
        data.append(0x0A)
        return data
    }
}
