import AppStoreConnectAPI
import Crypto
import Foundation
import HTTPTypes
import Synchronization
import Testing
import ZIPFoundation

@testable import ReleaseKit

struct ProvisioningTests {
    @Test func picksTheCertificateMatchingTheDistributionKey() async throws {
        let (key, mine) = try Fixtures.distributionIdentity()
        let (_, other) = try Fixtures.distributionIdentity()
        let asc = StubAppStoreConnect([
            route(.get, "/v1/certificates") { _ in
                Fixtures.certificates([
                    ("OTHER", other, "2099-01-01T00:00:00Z"),
                    ("EXPIRED", mine, "2000-01-01T00:00:00Z"),
                    ("MINE", mine, "2099-01-01T00:00:00Z"),
                ])
            }
        ])

        let certificate = try await AppStoreProvisioner(api: asc.client(key: Fixtures.ascKey()))
            .distributionCertificate(for: key, now: Date())

        #expect(certificate.id == "MINE")
        let request = try #require(asc.requests.first)
        #expect(request.headers[.authorization]?.hasPrefix("Bearer ey") == true)
        #expect(request.path.contains("filter%5BcertificateType%5D=DISTRIBUTION,IOS_DISTRIBUTION"))
    }

    /// The shape App Store Connect actually returns: millisecond timestamps with a numeric offset,
    /// a null platform, and paging metadata.
    static func realCertificatesResponse(content: String) -> String {
        #"""
        {"data":[{"type":"certificates","id":"XM66436Y7S","attributes":{
          "name":"Apple Distribution: George Kontridze","certificateType":"DISTRIBUTION",
          "displayName":"George Kontridze","serialNumber":"5B2E1F0A9C8D7E6F","platform":null,
          "expirationDate":"2027-11-30T01:13:10.000+00:00","certificateContent":"\#(content)","activated":true},
          "relationships":{"passTypeId":{"links":{"self":"https://api.appstoreconnect.apple.com/v1/certificates/XM66436Y7S/relationships/passTypeId"}}},
          "links":{"self":"https://api.appstoreconnect.apple.com/v1/certificates/XM66436Y7S"}}],
         "links":{"self":"https://api.appstoreconnect.apple.com/v1/certificates"},
         "meta":{"paging":{"total":1,"limit":200}}}
        """#
    }

    @Test func decodesAppStoreConnectFractionalTimestamps() async throws {
        let (key, mine) = try Fixtures.distributionIdentity()
        let asc = StubAppStoreConnect([
            route(.get, "/v1/certificates") { _ in Self.realCertificatesResponse(content: mine) }
        ])

        let certificate = try await AppStoreProvisioner(api: asc.client(key: Fixtures.ascKey()))
            .distributionCertificate(for: key, now: Date(timeIntervalSince1970: 1_800_000_000))

        #expect(certificate.id == "XM66436Y7S")
    }

    @Test func treatsACertificatePastItsFractionalExpiryAsExpired() async throws {
        let (key, mine) = try Fixtures.distributionIdentity()
        let asc = StubAppStoreConnect([
            route(.get, "/v1/certificates") { _ in Self.realCertificatesResponse(content: mine) }
        ])
        let afterExpiry = Date(timeIntervalSince1970: 1_827_537_191)

        await #expect(throws: ReleaseError.noMatchingDistributionCertificate) {
            _ = try await AppStoreProvisioner(api: asc.client(key: Fixtures.ascKey()))
                .distributionCertificate(for: key, now: afterExpiry)
        }
    }

    @Test func reusesTheMatchingCertificateInsteadOfCreatingAnother() async throws {
        let (key, mine) = try Fixtures.distributionIdentity()
        let asc = StubAppStoreConnect([
            route(.get, "/v1/certificates") { _ in Self.realCertificatesResponse(content: mine) }
        ])

        let resolution = try await AppStoreProvisioner(api: asc.client(key: Fixtures.ascKey()))
            .ensureDistributionCertificate(key: key, now: Date(timeIntervalSince1970: 1_800_000_000), commonName: "x")

        #expect(resolution == .reused(id: "XM66436Y7S"))
        #expect(asc.requests.allSatisfy { $0.method == .get })
    }

    @Test func createsACertificateOnlyWhenNoneMatchesTheKey() async throws {
        let (key, _) = try Fixtures.distributionIdentity()
        let (_, other) = try Fixtures.distributionIdentity()
        let asc = StubAppStoreConnect([
            route(.get, "/v1/certificates") { _ in Self.realCertificatesResponse(content: other) },
            route(.post, "/v1/certificates", status: 201) { _ in
                Fixtures.document(Fixtures.resource("certificates", "NEW1", ["certificateType": "DISTRIBUTION"]))
            },
        ])

        let resolution = try await AppStoreProvisioner(api: asc.client(key: Fixtures.ascKey()))
            .ensureDistributionCertificate(key: key, now: Date(timeIntervalSince1970: 1_800_000_000), commonName: "x")

        #expect(resolution == .created(id: "NEW1"))
        let create = try #require(asc.requests.last)
        let attributes = try #require((try create.json()["data"] as? [String: Any])?["attributes"] as? [String: Any])
        #expect(attributes["certificateType"] as? String == "DISTRIBUTION")
        #expect((attributes["csrContent"] as? String)?.hasPrefix("-----BEGIN CERTIFICATE REQUEST-----") == true)
    }

    @Test func failsWhenNoCertificateMatches() async throws {
        let (key, _) = try Fixtures.distributionIdentity()
        let (_, other) = try Fixtures.distributionIdentity()
        let asc = StubAppStoreConnect([
            route(.get, "/v1/certificates") { _ in Fixtures.certificates([("OTHER", other, "2099-01-01T00:00:00Z")]) }
        ])

        await #expect(throws: ReleaseError.noMatchingDistributionCertificate) {
            _ = try await AppStoreProvisioner(api: asc.client(key: Fixtures.ascKey())).distributionCertificate(
                for: key, now: Date())
        }
    }

    @Test func reusesTheActiveProfileForTheCertificate() async throws {
        let name = AppStoreProvisioner.profileName(certificateID: "CERT1")
        let content = Data("profile-bytes".utf8).base64EncodedString()
        let asc = StubAppStoreConnect([
            route(.get, "/v1/bundleIds/BUNDLE1/profiles") { _ in
                Fixtures.profiles([(name, "INVALID", "c3RhbGU="), (name, "ACTIVE", content)])
            }
        ])

        let profile = try await AppStoreProvisioner(api: asc.client(key: Fixtures.ascKey()))
            .appStoreProfile(bundleIDResource: "BUNDLE1", certificateID: "CERT1")

        #expect(profile == Data("profile-bytes".utf8))
        #expect(asc.requests.allSatisfy { $0.method == .get })
    }

    @Test func createsAProfileWhenNoneIsActive() async throws {
        let name = AppStoreProvisioner.profileName(certificateID: "CERT1")
        let asc = StubAppStoreConnect([
            route(.get, "/v1/bundleIds/BUNDLE1/profiles") { _ in Fixtures.profiles([]) },
            route(.post, "/v1/profiles", status: 201) { _ in
                Fixtures.profile(name: name, content: Data("new".utf8).base64EncodedString())
            },
        ])

        let profile = try await AppStoreProvisioner(api: asc.client(key: Fixtures.ascKey()))
            .appStoreProfile(bundleIDResource: "BUNDLE1", certificateID: "CERT1")

        #expect(profile == Data("new".utf8))
        let body = try #require(asc.requests.last).json()
        let data = try #require(body["data"] as? [String: Any])
        let attributes = try #require(data["attributes"] as? [String: Any])
        #expect(attributes["profileType"] as? String == "IOS_APP_STORE")
        #expect(attributes["name"] as? String == name)
    }

    @Test func requiresARegisteredBundleIDAndAppRecord() async throws {
        let asc = StubAppStoreConnect([
            route(.get, "/v1/bundleIds") { _ in Fixtures.bundleIDs("com.gkze.origin-ios.widget") },
            route(.get, "/v1/apps") { _ in #"{"data":[],\#(Fixtures.links)}"# },
        ])
        let provisioner = AppStoreProvisioner(api: try asc.client(key: Fixtures.ascKey()))

        await #expect(throws: ReleaseError.bundleIDNotRegistered("com.gkze.origin-ios")) {
            _ = try await provisioner.bundleIDResource("com.gkze.origin-ios")
        }
        await #expect(throws: ReleaseError.appRecordMissing(bundleID: "com.gkze.origin-ios")) {
            _ = try await provisioner.appID(bundleID: "com.gkze.origin-ios")
        }
    }

    @Test func confirmsTheConfiguredBundleIDAndApp() async throws {
        let asc = StubAppStoreConnect([
            route(.get, "/v1/bundleIds") { _ in Fixtures.bundleIDs("com.gkze.origin-ios") },
            route(.get, "/v1/apps") { _ in Fixtures.apps("com.gkze.origin-ios") },
        ])

        try await AppStoreProvisioner(api: asc.client(key: Fixtures.ascKey())).confirm(Fixtures.target)

        #expect(asc.requests.allSatisfy { $0.method == .get })
    }

    @Test func refusesAnAppOtherThanTheConfiguredOne() async throws {
        let asc = StubAppStoreConnect([
            route(.get, "/v1/bundleIds") { _ in Fixtures.bundleIDs("com.gkze.origin-ios") },
            route(.get, "/v1/apps") { _ in Fixtures.apps("com.gkze.origin-ios", id: "999") },
        ])

        await #expect(
            throws: ReleaseError.targetMismatch(field: "appID", configured: Fixtures.target.appID, actual: "999")
        ) {
            try await AppStoreProvisioner(api: asc.client(key: Fixtures.ascKey())).confirm(Fixtures.target)
        }
    }

    @Test func refusesABundleIDResourceOtherThanTheConfiguredOne() async throws {
        let asc = StubAppStoreConnect([
            route(.get, "/v1/bundleIds") { _ in Fixtures.bundleIDs("com.gkze.origin-ios", id: "OTHER") }
        ])

        await #expect(
            throws: ReleaseError.targetMismatch(field: "bundleIDResourceID", configured: "BUNDLE1", actual: "OTHER")
        ) {
            try await AppStoreProvisioner(api: asc.client(key: Fixtures.ascKey())).confirm(Fixtures.target)
        }
    }

    @Test func surfacesAppleErrorDetails() async throws {
        let asc = StubAppStoreConnect([
            route(.get, "/v1/apps", status: 401) { _ in #"{"errors":[{"title":"Unauthorized","detail":"Key revoked"}]}"#
            }
        ])

        await #expect(throws: (any Error).self) {
            _ = try await AppStoreProvisioner(api: asc.client(key: Fixtures.ascKey())).appID(
                bundleID: "com.gkze.origin-ios")
        }
        do {
            _ = try await AppStoreProvisioner(api: asc.client(key: Fixtures.ascKey())).appID(
                bundleID: "com.gkze.origin-ios")
        } catch {
            #expect(String(describing: error).contains("Key revoked"))
        }
    }
}

struct UploadPlanTests {
    func operation(_ offset: Int64, _ length: Int64) -> Components.Schemas.DeliveryFileUploadOperation {
        .init(
            method: "PUT",
            url: "https://upload.test/\(offset)",
            length: length,
            offset: offset,
            requestHeaders: [.init(name: "Content-Type", value: "application/octet-stream")]
        )
    }

    @Test func ordersPartsAndChecksCoverage() throws {
        let parts = try UploadPart.plan([operation(5, 5), operation(0, 5)], fileSize: 10)
        #expect(parts.map(\.offset) == [0, 5])
        #expect(parts.first?.headers == [UploadPart.Header(name: "Content-Type", value: "application/octet-stream")])
    }

    @Test func rejectsGapsOverlapsAndShortCoverage() {
        #expect(throws: ReleaseError.self) { try UploadPart.plan([operation(0, 4), operation(5, 5)], fileSize: 10) }
        #expect(throws: ReleaseError.self) { try UploadPart.plan([operation(0, 6), operation(5, 5)], fileSize: 10) }
        #expect(throws: ReleaseError.self) { try UploadPart.plan([operation(0, 5)], fileSize: 10) }
    }
}

struct TestFlightReleaseTests {
    /// A minimal unsigned `.app` like `xtool dev build` leaves behind.
    func makeApp(bundleID: String) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appending(path: "xtool-\(UUID().uuidString)")
        let app = root.appending(path: "OriginApp.app")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        try PropertyListSerialization.data(
            fromPropertyList: [
                "CFBundleIdentifier": bundleID,
                "CFBundleShortVersionString": "0.1.0",
                "CFBundleVersion": "1",
                "CFBundleExecutable": "OriginApp",
            ],
            format: .binary,
            options: 0
        ).write(to: app.appending(path: "Info.plist"))
        try Data([0xCF, 0xFA, 0xED, 0xFE]).write(to: app.appending(path: "OriginApp"))
        return app
    }

    @Test func signsPackagesAndUploadsABuild() async throws {
        let (key, certificate) = try Fixtures.distributionIdentity()
        let profileName = AppStoreProvisioner.profileName(certificateID: "CERT1")
        let profileBytes = Data("mobileprovision".utf8)
        let uploadedSize = Mutex<Int64>(0)
        let polls = Mutex(0)

        let asc = StubAppStoreConnect([
            route(.get, "/v1/bundleIds") { _ in Fixtures.bundleIDs("com.gkze.origin-ios") },
            route(.get, "/v1/apps") { _ in Fixtures.apps("com.gkze.origin-ios") },
            route(.get, "/v1/certificates") { _ in
                Fixtures.certificates([("CERT1", certificate, "2099-01-01T00:00:00Z")])
            },
            route(.get, "/v1/bundleIds/BUNDLE1/profiles") { _ in
                Fixtures.profiles([(profileName, "ACTIVE", profileBytes.base64EncodedString())])
            },
            route(.post, "/v1/buildUploads", status: 201) { _ in
                #"{"data":{"type":"buildUploads","id":"UP1"},\#(Fixtures.links)}"#
            },
            route(.post, "/v1/buildUploadFiles", status: 201) { request in
                let attributes = try #require(
                    (try request.json()["data"] as? [String: Any])?["attributes"] as? [String: Any])
                let size = try #require(
                    attributes["fileSize"] as? Int64 ?? (attributes["fileSize"] as? Int).map(Int64.init))
                uploadedSize.withLock { $0 = size }
                let half = size / 2
                return #"""
                    {"data":{"type":"buildUploadFiles","id":"F1","attributes":{"uploadOperations":[
                      {"method":"PUT","url":"https://upload.test/a","offset":0,"length":\#(half)},
                      {"method":"PUT","url":"https://upload.test/b","offset":\#(half),"length":\#(size - half)}]}},\#(Fixtures.links)}
                    """#
            },
            route(.patch, "/v1/buildUploadFiles/F1") { _ in
                #"{"data":{"type":"buildUploadFiles","id":"F1"},\#(Fixtures.links)}"#
            },
            route(.get, "/v1/buildUploads/UP1") { _ in
                let state = polls.withLock { count in
                    count += 1
                    return count == 1 ? "PROCESSING" : "COMPLETE"
                }
                return Fixtures.buildUpload(state: state)
            },
        ])
        let api = try asc.client(key: Fixtures.ascKey())
        let sender = RecordingPartSender()
        let signer = RecordingSigner()
        let configuration = ReleaseConfiguration(target: Fixtures.target, apiKey: try Fixtures.ascKey())
        let release = TestFlightRelease(
            configuration: configuration,
            distributionKey: key,
            provisioner: AppStoreProvisioner(api: api),
            signer: signer,
            uploader: BuildUploader(api: api, sender: sender, sleep: noDelay, log: quiet),
            log: quiet
        )
        let source = try makeApp(bundleID: "com.gkze.origin-ios")
        let ipa = source.deletingLastPathComponent().appending(path: "dist/OriginApp.ipa")

        let outcome = try await release.run(
            .init(
                app: source,
                buildNumber: "7",
                toolchain: ToolchainInfo(
                    sdkVersion: "27.1", sdkName: "iphoneos27.1", sdkBuild: "23B74", xcode: "2710",
                    xcodeBuild: "18B5065a"),
                ipa: ipa,
                upload: true
            )
        )

        #expect(outcome == .init(ipa: ipa, shortVersion: "0.1.0", version: "7", buildUploadID: "UP1"))
        #expect(signer.signed.withLock { $0.map(\.1) } == ["CERT1"])

        let ipaData = try Data(contentsOf: ipa)
        let parts = sender.received.withLock { $0 }
        #expect(parts.map(\.0.url.lastPathComponent) == ["a", "b"])
        #expect(parts.reduce(Data()) { $0 + $1.1 } == ipaData)
        #expect(Int64(ipaData.count) == uploadedSize.withLock { $0 })

        let create = try #require(
            asc.requests.first { $0.method == .post && $0.pathWithoutQuery == "/v1/buildUploads" })
        let createData = try #require(try create.json()["data"] as? [String: Any])
        let appRelationship = (createData["relationships"] as? [String: Any])?["app"] as? [String: Any]
        #expect((appRelationship?["data"] as? [String: Any])?["id"] as? String == Fixtures.target.appID)

        let patch = try #require(asc.requests.first { $0.method == .patch }).json()
        let attributes = try #require((patch["data"] as? [String: Any])?["attributes"] as? [String: Any])
        let checksum = try #require((attributes["sourceFileChecksums"] as? [String: Any])?["file"] as? [String: Any])
        #expect(attributes["uploaded"] as? Bool == true)
        #expect(checksum["algorithm"] as? String == "MD5")
        #expect(
            checksum["hash"] as? String == Insecure.MD5.hash(data: ipaData).map { String(format: "%02x", $0) }.joined())

        let archive = try Archive(url: ipa, accessMode: .read)
        var info = Data()
        _ = try archive.extract(try #require(archive["Payload/OriginApp.app/Info.plist"])) { chunk in
            info.append(chunk)
        }
        let plist = try #require(try PropertyListSerialization.propertyList(from: info, format: nil) as? [String: Any])
        #expect(plist["CFBundleVersion"] as? String == "7")
        #expect(plist["DTXcode"] as? String == "2710")
        var embedded = Data()
        _ = try archive.extract(try #require(archive["Payload/OriginApp.app/embedded.mobileprovision"])) { chunk in
            embedded.append(chunk)
        }
        #expect(embedded == profileBytes)

        let original =
            try PropertyListSerialization.propertyList(
                from: Data(contentsOf: source.appending(path: "Info.plist")),
                format: nil
            ) as? [String: Any]
        #expect(original?["CFBundleVersion"] as? String == "1")
    }

    @Test func processingFailureReportsAppleErrors() async throws {
        let asc = StubAppStoreConnect([
            route(.get, "/v1/buildUploads/UP1") { _ in
                Fixtures.buildUpload(
                    state: "FAILED",
                    errors: [["code": "ITMS-90713", "description": "Missing CFBundleIconName"]]
                )
            }
        ])
        let uploader = BuildUploader(
            api: try asc.client(key: Fixtures.ascKey()), sender: RecordingPartSender(), sleep: noDelay, log: quiet)

        await #expect(throws: ReleaseError.processingFailed(["ITMS-90713: Missing CFBundleIconName"])) {
            try await uploader.waitForProcessing(buildUploadID: "UP1")
        }
    }

    @Test func processingWaitIsBounded() async throws {
        let asc = StubAppStoreConnect([
            route(.get, "/v1/buildUploads/UP1") { _ in Fixtures.buildUpload(state: "PROCESSING") }
        ])
        var polling = BuildUploader.Polling()
        polling.interval = .seconds(10)
        polling.timeout = .seconds(30)
        let uploader = BuildUploader(
            api: try asc.client(key: Fixtures.ascKey()),
            sender: RecordingPartSender(),
            polling: polling,
            sleep: noDelay,
            log: quiet
        )

        await #expect(throws: ReleaseError.processingTimedOut(lastState: "PROCESSING")) {
            try await uploader.waitForProcessing(buildUploadID: "UP1")
        }
        #expect(asc.requests.count == 4)
    }
}
