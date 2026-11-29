public import Foundation
public import OpenAPIRuntime

/// Origin's JSON is protobuf JSON: `google.protobuf.Timestamp` is RFC 3339
/// with zero, 3, 6, or 9 fractional digits, omitted when zero. OpenAPIRuntime's
/// default transcoder rejects fractional seconds.
public struct ProtobufTimestampTranscoder: DateTranscoder {
    private static let whole = Date.ISO8601FormatStyle()
    private static let fractional = Date.ISO8601FormatStyle(includingFractionalSeconds: true)

    public init() {}

    public func encode(_ date: Date) throws -> String {
        Self.fractional.format(date)
    }

    public func decode(_ string: String) throws -> Date {
        if let date = try? Self.whole.parse(string) { return date }
        return try Self.fractional.parse(Self.truncatingToMilliseconds(string))
    }

    /// `ISO8601FormatStyle` parses at most millisecond precision; protobuf
    /// emits up to nanoseconds.
    static func truncatingToMilliseconds(_ string: String) -> String {
        guard let dot = string.firstIndex(of: ".") else { return string }
        let digitsStart = string.index(after: dot)
        let digitsEnd = string[digitsStart...].firstIndex { !$0.isNumber } ?? string.endIndex
        let digits = string[digitsStart..<digitsEnd]
        guard digits.count > 3 else { return string }
        return String(string[..<digitsStart]) + digits.prefix(3) + string[digitsEnd...]
    }
}
