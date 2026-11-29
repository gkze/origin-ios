import Foundation
import OriginFeatures
import OriginKit
import Synchronization
import Testing

@MainActor
struct PagedListTests {
    struct Item: Identifiable, Equatable, Sendable {
        let id: Int
    }

    @Test func loadsFurtherPagesFromTheLastItem() async {
        let list = PagedList<Item> { token in
            token == nil
                ? Page(items: [Item(id: 1), Item(id: 2)], nextPageToken: "p2")
                : Page(items: [Item(id: 3)], nextPageToken: nil)
        }

        await list.refresh()
        await list.loadMore(after: Item(id: 1))
        #expect(list.items.map(\.id) == [1, 2])

        await list.loadMore(after: Item(id: 2))
        #expect(list.items.map(\.id) == [1, 2, 3])
        #expect(!list.hasMore)
        #expect(list.phase == .loaded)
    }

    @Test func aFailedLaterPageKeepsEarlierItems() async {
        let list = PagedList<Item> { token throws(OriginError) in
            guard token == nil else { throw .rateLimited(message: nil) }
            return Page(items: [Item(id: 1)], nextPageToken: "p2")
        }

        await list.refresh()
        await list.loadNextPage()

        #expect(list.items.map(\.id) == [1])
        #expect(list.phase == .nextPageFailed(.rateLimited(message: nil)))
        #expect(list.hasMore)
    }

    @Test func aFailedFirstPageClearsItems() async {
        let fail = Mutex(false)
        let list = PagedList<Item> { _ throws(OriginError) in
            if fail.withLock({ $0 }) { throw .unauthenticated }
            return Page(items: [Item(id: 1)], nextPageToken: nil)
        }

        await list.refresh()
        fail.withLock { $0 = true }
        await list.refresh()

        #expect(list.items.isEmpty)
        #expect(list.phase == .failed(.unauthenticated))
    }
}

@MainActor
struct PullRequestDetailModelTests {
    @Test func loadsChecksForTheHeadCommitAlongsideReviews() async {
        let client = FakeOriginClient(
            .init(
                pullRequest: { number in makePull(number: number, headSHA: "head1") },
                reviews: { [makeReview(.approve)] },
                checkRuns: { _ in
                    Page(
                        items: [
                            CheckRun(
                                id: "c", name: "ci", outcome: .failure, summary: nil, detailsURL: nil, completedAt: nil)
                        ],
                        nextPageToken: "more"
                    )
                }
            )
        )
        let model = PullRequestDetailModel(client: client, repo: rocket, number: 17)

        await model.load()

        #expect(model.pullRequest.value?.number == 17)
        #expect(model.reviews.value?.count == 1)
        #expect(model.checks.value?.summary.overall == .failure)
        #expect(model.checks.value?.isPartial == true)
        #expect(client.calls.withLock { $0 }.contains("checkRuns(head1)"))
    }

    @Test func aFailingSectionDoesNotHideTheOthers() async {
        let client = FakeOriginClient(
            .init(
                pullRequest: { _ in makePull() },
                reviews: { () throws(OriginError) in throw .forbidden(message: "no") },
                comments: { [] }
            )
        )
        let model = PullRequestDetailModel(client: client, repo: rocket, number: 17)

        await model.load()

        #expect(model.reviews.error == .forbidden(message: "no"))
        #expect(model.comments.value?.isEmpty == true)
        #expect(model.pullRequest.value != nil)
    }

    @Test func aMissingPullRequestSkipsTheSections() async {
        let client = FakeOriginClient()
        let model = PullRequestDetailModel(client: client, repo: rocket, number: 404)

        await model.load()

        #expect(model.pullRequest.error == .notFound(message: nil))
        #expect(client.calls.withLock { $0 } == ["pullRequest"])
    }

