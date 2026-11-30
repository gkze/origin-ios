public import Foundation
public import OpenAPIRuntime
public import OriginAPI

/// `OriginClient` over the generated Origin REST client.
///
/// Non-2xx responses never reach the per-operation code: `StatusErrorMiddleware`
/// turns them into `OriginError`, so each operation only unwraps `.ok`.
public struct LiveOriginClient: OriginClient {
    private let api: any APIProtocol

    public init(api: any APIProtocol) {
        self.api = api
    }

    /// The production wiring: error mapping outermost so the bearer middleware
    /// still sees a raw 401 and can refresh and retry once.
    public init(
        transport: any ClientTransport,
        session: AuthSession,
        serverURL: URL = OriginEndpoints.production.apiServer
    ) {
        self.init(
            api: Client(
                serverURL: serverURL,
                configuration: Configuration(dateTranscoder: ProtobufTimestampTranscoder()),
                transport: transport,
                middlewares: [StatusErrorMiddleware(), BearerAuthMiddleware(session: session)]
            )
        )
    }

    private func perform<T>(_ operation: () async throws -> T) async throws(OriginError) -> T {
        do {
            return try await operation()
        } catch {
            throw OriginError(error)
        }
    }

    public func namespaces(pageToken: String?) async throws(OriginError) -> Page<OriginNamespace> {
        let body = try await perform {
            try await api.originServiceListNamespaces(query: .init(pageToken: pageToken)).ok.body.json
        }
        return try Page(body.namespaces ?? [], next: body.nextPageToken, transform: OriginNamespace.init)
    }

    public func repositories(owner: String, pageToken: String?) async throws(OriginError) -> Page<Repository> {
        let body = try await perform {
            try await api.originServiceListRepos(path: .init(ownerSlug: owner), query: .init(pageToken: pageToken))
                .ok.body.json
        }
        return try Page(body.repositories ?? [], next: body.nextPageToken, transform: Repository.init)
    }

    public func repository(_ repo: RepoRef) async throws(OriginError) -> Repository {
        let body = try await perform {
            try await api.originServiceGetRepo(path: .init(ownerSlug: repo.owner, repoName: repo.name)).ok.body.json
        }
        return try Repository(body)
    }

    public func branches(_ repo: RepoRef, pageToken: String?) async throws(OriginError) -> Page<Branch> {
        let body = try await perform {
            try await api.originServiceListBranches(
                path: .init(ownerSlug: repo.owner, repoName: repo.name),
                query: .init(pageToken: pageToken)
            ).ok.body.json
        }
        return try Page(body.branches ?? [], next: body.nextPageToken, transform: Branch.init)
    }

    public func pullRequests(
        _ repo: RepoRef,
        filter: PullRequestListFilter,
        pageToken: String?
    ) async throws(OriginError) -> Page<PullRequest> {
        let body = try await perform {
            try await api.originServiceListPullRequests(
                path: .init(ownerSlug: repo.owner, repoName: repo.name),
                query: .init(
                    state: filter.rawValue,
                    pageToken: pageToken,
                    direction: "desc",
                    sortBy: "updated"
                )
            ).ok.body.json
        }
        return try Page(body.pullRequests ?? [], next: body.nextPageToken) { wire throws(OriginError) in
            try PullRequest(wire, repo: repo)
        }
    }

    public func pullRequest(_ repo: RepoRef, number: Int) async throws(OriginError) -> PullRequest {
        let body = try await perform {
            try await api.originServiceGetPullRequest(
                path: .init(ownerSlug: repo.owner, repoName: repo.name, pullNumber: String(number))
            ).ok.body.json
        }
        return try PullRequest(body, repo: repo)
    }

    public func changedFiles(
        _ repo: RepoRef,
        number: Int,
        pageToken: String?
    ) async throws(OriginError) -> Page<ChangedFile> {
        let body = try await perform {
            try await api.originServiceListPullRequestFiles(
                path: .init(ownerSlug: repo.owner, repoName: repo.name, pullNumber: String(number)),
                query: .init(pageToken: pageToken)
            ).ok.body.json
        }
        return try Page(body.files ?? [], next: body.nextPageToken, transform: ChangedFile.init)
    }

    public func reviews(_ repo: RepoRef, number: Int, pageToken: String?) async throws(OriginError) -> Page<Review> {
        let body = try await perform {
            try await api.originServiceListPullRequestReviews(
                path: .init(ownerSlug: repo.owner, repoName: repo.name, pullNumber: String(number)),
                query: .init(pageToken: pageToken)
            ).ok.body.json
        }
        return try Page(body.reviews ?? [], next: body.nextPageToken, transform: Review.init)
    }

    public func submitReview(
        _ repo: RepoRef,
        number: Int,
        verdict: ReviewVerdict,
        body reviewBody: String
    ) async throws(OriginError) -> Review {
        let wireVerdict: Operations.OriginServiceCreatePullRequestReview.Input.Body.JsonPayload.VerdictPayload =
            switch verdict {
            case .approve: .approve
            case .requestChanges: .requestChanges
            case .comment: .comment
            }
        let body = try await perform {
            try await api.originServiceCreatePullRequestReview(
                path: .init(ownerSlug: repo.owner, repoName: repo.name, pullNumber: String(number)),
                body: .json(.init(verdict: wireVerdict, body: reviewBody))
            ).ok.body.json
        }
        return try Review(body)
    }

    public func comments(
        _ repo: RepoRef,
        number: Int,
        pageToken: String?
    ) async throws(OriginError) -> Page<ReviewComment> {
        let body = try await perform {
            try await api.originServiceListPullRequestComments(
                path: .init(ownerSlug: repo.owner, repoName: repo.name, pullNumber: String(number)),
                query: .init(pageToken: pageToken)
            ).ok.body.json
        }
        return try Page(body.comments ?? [], next: body.nextPageToken, transform: ReviewComment.init)
    }

    public func addComment(_ repo: RepoRef, number: Int, body commentBody: String) async throws(OriginError)
        -> ReviewComment
    {
        let body = try await perform {
            try await api.originServiceCreatePullRequestComment(
                path: .init(ownerSlug: repo.owner, repoName: repo.name, pullNumber: String(number)),
                body: .json(.init(body: commentBody))
            ).ok.body.json
        }
        return try ReviewComment(body)
    }

    public func checkRuns(_ repo: RepoRef, sha: String, pageToken: String?) async throws(OriginError) -> Page<CheckRun>
    {
        let body = try await perform {
            try await api.originServiceListCheckRunsForCommit(
                path: .init(ownerSlug: repo.owner, repoName: repo.name, sha: sha),
                query: .init(pageToken: pageToken)
            ).ok.body.json
        }
        return try Page(body.checkRuns ?? [], next: body.nextPageToken, transform: CheckRun.init)
    }

    public func contents(_ repo: RepoRef, path: String, gitRef: String?) async throws(OriginError) -> RepoContent {
        let body = try await perform {
            try await api.originServiceGetContents(
                path: .init(ownerSlug: repo.owner, repoName: repo.name),
                query: .init(path: path.isEmpty ? nil : path, ref: gitRef)
            ).ok.body.json
        }
        return try RepoContent(body, requestedPath: path)
    }
}
