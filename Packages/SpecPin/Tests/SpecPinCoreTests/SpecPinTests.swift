import Foundation
import SpecPinCore
import Testing

struct SpecPinTests {
    let document = Data("openapi: 3.1.0\n".utf8)

    func lock(sha256: String, file: String = "openapi.yaml") throws -> SpecLock {
        SpecLock(
            source: try #require(URL(string: "https://example.com/openapi.yaml")),
            archiveMember: nil,
            file: file,
            sha256: sha256,
            retrieved: "2026-11-29T00:00:00Z"
        )
    }

    @Test func sha256MatchesKnownVector() {
        #expect(
            SpecPin.sha256Hex(of: Data("abc".utf8))
                == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        )
    }

    @Test func verifyAcceptsPinnedBytes() throws {
        let pinned = try lock(sha256: SpecPin.sha256Hex(of: document))
        try SpecPin.verify(lock: pinned, specFileName: "openapi.yaml", specData: document)
    }

    @Test func verifyRejectsDriftedBytes() throws {
        let pinned = try lock(sha256: SpecPin.sha256Hex(of: document))
        let drifted = Data("openapi: 3.1.1\n".utf8)
        #expect(
            throws: SpecPinError.digestMismatch(
                file: "openapi.yaml",
                pinned: pinned.sha256,
                actual: SpecPin.sha256Hex(of: drifted)
            )
        ) {
            try SpecPin.verify(lock: pinned, specFileName: "openapi.yaml", specData: drifted)
        }
    }

    @Test func verifyRejectsAnotherFile() throws {
        let pinned = try lock(sha256: SpecPin.sha256Hex(of: document), file: "openapi.json")
        #expect(throws: SpecPinError.fileNameMismatch(lockFile: "openapi.json", specFile: "openapi.yaml")) {
            try SpecPin.verify(lock: pinned, specFileName: "openapi.yaml", specData: document)
        }
    }

    @Test func lockRoundTripsThroughStableEncoding() throws {
        let pinned = try lock(sha256: SpecPin.sha256Hex(of: document))
        let encoded = try pinned.encoded()
        #expect(try SpecLock.decode(from: encoded) == pinned)
        #expect(try pinned.encoded() == encoded)
    }

    @Test func renderedSwiftCarriesThePin() throws {
        let pinned = try lock(sha256: "deadbeef")
        let source = SpecPin.renderSwift(lock: pinned, typeName: "OriginAPISpecPin")
        #expect(source.contains("public enum OriginAPISpecPin"))
        #expect(source.contains("public static let sha256 = \"deadbeef\""))
    }
}
