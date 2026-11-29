import Foundation
import HTTPTypes
import OriginKit
import Synchronization
import Testing

struct AuthSessionTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func makeSession(
        stored: Credentials? = nil,
        failSaves: Bool = false,
        _ respond: @escaping @Sendable (RecordedRequest) throws -> StubResponse
    ) throws -> (AuthSession, InMemoryCredentialStore, StubTransport) {
        let transport = StubTransport(respond)
        let store = InMemoryCredentialStore(stored, failSaves: failSaves)
        let api = CursorAuthAPI(transport: transport, baseURL: try #require(URL(string: "https://auth.test")))
        let fixedNow = now
        return (AuthSession(store: store, authAPI: api) { fixedNow }, store, transport)
    }

    @Test func apiKeySignInExchangesAndPersists() async throws {
        let (session, store, transport) = try makeSession { _ in .json(tokensJSON(access: "access-1", refresh: "r")) }

        try await session.signIn(apiKey: "  key_abc  ")

        #expect(await session.state == .signedIn)
        #expect(store.current == Credentials(accessToken: AccessToken("access-1"), grant: .apiKey("key_abc")))
        let request = try #require(transport.requests.first)
        #expect(request.method == .post)
        #expect(request.pathWithoutQuery == "/auth/exchange_user_api_key")
        #expect(request.authorization == "Bearer key_abc")
    }

    @Test func rejectedAPIKeyStoresNothing() async throws {
        let (session, store, _) = try makeSession { _ in .status(401) }

        await #expect(throws: AuthError.invalidAPIKey) { try await session.signIn(apiKey: "bad") }

        #expect(await session.state == .signedOut)
        #expect(store.current == nil)
    }

    @Test func blankAPIKeyIsRejectedWithoutARequest() async throws {
        let (session, _, transport) = try makeSession { _ in .status(500) }

        await #expect(throws: AuthError.invalidAPIKey) { try await session.signIn(apiKey: "   ") }

        #expect(transport.requests.isEmpty)
    }

    @Test func restoresStoredCredentials() async throws {
        let stored = Credentials(accessToken: AccessToken("a"), grant: .apiKey("k"))
        let (session, _, _) = try makeSession(stored: stored) { _ in .status(500) }

        #expect(try await session.restore() == .signedIn)
        #expect(try await session.accessToken() == "a")
    }

    @Test func refreshesABrowserTokenBeforeItExpires() async throws {
        let expiring = makeJWT(expiresAt: now.addingTimeInterval(30))
        let stored = Credentials(accessToken: AccessToken(expiring), grant: .browserLogin(refreshToken: "refresh-1"))
        let (session, store, transport) = try makeSession(stored: stored) { _ in
            .json(#"{"access_token":"access-2","refresh_token":"refresh-2"}"#)
        }
        try await session.restore()

        #expect(try await session.accessToken() == "access-2")

        let request = try #require(transport.requests(to: "/oauth/token").first)
        let body = try request.jsonBody()
        #expect(body["grant_type"] as? String == "refresh_token")
        #expect(body["refresh_token"] as? String == "refresh-1")
        #expect(store.current?.grant == .browserLogin(refreshToken: "refresh-2"))
    }

    @Test func keepsTheRefreshTokenWhenTheHostDoesNotRotateIt() async throws {
        let stored = Credentials(
            accessToken: AccessToken(makeJWT(expiresAt: now)),
            grant: .browserLogin(refreshToken: "refresh-1")
        )
        let (session, store, _) = try makeSession(stored: stored) { _ in .json(#"{"access_token":"access-2"}"#) }
        try await session.restore()

        _ = try await session.accessToken()

        #expect(store.current?.grant == .browserLogin(refreshToken: "refresh-1"))
    }

    @Test func doesNotRefreshAFreshToken() async throws {
        let fresh = makeJWT(expiresAt: now.addingTimeInterval(3600))
        let stored = Credentials(accessToken: AccessToken(fresh), grant: .browserLogin(refreshToken: "r"))
        let (session, _, transport) = try makeSession(stored: stored) { _ in .status(500) }
        try await session.restore()

        #expect(try await session.accessToken() == fresh)
        #expect(transport.requests.isEmpty)
    }

    @Test func concurrentCallersShareOneRenewal() async throws {
        let stored = Credentials(accessToken: AccessToken(makeJWT(expiresAt: now)), grant: .apiKey("key"))
        let (session, _, transport) = try makeSession(stored: stored) { _ in
            .json(tokensJSON(access: "renewed", refresh: "r"))
        }
        try await session.restore()

        let tokens = try await withThrowingTaskGroup(of: String.self) { group in
            for _ in 0..<8 { group.addTask { try await session.accessToken() } }
            return try await group.reduce(into: []) { $0.append($1) }
        }

        #expect(tokens == Array(repeating: "renewed", count: 8))
        #expect(transport.requests(to: "/auth/exchange_user_api_key").count == 1)
    }

    @Test func refusedRefreshEndsTheSession() async throws {
        let stored = Credentials(
            accessToken: AccessToken(makeJWT(expiresAt: now)), grant: .browserLogin(refreshToken: "r"))
        let (session, store, _) = try makeSession(stored: stored) { _ in .status(401) }
        try await session.restore()

        await #expect(throws: AuthError.sessionExpired) { _ = try await session.accessToken() }

        #expect(await session.state == .signedOut)
        #expect(store.current == nil)
    }

    @Test func shouldLogoutEndsTheSession() async throws {
        let stored = Credentials(
            accessToken: AccessToken(makeJWT(expiresAt: now)), grant: .browserLogin(refreshToken: "r"))
        let (session, store, _) = try makeSession(stored: stored) { _ in
            .json(#"{"access_token":"x","shouldLogout":true}"#)
        }
        try await session.restore()

        await #expect(throws: AuthError.sessionExpired) { _ = try await session.accessToken() }
        #expect(store.current == nil)
    }

    @Test func transientRefreshFailureKeepsCredentials() async throws {
        let stored = Credentials(
            accessToken: AccessToken(makeJWT(expiresAt: now)), grant: .browserLogin(refreshToken: "r"))
        let (session, store, _) = try makeSession(stored: stored) { _ in .status(503) }
        try await session.restore()

        await #expect(throws: AuthError.refreshUnavailable(status: 503)) { _ = try await session.accessToken() }

        #expect(await session.state == .signedIn)
        #expect(store.current == stored)
    }

    @Test func renewalIsSkippedWhenAnotherCallerAlreadyReplacedTheToken() async throws {
        let stored = Credentials(accessToken: AccessToken("current"), grant: .apiKey("key"))
        let (session, _, transport) = try makeSession(stored: stored) { _ in .status(500) }
        try await session.restore()

        #expect(try await session.renewAccessToken(rejected: "older") == "current")
        #expect(transport.requests.isEmpty)
    }

    @Test func signOutDeletesCredentials() async throws {
        let stored = Credentials(accessToken: AccessToken("a"), grant: .apiKey("k"))
        let (session, store, _) = try makeSession(stored: stored) { _ in .status(500) }
        try await session.restore()

        try await session.signOut()

        #expect(store.current == nil)
        await #expect(throws: AuthError.signedOut) { _ = try await session.accessToken() }
    }

    @Test func keychainFailureSurfacesAndLeavesTheUserSignedOut() async throws {
        let (session, _, _) = try makeSession(failSaves: true) { _ in .json(tokensJSON(access: "a", refresh: "r")) }

        await #expect(throws: AuthError.credentialStorage("save failed")) {
            try await session.signIn(apiKey: "key")
        }
        #expect(await session.state == .signedOut)
    }
}
