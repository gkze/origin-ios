import Foundation
public import Observation
public import OriginKit

/// One pull request: its header, CI checks on the head commit, reviews,
/// comments, and the reviewer's actions (approve, request changes, comment).
@MainActor
@Observable
public final class PullRequestDetailModel {
    public enum Action: Equatable, Sendable {
        case idle
        case submitting
        case failed(OriginError)
    }

    public enum ValidationError: Error, Equatable, Sendable {
        /// Requesting changes or leaving a comment review needs text.
        case bodyRequired
    }

    public struct Checks: Equatable, Sendable {
        public let runs: [CheckRun]
        /// More check runs exist than the first page returned.
        public let isPartial: Bool

        public init(runs: [CheckRun], isPartial: Bool) {
            self.runs = runs
            self.isPartial = isPartial
        }

        public var summary: CheckSummary { CheckSummary(runs) }
    }

    public let repo: RepoRef
    public let number: Int
    public private(set) var pullRequest = Loadable<PullRequest>.idle
    public private(set) var checks = Loadable<Checks>.idle
    public private(set) var reviews = Loadable<[Review]>.idle
    public private(set) var comments = Loadable<[ReviewComment]>.idle
    public private(set) var action = Action.idle

    private let client: any OriginClient

    public init(client: any OriginClient, repo: RepoRef, number: Int) {
        self.client = client
        self.repo = repo
        self.number = number
    }

    public func makeFilesList() -> PagedList<ChangedFile> {
        PagedList { [client, repo, number] (token) throws(OriginError) in
            try await client.changedFiles(repo, number: number, pageToken: token)
        }
    }

    /// Loads the pull request, then its checks, reviews, and comments
    /// concurrently. A failing section does not fail the others.
    public func load() async {
        if pullRequest.value == nil { pullRequest = .loading }
        let pull: PullRequest
        do {
            pull = try await client.pullRequest(repo, number: number)
            pullRequest = .loaded(pull)
        } catch {
            pullRequest = .failed(error)
            return
        }

        async let checksResult = loadChecks(headSHA: pull.headSHA)
        async let reviewsResult = Self.capture { [client, repo, number] () throws(OriginError) in
            try await client.reviews(repo, number: number, pageToken: nil).items
        }
        async let commentsResult = Self.capture { [client, repo, number] () throws(OriginError) in
            try await client.comments(repo, number: number, pageToken: nil).items
        }
        checks = await checksResult
        reviews = await reviewsResult
        comments = await commentsResult
    }

    public func submitReview(verdict: ReviewVerdict, body: String) async throws(ValidationError) {
        let text = body.trimmingCharacters(in: .whitespacesAndNewlines)
        if verdict != .approve, text.isEmpty { throw .bodyRequired }
        await perform { [client, repo, number] () throws(OriginError) in
            _ = try await client.submitReview(repo, number: number, verdict: verdict, body: text)
        }
    }

    public func addComment(_ body: String) async throws(ValidationError) {
        let text = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw .bodyRequired }
        await perform { [client, repo, number] () throws(OriginError) in
            _ = try await client.addComment(repo, number: number, body: text)
        }
    }

    public func dismissActionError() {
        if case .failed = action { action = .idle }
    }

    private func perform(_ mutation: @Sendable () async throws(OriginError) -> Void) async {
        guard action != .submitting else { return }
        action = .submitting
        do {
            try await mutation()
            action = .idle
            await load()
        } catch {
            action = .failed(error)
        }
    }

    private func loadChecks(headSHA: String?) async -> Loadable<Checks> {
        guard let headSHA else {
            return .loaded(Checks(runs: [], isPartial: false))
        }
        return await Self.capture { [client, repo] () throws(OriginError) in
            let page = try await client.checkRuns(repo, sha: headSHA, pageToken: nil)
            return Checks(runs: page.items, isPartial: page.nextPageToken != nil)
        }
    }

    private static func capture<Value>(
        _ load: @Sendable () async throws(OriginError) -> Value
    ) async -> Loadable<Value> {
        do {
            return .loaded(try await load())
        } catch {
            return .failed(error)
        }
    }
}
