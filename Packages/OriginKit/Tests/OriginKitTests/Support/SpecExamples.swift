import Foundation
import Testing
import Yams

/// Response bodies taken from the `examples` of the vendored, hash-pinned
/// `openapi.yaml`, so fixtures can't drift from the spec the client is
/// generated from.
enum SpecExamples {
    private static let specURL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .appending(path: "../../../Sources/OriginAPI/openapi.yaml")
        .standardizedFileURL

    /// The spec's `paths` as JSON, parsed from YAML once per test process.
    private static let pathsJSON: Data = {
        do {
            let yaml = try String(contentsOf: specURL, encoding: .utf8)
            let document = try Yams.load(yaml: yaml, Resolver.default.removing(.timestamp)) as? [String: Any]
            return try JSONSerialization.data(withJSONObject: document?["paths"] ?? [:])
        } catch {
            Issue.record("Could not load \(specURL.path): \(error)")
            return Data("{}".utf8)
        }
    }()

    /// The first JSON example of `operationID`'s 200 response.
    static func response(_ operationID: String) throws -> Data {
        let paths = try #require(try JSONSerialization.jsonObject(with: pathsJSON) as? [String: Any])
        for case let operations as [String: Any] in paths.values {
            for case let operation as [String: Any] in operations.values
            where operation["operationId"] as? String == operationID {
                let examples = try #require(
                    ((((operation["responses"] as? [String: Any])?["200"] as? [String: Any])?["content"]
                        as? [String: Any])?["application/json"] as? [String: Any])?["examples"] as? [String: Any]
                )
                let example = try #require(examples.values.first as? [String: Any])
                let value = try #require(example["value"])
                return try JSONSerialization.data(withJSONObject: value)
            }
        }
        throw ExampleMissing(operationID: operationID)
    }

    struct ExampleMissing: Error {
        let operationID: String
    }

    /// The example decoded as a JSON object, for comparing mapped values.
    static func object(_ operationID: String) throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: response(operationID)) as? [String: Any])
    }
}
