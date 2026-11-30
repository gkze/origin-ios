import Foundation
import HTTPTypes
import OriginKit
import Testing

/// Exercises the generated client end to end (request encoding, routing,
/// response decoding, middleware) against an in-process transport answering
/// with the pinned spec's own examples.
struct LiveOriginClientTests {
    let acmeRocket = RepoRef(owner: "acme", name: "rocket")

    func makeClient(
        _ respond: @escaping @Sendable (RecordedRequest) throws -> StubResponse
    ) async throws -> (LiveOriginClient, StubTransport) {
        let transport = StubTransport(respond)
        let store = InMemoryCredentialStore(Credentials(accessToken: AccessToken("token-1"), grant: .apiKey("key-1")))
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
        return (client, transport)
    }

    @Test func listsNamespacesWithBearerToken() async throws {
        let example = try SpecExamples.response("OriginService_ListNamespaces")
        let (client, transport) = try await makeClient { _ in .json(example) }

        let page = try await client.namespaces(pageToken: nil)

        #expect(page.items == [OriginNamespace(slug: "acme", kind: .team), OriginNamespace(slug: "jane", kind: .user)])
        #expect(page.nextPageToken == nil)
        let request = try #require(transport.requests.first)
        #expect(request.pathWithoutQuery == "/v1/origin/namespaces")
        #expect(request.authorization == "Bearer token-1")
    }

