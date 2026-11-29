import Foundation
import OriginKit
import Synchronization
import Testing

struct BearerAuthMiddlewareTests {
    func makeClient(
        _ respond: @escaping @Sendable (RecordedRequest) throws -> StubResponse
    ) async throws -> (LiveOriginClient, StubTransport, InMemoryCredentialStore) {
        let transport = StubTransport(respond)
        let store = InMemoryCredentialStore(Credentials(accessToken: AccessToken("stale"), grant: .apiKey("key")))
        let session = AuthSession(
            store: store,
            authAPI: CursorAuthAPI(transport: transport, baseURL: try #require(URL(string: "https://auth.test")))
        )
        try await session.restore()
        let client = LiveOriginClient(
            transport: transport,
            session: session,
            serverURL: try #require(URL(string: "https://api.test"))
        )
        return (client, transport, store)
    }

    @Test func renewsAndRetriesOnceAfter401() async throws {
        let (client, transport, store) = try await makeClient { request in
            switch (request.pathWithoutQuery, request.authorization) {
            case ("/auth/exchange_user_api_key", _): .json(tokensJSON(access: "fresh", refresh: "r"))
            case (_, "Bearer fresh"): .json(#"{"namespaces":[]}"#)
            default: .status(401)
            }
        }

        let page = try await client.namespaces(pageToken: nil)

        #expect(page.items.isEmpty)
        let apiCalls = transport.requests(to: "/v1/origin/namespaces")
        #expect(apiCalls.map(\.authorization) == ["Bearer stale", "Bearer fresh"])
        #expect(store.current?.accessToken == AccessToken("fresh"))
    }

    @Test func secondRejectionSurfacesAsUnauthenticated() async throws {
        let (client, transport, _) = try await makeClient { request in
            request.pathWithoutQuery == "/auth/exchange_user_api_key"
                ? .json(tokensJSON(access: "fresh", refresh: "r")) : .status(401)
        }

        await #expect(throws: OriginError.unauthenticated) { _ = try await client.namespaces(pageToken: nil) }
        #expect(transport.requests(to: "/v1/origin/namespaces").count == 2)
    }

    @Test func revokedKeySignsOutAndSurfacesAsUnauthenticated() async throws {
        let (client, _, store) = try await makeClient { _ in .status(401) }

        await #expect(throws: OriginError.unauthenticated) { _ = try await client.namespaces(pageToken: nil) }
        #expect(store.current == nil)
    }
}
