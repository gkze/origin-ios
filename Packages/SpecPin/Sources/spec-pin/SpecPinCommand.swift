import ArgumentParser
import Foundation
import SpecPinCore
import ZIPFoundation

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

@main
struct SpecPinTool: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "spec-pin",
        abstract: "Verify and update hash-pinned API specifications.",
        subcommands: [Verify.self, Update.self]
    )
}

struct Verify: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Fail unless the specification matches its lock; optionally emit the pin as Swift."
    )

    @Option(help: "Path to openapi.lock.json.")
    var lock: String

    @Option(help: "Path to the vendored specification.")
    var spec: String

    @Option(help: "Write a Swift file describing the pin to this path.")
    var output: String?

    @Option(help: "Type name for the emitted Swift enum.")
    var typeName = "APISpecPin"

    func run() throws {
        let lockValue = try SpecLock.decode(from: Data(contentsOf: URL(fileURLWithPath: lock)))
        let specURL = URL(fileURLWithPath: spec)
        try SpecPin.verify(
            lock: lockValue,
            specFileName: specURL.lastPathComponent,
            specData: Data(contentsOf: specURL)
        )
        if let output {
            let source = SpecPin.renderSwift(lock: lockValue, typeName: typeName)
            try Data(source.utf8).write(to: URL(fileURLWithPath: output), options: .atomic)
        }
    }
}

struct Update: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Download the lock's source, replace the vendored specification, and re-pin it."
    )

    @Option(help: "Path to openapi.lock.json.")
    var lock: String

    func run() async throws {
        let lockURL = URL(fileURLWithPath: lock)
        var lockValue = try SpecLock.decode(from: Data(contentsOf: lockURL))
        let downloaded = try await download(lockValue.source)
        let document = try lockValue.archiveMember.map { try extract(member: $0, fromZip: downloaded) } ?? downloaded
        let digest = SpecPin.sha256Hex(of: document)

        guard digest != lockValue.sha256 else {
            print("\(lockValue.file): upstream is unchanged (sha256 \(digest)).")
            return
        }

        let specURL = lockURL.deletingLastPathComponent().appendingPathComponent(lockValue.file)
        try document.write(to: specURL, options: .atomic)
        let previous = lockValue.sha256
        lockValue.sha256 = digest
        lockValue.retrieved = ISO8601DateFormatter().string(from: Date())
        try lockValue.encoded().write(to: lockURL, options: .atomic)
        print("\(lockValue.file): re-pinned \(previous) -> \(digest). Review the spec diff before committing.")
    }

    private func download(_ url: URL) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(from: url)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw ValidationError("GET \(url.absoluteString) did not return 200.")
        }
        return data
    }

    private func extract(member: String, fromZip zip: Data) throws -> Data {
        let archive = try Archive(data: zip, accessMode: .read)
        guard let entry = archive[member] else {
            throw ValidationError("Archive does not contain '\(member)'.")
        }
        var data = Data()
        _ = try archive.extract(entry) { data.append($0) }
        return data
    }
}