    @Test func approvingAllowsAnEmptyBodyAndReloads() async throws {
        let submitted = Mutex<[(ReviewVerdict, String)]>([])
        let client = FakeOriginClient(
            .init(
                pullRequest: { _ in makePull() },
                submitReview: { verdict, body in
                    submitted.withLock { $0.append((verdict, body)) }
                    return makeReview(verdict, body: body)
                }
            )
        )
        let model = PullRequestDetailModel(client: client, repo: rocket, number: 17)

        try await model.submitReview(verdict: .approve, body: "  ")

        #expect(submitted.withLock { $0.map(\.0) } == [.approve])
        #expect(submitted.withLock { $0.map(\.1) } == [""])
        #expect(model.action == .idle)
        #expect(client.calls.withLock { $0 }.filter { $0 == "pullRequest" }.count == 1)
    }

    @Test(arguments: [ReviewVerdict.requestChanges, .comment])
    func otherVerdictsRequireText(verdict: ReviewVerdict) async {
        let client = FakeOriginClient()
        let model = PullRequestDetailModel(client: client, repo: rocket, number: 17)

        await #expect(throws: PullRequestDetailModel.ValidationError.bodyRequired) {
            try await model.submitReview(verdict: verdict, body: " \n")
        }
        #expect(client.calls.withLock { $0 }.isEmpty)
    }

    @Test func aRejectedCommentSurfacesTheError() async throws {
        var script = FakeOriginClient.Script()
        script.addComment = { _ throws(OriginError) in throw .forbidden(message: "read-only") }
        let client = FakeOriginClient(script)
        let model = PullRequestDetailModel(client: client, repo: rocket, number: 17)

        try await model.addComment("Nice")

        #expect(model.action == .failed(.forbidden(message: "read-only")))
        model.dismissActionError()
        #expect(model.action == .idle)
    }
}

@MainActor
struct SignInModelTests {
    func makeSession(_ respond: @escaping @Sendable (String) -> (Int, String?)) throws -> AuthSession {
        let transport = ScriptedAuthTransport(respond)
        return AuthSession(
            store: MemoryStore(),
            authAPI: CursorAuthAPI(transport: transport, baseURL: try #require(URL(string: "https://auth.test")))
        )
    }

    @Test func apiKeySignInSignsTheSessionIn() async throws {
        let session = try makeSession { _ in (200, #"{"accessToken":"a","refreshToken":"r"}"#) }
        let model = SignInModel(
            session: session, poller: LoginPoller(sleep: { _ in }, poll: { _ in .pending }),
            website: try #require(URL(string: "https://cursor.com")))
        model.apiKey = "key"

        await model.signInWithAPIKey()

        #expect(await session.state == .signedIn)
        #expect(model.status == .idle)
        #expect(model.apiKey.isEmpty)
    }

    @Test func rejectedAPIKeyExplainsWhy() async throws {
        let session = try makeSession { _ in (403, nil) }
        let model = SignInModel(
            session: session, poller: LoginPoller(sleep: { _ in }, poll: { _ in .pending }),
            website: try #require(URL(string: "https://cursor.com")))
        model.apiKey = "key"

        await model.signInWithAPIKey()

        #expect(model.status == .failed(message: AuthError.invalidAPIKey.localizedDescription))
        #expect(await session.state == .signedOut)
    }

    @Test func browserSignInPresentsTheLoginPageAndCompletesFromPolling() async throws {
        let session = try makeSession { _ in (500, nil) }
        let tokens = TokenPair(accessToken: "a", refreshToken: "r")
        let poller = LoginPoller(sleep: { _ in await Task.yield() }, poll: { _ in .complete(tokens) })
        let model = SignInModel(
            session: session, poller: poller, website: try #require(URL(string: "https://cursor.com")))

        let url = model.startBrowserSignIn()

        #expect(url.path == "/loginDeepControl")
        #expect(model.status == .awaitingBrowser(url: url))
        for _ in 0..<100 where await session.state != .signedIn { await Task.yield() }
        #expect(await session.state == .signedIn)
        #expect(model.status == .idle)
    }

    @Test func cancellingBrowserSignInReturnsToIdle() async throws {
        let session = try makeSession { _ in (500, nil) }
        let poller = LoginPoller(sleep: { try await Task.sleep(for: $0) }, poll: { _ in .pending })
        let model = SignInModel(
            session: session, poller: poller, website: try #require(URL(string: "https://cursor.com")))

        model.startBrowserSignIn()
        model.cancelBrowserSignIn()

        #expect(model.status == .idle)
        #expect(await session.state == .signedOut)
    }
}
