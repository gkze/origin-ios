import Foundation
import OriginKit
import Synchronization
import Testing

struct BrowserLoginTests {
    /// RFC 7636 Appendix B.
    @Test func derivesTheS256ChallengeFromTheVerifier() throws {
        let bytes: [UInt8] = [
            116, 24, 223, 180, 151, 153, 224, 37, 79, 250, 96, 125, 216, 173, 187, 186, 22, 212, 37, 77, 105, 214,
            191, 240, 91, 88, 5, 88, 83, 132, 141, 121,
        ]
        let request = BrowserLoginRequest(
            uuid: try #require(UUID(uuidString: "6F9619FF-8B86-D011-B42D-00C04FC964FF")), verifierBytes: bytes)

        #expect(request.verifier == "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk")
        #expect(request.challenge == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
        #expect(request.uuid == "6f9619ff-8b86-d011-b42d-00c04fc964ff")
    }

    @Test func buildsTheCLIsLoginURL() throws {
        let request = BrowserLoginRequest(uuid: UUID(), verifierBytes: Array(repeating: 1, count: 32))
        let url = request.loginURL(website: try #require(URL(string: "https://cursor.com")))
        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))

        #expect(components.path == "/loginDeepControl")
        let query = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value) })
        #expect(query["challenge"] == request.challenge)
        #expect(query["uuid"] == request.uuid)
        #expect(query["mode"] == "login")
        #expect(query["redirectTarget"] == "origin")
        #expect(query["verifier"] == nil)
    }

    @Test func randomRequestsAreUnique() {
        let first = BrowserLoginRequest.random()
        let second = BrowserLoginRequest.random()
        #expect(first != second)
    }
}

struct LoginPollerTests {
    let request = BrowserLoginRequest(uuid: UUID(), verifierBytes: Array(repeating: 7, count: 32))
    let tokens = TokenPair(accessToken: "a", refreshToken: "r")

    @Test func followsTheCLIBackoffSchedule() {
        let policy = LoginPoller.Policy()
        #expect(policy.delay(afterAttempt: 0) == .seconds(1))
        #expect(policy.delay(afterAttempt: 1) == .milliseconds(1200))
        #expect(policy.delay(afterAttempt: 50) == .seconds(10))
    }

    @Test func returnsTokensOncePollingCompletes() async throws {
        let results = Mutex<[CursorAuthAPI.PollResult]>([.pending, .pending, .complete(tokens)])
        let sleeps = Mutex<[Duration]>([])
        let poller = LoginPoller(
            sleep: { duration in sleeps.withLock { $0.append(duration) } },
            poll: { _ in
                results.withLock { $0.removeFirst() }
            })

        #expect(try await poller.waitForLogin(request) == tokens)
        #expect(sleeps.withLock { $0 } == [.seconds(1), .milliseconds(1200)])
    }

    @Test func pollsTheAuthHostWithUUIDAndVerifier() async throws {
        let transport = StubTransport { _ in .json(tokensJSON(access: "a", refresh: "r")) }
        let api = CursorAuthAPI(transport: transport, baseURL: try #require(URL(string: "https://auth.test")))

        #expect(try await api.poll(request) == .complete(tokens))

        let recorded = try #require(transport.requests.first)
        #expect(recorded.pathWithoutQuery == "/auth/poll")
        #expect(recorded.queryItems == ["uuid": request.uuid, "verifier": request.verifier])
        #expect(recorded.authorization == nil)
    }

    @Test func treats404AsPending() async throws {
        let api = CursorAuthAPI(
            transport: StubTransport { _ in .status(404) },
            baseURL: try #require(URL(string: "https://auth.test"))
        )
        #expect(try await api.poll(request) == .pending)
    }

    @Test func givesUpAfterThreeConsecutiveErrors() async throws {
        struct Offline: Error {}
        let calls = Mutex(0)
        let poller = LoginPoller(
            sleep: { _ in },
            poll: { _ in
                calls.withLock { $0 += 1 }
                throw Offline()
            }
        )

        await #expect(throws: Offline.self) { _ = try await poller.waitForLogin(request) }
        #expect(calls.withLock { $0 } == 3)
    }

    @Test func aSuccessfulPollResetsTheErrorCount() async throws {
        struct Offline: Error {}
        let script = Mutex<[Result<CursorAuthAPI.PollResult, Offline>]>([
            .failure(Offline()), .failure(Offline()), .success(.pending),
            .failure(Offline()), .failure(Offline()), .success(.complete(tokens)),
        ])
        let poller = LoginPoller(sleep: { _ in }, poll: { _ in try script.withLock { $0.removeFirst() }.get() })

        #expect(try await poller.waitForLogin(request) == tokens)
    }

    @Test func timesOutAfterMaxAttempts() async throws {
        var policy = LoginPoller.Policy()
        policy.maxAttempts = 4
        let poller = LoginPoller(policy: policy, sleep: { _ in }, poll: { _ in .pending })

        await #expect(throws: LoginPoller.Failure.timedOut) { _ = try await poller.waitForLogin(request) }
    }

    @Test func stopsWhenCancelled() async throws {
        let poller = LoginPoller(sleep: { try await Task.sleep(for: $0) }, poll: { _ in .pending })
        let task = Task { try await poller.waitForLogin(request) }
        task.cancel()

        await #expect(throws: CancellationError.self) { _ = try await task.value }
    }
}

struct AccessTokenTests {
    @Test func readsExpiryFromTheJWT() {
        let expiry = Date(timeIntervalSince1970: 1_900_000_000)
        let token = AccessToken(makeJWT(expiresAt: expiry))

        #expect(token.expiresAt == expiry)
        #expect(token.needsRefresh(at: expiry.addingTimeInterval(-30)))
        #expect(!token.needsRefresh(at: expiry.addingTimeInterval(-120)))
    }

    @Test func opaqueTokensAreRefreshedOnlyOnRejection() {
        let token = AccessToken("not-a-jwt")
        #expect(token.expiresAt == nil)
        #expect(!token.needsRefresh(at: .distantFuture))
    }

    @Test func credentialsRoundTripThroughStorageEncoding() throws {
        let credentials = Credentials(accessToken: AccessToken("a"), grant: .browserLogin(refreshToken: "r"))
        let decoded = try JSONDecoder().decode(Credentials.self, from: JSONEncoder().encode(credentials))
        #expect(decoded == credentials)
    }
}