    @Test func forwardsPageTokens() async throws {
        let (client, transport) = try await makeClient { _ in .json(#"{"namespaces":[],"nextPageToken":"p2"}"#) }

        let page = try await client.namespaces(pageToken: "p1")

        #expect(page.nextPageToken == "p2")
        #expect(transport.requests.first?.queryItems["pageToken"] == "p1")
    }

    @Test func mapsRepositories() async throws {
        let example = try SpecExamples.response("OriginService_ListRepos")
        let (client, transport) = try await makeClient { _ in .json(example) }

        let repo = try #require(try await client.repositories(owner: "acme", pageToken: nil).items.first)

        #expect(repo.ref == acmeRocket)
        #expect(repo.defaultBranch == "main")
        #expect(repo.webURL?.absoluteString == "https://cursor.com/codebase/acme/rocket")
        #expect(transport.requests.first?.pathWithoutQuery == "/v1/origin/repos/acme")
    }

    @Test func listsPullRequestsMostRecentlyUpdatedFirst() async throws {
        let example = try SpecExamples.response("OriginService_ListPullRequests")
        let (client, transport) = try await makeClient { _ in .json(example) }

        let pull = try #require(try await client.pullRequests(acmeRocket, filter: .merged, pageToken: nil).items.first)

        #expect(pull.number == 17)
        #expect(pull.state == .open)
        #expect(pull.title == "Add launch telemetry")
        #expect(pull.author == OriginActor(kind: .user, displayName: "jane@acme.dev"))
        #expect(pull.headSHA == "9a41f0c3d2b8e7f6a5c4d3e2f1b0a9c8d7e6f5a4")
        #expect(pull.labels == ["bug"])
        let query = try #require(transport.requests.first).queryItems
        #expect(query["state"] == "merged")
        #expect(query["sortBy"] == "updated")
        #expect(query["direction"] == "desc")
    }

    @Test func listsChangedFilesWithPatches() async throws {
        let example = try SpecExamples.response("OriginService_ListPullRequestFiles")
        let (client, transport) = try await makeClient { _ in .json(example) }

        let file = try #require(try await client.changedFiles(acmeRocket, number: 17, pageToken: nil).items.first)

        #expect(file.path == "src/telemetry.ts")
        #expect(file.status == .modified)
        #expect(file.patch?.hasPrefix("@@ -12,6 +12,9 @@") == true)
        #expect(transport.requests.first?.pathWithoutQuery == "/v1/origin/repos/acme/rocket/pulls/17/files")
    }

    @Test func summarizesCheckRunsForTheHeadCommit() async throws {
        let example = try SpecExamples.response("OriginService_ListCheckRunsForCommit")
        let (client, transport) = try await makeClient { _ in .json(example) }

        let runs = try await client.checkRuns(acmeRocket, sha: "abc123", pageToken: nil).items

        #expect(runs.map(\.name) == ["unit-tests"])
        #expect(runs.first?.outcome == .success)
        #expect(runs.first?.summary == "Unit tests")
        #expect(CheckSummary(runs).overall == .success)
        #expect(transport.requests.first?.pathWithoutQuery == "/v1/origin/repos/acme/rocket/commits/abc123/check-runs")
    }

    @Test func decodesFileContentsAtARef() async throws {
        let example = try SpecExamples.response("OriginService_GetContents")
        let (client, transport) = try await makeClient { _ in .json(example) }

        let content = try await client.contents(acmeRocket, path: "src/telemetry.ts", gitRef: "add-telemetry")

        guard case .file(let file) = content else {
            Issue.record("expected a file, got \(content)")
            return
        }
        #expect(file.text == "console.log(\"launch\");\n")
        let query = try #require(transport.requests.first).queryItems
        #expect(query["path"] == "src/telemetry.ts")
        #expect(query["ref"] == "add-telemetry")
    }

    @Test func listsDirectoriesFoldersFirst() async throws {
        let body = #"""
            {"type":"dir","path":"","entries":[
              {"type":"file","name":"b.swift","path":"b.swift"},
              {"type":"dir","name":"Sources","path":"Sources"},
              {"type":"file","name":"A.md","path":"A.md"}]}
            """#
        let (client, transport) = try await makeClient { _ in .json(body) }

        let content = try await client.contents(acmeRocket, path: "", gitRef: nil)

        #expect(
            content
                == .directory([
                    RepoEntry(name: "Sources", path: "Sources", kind: .directory),
                    RepoEntry(name: "A.md", path: "A.md", kind: .file),
                    RepoEntry(name: "b.swift", path: "b.swift", kind: .file),
                ])
        )
        #expect(transport.requests.first?.queryItems["path"] == nil)
    }

    @Test func submitsAnApprovalReview() async throws {
        let example = try SpecExamples.response("OriginService_CreatePullRequestReview")
        let (client, transport) = try await makeClient { _ in .json(example) }

        let review = try await client.submitReview(acmeRocket, number: 17, verdict: .approve, body: "Ship it")

        #expect(review.verdict == .approve)
        let request = try #require(transport.requests.first)
        #expect(request.method == .post)
        #expect(request.pathWithoutQuery == "/v1/origin/repos/acme/rocket/pulls/17/reviews")
        let body = try request.jsonBody()
        #expect(body["verdict"] as? String == "approve")
        #expect(body["body"] as? String == "Ship it")
    }

    @Test func encodesRequestChangesVerdict() async throws {
        let example = try SpecExamples.response("OriginService_CreatePullRequestReview")
        let (client, transport) = try await makeClient { _ in .json(example) }

        _ = try await client.submitReview(acmeRocket, number: 17, verdict: .requestChanges, body: "Needs tests")

        #expect(try transport.requests.first?.jsonBody()["verdict"] as? String == "request_changes")
    }

    @Test func postsAGeneralComment() async throws {
        let example = try SpecExamples.response("OriginService_CreatePullRequestComment")
        let (client, transport) = try await makeClient { _ in .json(example) }

        let comment = try await client.addComment(acmeRocket, number: 17, body: "Looks good")

        #expect(comment.path == "src/telemetry/retry.ts")
        #expect(comment.line == 45)
        let body = try #require(try transport.requests.first?.jsonBody())
        #expect(body["body"] as? String == "Looks good")
        #expect(body["inline"] == nil)
    }

    @Test(arguments: [
        (400, OriginError.invalidRequest(message: "file too large")),
        (403, OriginError.forbidden(message: "file too large")),
        (404, OriginError.notFound(message: "file too large")),
        (429, OriginError.rateLimited(message: "file too large")),
        (503, OriginError.server(status: 503, message: "file too large")),
    ])
    func mapsErrorStatuses(status: Int, expected: OriginError) async throws {
        let (client, _) = try await makeClient { _ in .json(#"{"code":9,"message":"file too large"}"#, status: status) }

        await #expect(throws: expected) {
            _ = try await client.contents(acmeRocket, path: "big.bin", gitRef: nil)
        }
    }

    @Test func rejectsPullRequestsWithoutANumber() async throws {
        let (client, _) = try await makeClient { _ in .json(#"{"pullRequests":[{"title":"No number"}]}"#) }

        await #expect(throws: OriginError.malformedResponse("missing pullRequest.number")) {
            _ = try await client.pullRequests(acmeRocket, filter: .open, pageToken: nil)
        }
    }

    @Test func decodesProtobufFractionalTimestamps() async throws {
        let body = #"{"number":"3","state":"open","createdAt":"2026-08-01T09:30:00.123456789Z"}"#
        let (client, _) = try await makeClient { _ in .json(body) }

        let pull = try await client.pullRequest(acmeRocket, number: 3)

        let created = try #require(pull.createdAt)
        #expect(abs(created.timeIntervalSince1970 - 1_785_576_600.123) < 0.001)
    }
}
