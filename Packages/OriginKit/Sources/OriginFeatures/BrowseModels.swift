public import Observation
public import OriginKit

/// Lists for the browse hierarchy: namespaces, then a namespace's repositories.
extension PagedList where Item == OriginNamespace {
    public static func namespaces(_ client: any OriginClient) -> PagedList<OriginNamespace> {
        PagedList { token throws(OriginError) in try await client.namespaces(pageToken: token) }
    }
}

extension PagedList where Item == Repository {
    public static func repositories(_ client: any OriginClient, owner: String) -> PagedList<Repository> {
        PagedList { token throws(OriginError) in try await client.repositories(owner: owner, pageToken: token) }
    }
}

extension PagedList where Item == Branch {
    public static func branches(_ client: any OriginClient, repo: RepoRef) -> PagedList<Branch> {
        PagedList { token throws(OriginError) in try await client.branches(repo, pageToken: token) }
    }
}

extension PagedList where Item == ChangedFile {
    public static func changedFiles(_ client: any OriginClient, repo: RepoRef, number: Int) -> PagedList<ChangedFile> {
        PagedList { token throws(OriginError) in try await client.changedFiles(repo, number: number, pageToken: token)
        }
    }
}

/// A repository's pull requests under the selected state filter.
@MainActor
@Observable
public final class PullRequestListModel {
    public private(set) var filter: PullRequestListFilter
    public private(set) var list: PagedList<PullRequest>
    private let client: any OriginClient
    private let repo: RepoRef

    public init(client: any OriginClient, repo: RepoRef, filter: PullRequestListFilter = .open) {
        self.client = client
        self.repo = repo
        self.filter = filter
        list = Self.makeList(client: client, repo: repo, filter: filter)
    }

    public func select(_ newFilter: PullRequestListFilter) async {
        guard newFilter != filter else { return }
        filter = newFilter
        list = Self.makeList(client: client, repo: repo, filter: newFilter)
        await list.refresh()
    }

    private static func makeList(
        client: any OriginClient,
        repo: RepoRef,
        filter: PullRequestListFilter
    ) -> PagedList<PullRequest> {
        PagedList { token throws(OriginError) in try await client.pullRequests(repo, filter: filter, pageToken: token)
        }
    }
}

/// A repository's metadata, which supplies the default branch for browsing.
@MainActor
@Observable
public final class RepositoryModel {
    public let ref: RepoRef
    public private(set) var repository = Loadable<Repository>.idle
    private let client: any OriginClient

    public init(client: any OriginClient, ref: RepoRef) {
        self.client = client
        self.ref = ref
    }

    public func load() async {
        if repository.value == nil { repository = .loading }
        do {
            repository = .loaded(try await client.repository(ref))
        } catch {
            repository = .failed(error)
        }
    }
}

/// One directory or file in a repository at a git ref.
@MainActor
@Observable
public final class FileBrowserModel {
    public let repo: RepoRef
    public let path: String
    /// Branch, tag, or commit SHA; `nil` means the default branch.
    public let gitRef: String?
    public private(set) var content = Loadable<RepoContent>.idle
    private let client: any OriginClient

    public init(client: any OriginClient, repo: RepoRef, path: String, gitRef: String?) {
        self.client = client
        self.repo = repo
        self.path = path
        self.gitRef = gitRef
    }

    public func load() async {
        if content.value == nil { content = .loading }
        do {
            content = .loaded(try await client.contents(repo, path: path, gitRef: gitRef))
        } catch {
            content = .failed(error)
        }
    }
}
