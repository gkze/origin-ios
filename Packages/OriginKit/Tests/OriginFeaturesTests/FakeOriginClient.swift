import Foundation
import OriginKit
import Synchronization

/// Scripted `OriginClient`.
///
/// Unscripted operations fail with `notFound`.
final class FakeOriginClient: OriginClient {
    struct Script: Sendable {
        var pullRequest: @Sendable (Int) throws(OriginError) -> PullRequest = { _ throws(OriginError) in
            throw .notFound(message: nil)
        }
        var reviews: @Sendable () throws(OriginError) -> [Review] = { [] }
        var comments: @Sendable () throws(OriginError) -> [ReviewComment] = { [] }
        var checkRuns: @Sendable (String) throws(OriginError) -> Page<CheckRun> = { _ in
            Page(items: [], nextPageToken: nil)
        }
        var submitReview: @Sendable (ReviewVerdict, String) throws(OriginError) -> Review = {
            _, _ throws(OriginError) in
            throw .notFound(message: nil)
        }
        var addComment: @Sendable (String) throws(OriginError) -> ReviewComment = { _ throws(OriginError) in
            throw .notFound(message: nil)
        }
        var namespaces: @Sendable (String?) throws(OriginError) -> Page<OriginNamespace> = { _ in
            Page(items: [], nextPageToken: nil)
        }
    }

    private let script: Mutex<Script>
    let calls = Mutex<[String]>([])

    init(_ script: Script = Script()) {
        self.script = Mutex(script)
    }

    func update(_ change: (inout Script) -> Void) {
        script.withLock { change(&$0) }
    }

    private func record(_ call: String) -> Script {
        calls.withLock { $0.append(call) }
        return script.withLock { $0 }
    }

    func namespaces(pageToken: String?) async throws(OriginError) -> Page<OriginNamespace> {
        try record("namespaces(\(pageToken ?? "nil"))").namespaces(pageToken)
    }

    func repositories(owner _: String, pageToken _: String?) async throws(OriginError) -> Page<Repository> {
        throw .notFound(message: nil)
    }

    func repository(_: RepoRef) async throws(OriginError) -> Repository { throw .notFound(message: nil) }

    func branches(_: RepoRef, pageToken _: String?) async throws(OriginError) -> Page<Branch> {
        throw .notFound(message: nil)
    }

    func pullRequests(
        _: RepoRef,
        filter _: PullRequestListFilter,
        pageToken _: String?
    ) async throws(OriginError) -> Page<PullRequest> {
        throw .notFound(message: nil)
    }

    func pullRequest(_: RepoRef, number: Int) async throws(OriginError) -> PullRequest {
        try record("pullRequest").pullRequest(number)
    }

    func changedFiles(_: RepoRef, number _: Int, pageToken _: String?) async throws(OriginError) -> Page<ChangedFile> {
        throw .notFound(message: nil)
    }

    func reviews(_: RepoRef, number _: Int, pageToken _: String?) async throws(OriginError) -> Page<Review> {
        Page(items: try record("reviews").reviews(), nextPageToken: nil)
    }

    func submitReview(_: RepoRef, number _: Int, verdict: ReviewVerdict, body: String) async throws(OriginError)
        -> Review
    {
        try record("submitReview").submitReview(verdict, body)
    }

    func comments(_: RepoRef, number _: Int, pageToken _: String?) async throws(OriginError) -> Page<ReviewComment> {
        Page(items: try record("comments").comments(), nextPageToken: nil)
    }

    func addComment(_: RepoRef, number _: Int, body: String) async throws(OriginError) -> ReviewComment {
        try record("addComment").addComment(body)
    }

    func checkRuns(_: RepoRef, sha: String, pageToken _: String?) async throws(OriginError) -> Page<CheckRun> {
        try record("checkRuns(\(sha))").checkRuns(sha)
    }

    func contents(_: RepoRef, path _: String, gitRef _: String?) async throws(OriginError) -> RepoContent {
        throw .notFound(message: nil)
    }
}

let rocket = RepoRef(owner: "acme", name: "rocket")

func makePull(number: Int = 17, headSHA: String? = "abc") -> PullRequest {
    PullRequest(
        repo: rocket,
        number: number,
        title: "Add launch telemetry",
        body: "",
        state: .open,
        author: nil,
        headRef: "add-telemetry",
        headSHA: headSHA,
        baseRef: "main",
        createdAt: nil,
        updatedAt: nil,
        additions: 1,
        deletions: 0,
        changedFiles: 1,
        labels: [],
        webURL: nil
    )
}

func makeReview(_ verdict: ReviewVerdict, body: String = "") -> Review {
    Review(id: UUID().uuidString, author: nil, verdict: verdict, body: body, submittedAt: nil, isDismissed: false)
}
