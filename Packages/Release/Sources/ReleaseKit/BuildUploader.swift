public import AppStoreConnectAPI
import Crypto
public import Foundation

#if canImport(FoundationNetworking)
    public import FoundationNetworking
#endif

/// One presigned PUT of a byte range of the IPA, as App Store Connect assigns.
public struct UploadPart: Sendable, Equatable {
    public let url: URL
    public let method: String
    public let offset: Int64
    public let length: Int64
    public let headers: [Header]

    public struct Header: Sendable, Equatable {
        public let name: String
        public let value: String
    }

    /// Validates Apple's upload operations: every part has a URL and method,
    /// and together they cover the file exactly once.
    public static func plan(
        _ operations: [Components.Schemas.DeliveryFileUploadOperation],
        fileSize: Int64
    ) throws -> [Self] {
        var parts: [Self] = []
        for operation in operations {
            guard let rawURL = operation.url, let url = URL(string: rawURL),
                let method = operation.method, let offset = operation.offset,
                let length = operation.length, length > 0
            else { throw ReleaseError.upload("App Store Connect returned an incomplete upload operation") }
            let headers = (operation.requestHeaders ?? []).compactMap { header in
                header.name.map { Header(name: $0, value: header.value ?? "") }
            }
            parts.append(Self(url: url, method: method, offset: offset, length: length, headers: headers))
        }
        parts.sort { $0.offset < $1.offset }
        var expected: Int64 = 0
        for part in parts {
            guard part.offset == expected else {
                throw ReleaseError.upload("upload operations leave a gap or overlap at byte \(expected)")
            }
            expected += part.length
        }
        guard expected == fileSize else {
            throw ReleaseError.upload("upload operations cover \(expected) of \(fileSize) bytes")
        }
        return parts
    }
}

public protocol PartSender: Sendable {
    func send(_ part: UploadPart, body: Data) async throws
}

public struct URLSessionPartSender: PartSender {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func send(_ part: UploadPart, body: Data) async throws {
        var request = URLRequest(url: part.url)
        request.httpMethod = part.method
        for header in part.headers { request.setValue(header.value, forHTTPHeaderField: header.name) }
        let (_, response) = try await session.upload(for: request, from: body)
        guard let status = (response as? HTTPURLResponse)?.statusCode, (200..<300).contains(status) else {
            throw ReleaseError.upload("part at offset \(part.offset) was rejected")
        }
    }
}

/// Uploads an IPA through App Store Connect's build upload API: create the
/// upload, PUT each assigned byte range, mark it uploaded with its MD5, and
/// wait for processing to finish.
public struct BuildUploader: Sendable {
    public struct Polling: Sendable {
        public var interval = Duration.seconds(15)
        public var timeout = Duration.seconds(30 * 60)

        public init() {}
    }

    private let api: any APIProtocol
    private let sender: any PartSender
    private let polling: Polling
    private let sleep: @Sendable (Duration) async throws -> Void
    private let log: @Sendable (String) -> Void

    public init(
        api: any APIProtocol,
        sender: any PartSender,
        polling: Polling = Polling(),
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        log: @escaping @Sendable (String) -> Void
    ) {
        self.api = api
        self.sender = sender
        self.polling = polling
        self.sleep = sleep
        self.log = log
    }

    /// Returns the build upload's ID once App Store Connect accepts the file.
    public func upload(ipa: URL, appID: String, shortVersion: String, version: String) async throws -> String {
        let fileSize = try Int64(FileManager.default.attributesOfItem(atPath: ipa.path)[.size] as? Int ?? 0)
        let upload = try await api.buildUploadsCreateInstance(
            body: .json(
                .init(
                    data: .init(
                        _type: .buildUploads,
                        attributes: .init(cfBundleShortVersionString: shortVersion, cfBundleVersion: version, platform: .ios),
                        relationships: .init(app: .init(data: .init(_type: .apps, id: appID)))
                    )
                )
            )
        ).created.body.json.data
        log("Created build upload \(upload.id) for \(shortVersion) (\(version)).")

        let file = try await api.buildUploadFilesCreateInstance(
            body: .json(
                .init(
                    data: .init(
                        _type: .buildUploadFiles,
                        attributes: .init(assetType: .asset, fileName: ipa.lastPathComponent, fileSize: fileSize, uti: .com_apple_ipa),
                        relationships: .init(buildUpload: .init(data: .init(_type: .buildUploads, id: upload.id)))
                    )
                )
            )
        ).created.body.json.data
        let parts = try UploadPart.plan(file.attributes?.uploadOperations ?? [], fileSize: fileSize)

        let handle = try FileHandle(forReadingFrom: ipa)
        defer { try? handle.close() }
        var md5 = Insecure.MD5()
        for (index, part) in parts.enumerated() {
            try handle.seek(toOffset: UInt64(part.offset))
            let body = try handle.read(upToCount: Int(part.length)) ?? Data()
            guard body.count == part.length else { throw ReleaseError.upload("IPA changed while uploading") }
            md5.update(data: body)
            try await sender.send(part, body: body)
            log("Uploaded part \(index + 1)/\(parts.count).")
        }
        let checksum = md5.finalize().map { String(format: "%02x", $0) }.joined()

        _ = try await api.buildUploadFilesUpdateInstance(
            path: .init(id: file.id),
            body: .json(
                .init(
                    data: .init(
                        _type: .buildUploadFiles,
                        id: file.id,
                        attributes: .init(
                            sourceFileChecksums: .init(file: .init(hash: checksum, algorithm: .md5)),
                            uploaded: true
                        )
                    )
                )
            )
        ).ok.body.json
        return upload.id
    }

    /// Polls until the upload is `COMPLETE`; throws with Apple's errors on
    /// `FAILED`, or after `polling.timeout`.
    public func waitForProcessing(buildUploadID: String) async throws {
        var waited = Duration.zero
        var lastState = "unknown"
        while waited <= polling.timeout {
            let upload = try await api.buildUploadsGetInstance(path: .init(id: buildUploadID)).ok.body.json.data
            let state = upload.attributes?.state
            for warning in state?.warnings ?? [] { log("warning: \(warning.code ?? "") \(warning.description ?? "")") }
            switch state?.state {
            case .complete:
                log("App Store Connect finished processing the upload.")
                return
            case .failed:
                throw ReleaseError.processingFailed(
                    (state?.errors ?? []).map { "\($0.code ?? "error"): \($0.description ?? "")" }
                )
            case .awaitingUpload, .processing, nil:
                lastState = state?.state?.rawValue ?? "unknown"
                log("Processing: \(lastState)…")
            }
            try await sleep(polling.interval)
            waited += polling.interval
        }
        throw ReleaseError.processingTimedOut(lastState: lastState)
    }
}
