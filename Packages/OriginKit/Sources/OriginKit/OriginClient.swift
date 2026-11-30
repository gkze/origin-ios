import Foundation

/// The Origin operations the app's features use, in domain terms.
///
/// `LiveOriginClient` implements it over the generated REST client; feature
/// tests substitute fakes.
public protocol OriginClient: Sendable {
    func namespaces(pageToken: String?) async throws(OriginError) -> Page<OriginNamespace>
    func repositories(owner: String, pageToken: String?) async throws(OriginError) -> Page<Repository>
    func repository(_ repo: RepoRef) async throws(OriginError) -> Repository
    func branches(_ repo: RepoRef, pageToken: String?) async throws(OriginError) -> Page<Branch>

    func pullRequests(
        _ repo: RepoRef,
        filter: PullRequestListFilter,
        pageToken: String?
    ) async throws(OriginError) -> Page<PullRequest>
    func pullRequest(_ repo: RepoRef, number: Int) async throws(OriginError) -> PullRequest
    func changedFiles(_ repo: RepoRef, number: Int, pageToken: String?) async throws(OriginError) -> Page<ChangedFile>
    func reviews(_ repo: RepoRef, number: Int, pageToken: String?) async throws(OriginError) -> Page<Review>
    func submitReview(
        _ repo: RepoRef,
        number: Int,
        verdict: ReviewVerdict,
        body: String
    ) async throws(OriginError) -> Review
    func comments(_ repo: RepoRef, number: Int, pageToken: String?) async throws(OriginError) -> Page<ReviewComment>
    func addComment(_ repo: RepoRef, number: Int, body: String) async throws(OriginError) -> ReviewComment

    func checkRuns(_ repo: RepoRef, sha: String, pageToken: String?) async throws(OriginError) -> Page<CheckRun>

    /// File or directory at `path` (empty for the root) as of `gitRef`
    /// (`nil` for the default branch).
    func contents(_ repo: RepoRef, path: String, gitRef: String?) async throws(OriginError) -> RepoContent
}
