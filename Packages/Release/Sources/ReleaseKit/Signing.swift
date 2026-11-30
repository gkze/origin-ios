public import Foundation
import ZIPFoundation

public protocol AppSigner: Sendable {
    func sign(app: URL, certificate: DistributionCertificate, key: DistributionKey, entitlements: Data) async throws
}

/// Signs with `rcodesign` (apple-codesign), which runs on Linux.
///
/// The key and certificate are written to a private temporary directory for
/// the duration of the call and removed afterwards, whether or not signing
/// succeeds.
public struct RcodesignSigner: AppSigner {
    private let executable: URL

    public init(executable: URL) {
        self.executable = executable
    }

    /// Finds `rcodesign` on `PATH`.
    public static func locate(environment: [String: String]) throws -> Self {
        for directory in (environment["PATH"] ?? "").split(separator: ":") {
            let candidate = URL(fileURLWithPath: String(directory)).appending(path: "rcodesign")
            if FileManager.default.isExecutableFile(atPath: candidate.path) { return Self(executable: candidate) }
        }
        throw ReleaseError.signing("rcodesign is not on PATH; install apple-codesign 0.29 or later")
    }

    public func sign(app: URL, certificate: DistributionCertificate, key: DistributionKey, entitlements: Data)
        async throws
    {
        let workspace = FileManager.default.temporaryDirectory.appending(path: "origin-release-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: workspace, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: workspace) }

        let keyFile = workspace.appending(path: "key.pem")
        let certificateFile = workspace.appending(path: "certificate.pem")
        let entitlementsFile = workspace.appending(path: "entitlements.plist")
        for (file, contents) in [
            (keyFile, Data(key.pemRepresentation.utf8)),
            (certificateFile, Data(certificate.pem.utf8)),
            (entitlementsFile, entitlements),
        ] {
            guard
                FileManager.default.createFile(
                    atPath: file.path, contents: contents, attributes: [.posixPermissions: 0o600])
            else {
                throw ReleaseError.signing("could not write \(file.lastPathComponent)")
            }
        }

        let process = Process()
        process.executableURL = executable
        process.arguments = [
            "sign",
            "--pem-file", keyFile.path,
            "--pem-file", certificateFile.path,
            "--entitlements-xml-file", entitlementsFile.path,
            // iOS App Store signatures don't need a secure timestamp (Xcode omits it too),
            // and the TSA server isn't reachable from every build host.
            "--timestamp-url", "none",
            app.path,
        ]
        try await process.runToCompletion()
        guard process.terminationStatus == 0 else {
            throw ReleaseError.signing("rcodesign exited with status \(process.terminationStatus)")
        }
    }
}

extension Process {
    /// Runs the process and suspends until it exits.
    func runToCompletion() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            terminationHandler = { _ in continuation.resume() }
            do {
                try run()
            } catch {
                terminationHandler = nil
                continuation.resume(throwing: error)
            }
        }
    }
}

public enum IPAPackager {
    /// Zips `app` as `Payload/<name>.app` into `output`, replacing it.
    public static func package(app: URL, into output: URL) throws {
        let staging = FileManager.default.temporaryDirectory.appending(path: "origin-ipa-\(UUID().uuidString)")
        let payload = staging.appending(path: "Payload")
        try FileManager.default.createDirectory(at: payload, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: staging) }
        try FileManager.default.copyItem(at: app, to: payload.appending(path: app.lastPathComponent))
        if FileManager.default.fileExists(atPath: output.path) { try FileManager.default.removeItem(at: output) }
        try FileManager.default.createDirectory(
            at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.zipItem(at: payload, to: output, shouldKeepParent: true, compressionMethod: .deflate)
    }
}
