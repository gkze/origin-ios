public import Foundation

/// A repository's identity: `cursor.com/codebase/<owner>/<name>`.
public struct RepoRef: Hashable, Sendable, Codable {
    public let owner: String
    public let name: String

    public init(owner: String, name: String) {
        self.owner = owner
        self.name = name
    }

    public var fullName: String { "\(owner)/\(name)" }
}

public struct Page<Item: Sendable>: Sendable {
    public let items: [Item]
    /// `nil` when this is the last page.
    public let nextPageToken: String?

    public init(items: [Item], nextPageToken: String?) {
        self.items = items
        self.nextPageToken = nextPageToken
    }
}

extension Page: Equatable where Item: Equatable {}

public struct OriginNamespace: Identifiable, Hashable, Sendable {
    public enum Kind: Hashable, Sendable { case user, team, unknown }

    public let slug: String
    public let kind: Kind
    public var id: String { slug }

    public init(slug: String, kind: Kind) {
        self.slug = slug
        self.kind = kind
    }
}

public struct Repository: Identifiable, Hashable, Sendable {
    public enum Visibility: Hashable, Sendable { case `private`, `internal`, unspecified }

    public let ref: RepoRef
    public let defaultBranch: String?
    public let visibility: Visibility
    public let updatedAt: Date?
    public let isMirror: Bool
    public let webURL: URL?
    public var id: RepoRef { ref }

    public init(
        ref: RepoRef,
        defaultBranch: String?,
        visibility: Visibility,
        updatedAt: Date?,
        isMirror: Bool,
        webURL: URL?
    ) {
        self.ref = ref
        self.defaultBranch = defaultBranch
        self.visibility = visibility
        self.updatedAt = updatedAt
        self.isMirror = isMirror
        self.webURL = webURL
    }
}

public struct Branch: Identifiable, Hashable, Sendable {
    public let name: String
    public let headSHA: String?
    public var id: String { name }

    public init(name: String, headSHA: String?) {
        self.name = name
        self.headSHA = headSHA
    }
}

/// Who performed an action.
///
/// Origin actors are users, apps, or service accounts.
public struct OriginActor: Hashable, Sendable {
    public enum Kind: Hashable, Sendable { case user, app, serviceAccount, unknown }

    public let kind: Kind
    public let displayName: String

    public init(kind: Kind, displayName: String) {
        self.kind = kind
        self.displayName = displayName
    }
}

/// Filters accepted by List Pull Requests' `state` parameter.
public enum PullRequestListFilter: String, CaseIterable, Hashable, Sendable {
    case open, closed, merged, all
}

/// A pull request's lifecycle, derived from Origin's `state`, `draft`, and
/// `merged` fields: Origin reports drafts as open and merges as closed.
public enum PullRequestState: Hashable, Sendable {
    case draft, open, merged, closed
}

public struct PullRequest: Identifiable, Hashable, Sendable {
    public let repo: RepoRef
    public let number: Int
    public let title: String
    public let body: String
    public let state: PullRequestState
    public let author: OriginActor?
    public let headRef: String?
    public let headSHA: String?
    public let baseRef: String?
    public let createdAt: Date?
    public let updatedAt: Date?
    public let additions: Int
    public let deletions: Int
    public let changedFiles: Int
    public let labels: [String]
    public let webURL: URL?
    public var id: Int { number }

    public init(
        repo: RepoRef,
        number: Int,
        title: String,
        body: String,
        state: PullRequestState,
        author: OriginActor?,
        headRef: String?,
        headSHA: String?,
        baseRef: String?,
        createdAt: Date?,
        updatedAt: Date?,
        additions: Int,
        deletions: Int,
        changedFiles: Int,
        labels: [String],
        webURL: URL?
    ) {
        self.repo = repo
        self.number = number
        self.title = title
        self.body = body
        self.state = state
        self.author = author
        self.headRef = headRef
        self.headSHA = headSHA
        self.baseRef = baseRef
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.additions = additions
        self.deletions = deletions
        self.changedFiles = changedFiles
        self.labels = labels
        self.webURL = webURL
    }
}

public struct ChangedFile: Identifiable, Hashable, Sendable {
    public enum Status: Hashable, Sendable {
        case added, removed, modified, renamed, copied
        case other(String)
    }

    public let path: String
    public let previousPath: String?
    public let status: Status
    public let additions: Int
    public let deletions: Int
    /// Unified-diff hunks for this file.
    ///
    /// `nil` for binary or oversized diffs.
    public let patch: String?
    public var id: String { path }

    public init(
        path: String,
        previousPath: String?,
        status: Status,
        additions: Int,
        deletions: Int,
        patch: String?
    ) {
        self.path = path
        self.previousPath = previousPath
        self.status = status
        self.additions = additions
        self.deletions = deletions
        self.patch = patch
    }
}

public enum ReviewVerdict: Hashable, Sendable, CaseIterable {
    case approve, requestChanges, comment
}

public struct Review: Identifiable, Hashable, Sendable {
    public let id: String
    public let author: OriginActor?
    public let verdict: ReviewVerdict?
    public let body: String
    public let submittedAt: Date?
    public let isDismissed: Bool

    public init(
        id: String,
        author: OriginActor?,
        verdict: ReviewVerdict?,
        body: String,
        submittedAt: Date?,
        isDismissed: Bool
    ) {
        self.id = id
        self.author = author
        self.verdict = verdict
        self.body = body
        self.submittedAt = submittedAt
        self.isDismissed = isDismissed
    }
}

public struct ReviewComment: Identifiable, Hashable, Sendable {
    public let id: String
    public let threadID: String?
    public let author: OriginActor?
    public let body: String
    public let createdAt: Date?
    /// File the thread is anchored to; `nil` for general discussion.
    public let path: String?
    public let line: Int?

    public init(
        id: String,
        threadID: String?,
        author: OriginActor?,
        body: String,
        createdAt: Date?,
        path: String?,
        line: Int?
    ) {
        self.id = id
        self.threadID = threadID
        self.author = author
        self.body = body
        self.createdAt = createdAt
        self.path = path
        self.line = line
    }
}

/// The outcome of one check run, collapsed to what a reviewer acts on.
public enum CheckOutcome: Hashable, Sendable {
    case pending, success, neutral, failure
}

public struct CheckRun: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let outcome: CheckOutcome
    public let summary: String?
    public let detailsURL: URL?
    public let completedAt: Date?

    public init(
        id: String,
        name: String,
        outcome: CheckOutcome,
        summary: String?,
        detailsURL: URL?,
        completedAt: Date?
    ) {
        self.id = id
        self.name = name
        self.outcome = outcome
        self.summary = summary
        self.detailsURL = detailsURL
        self.completedAt = completedAt
    }
}

public struct CheckSummary: Hashable, Sendable {
    public enum Overall: Hashable, Sendable { case noChecks, pending, success, failure }

    public let total: Int
    public let succeeded: Int
    public let failed: Int
    public let pending: Int

    public init(_ runs: [CheckRun]) {
        total = runs.count
        succeeded = runs.count { $0.outcome == .success }
        failed = runs.count { $0.outcome == .failure }
        pending = runs.count { $0.outcome == .pending }
    }

    /// Any failure fails the commit; otherwise anything unfinished keeps it pending.
    public var overall: Overall {
        if total == 0 { return .noChecks }
        if failed > 0 { return .failure }
        if pending > 0 { return .pending }
        return .success
    }
}

public struct RepoEntry: Identifiable, Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        case file, directory
        case other(String)
    }

    public let name: String
    public let path: String
    public let kind: Kind
    public var id: String { path }

    public init(name: String, path: String, kind: Kind) {
        self.name = name
        self.path = path
        self.kind = kind
    }
}

public struct RepoFile: Hashable, Sendable {
    public let name: String
    public let path: String
    public let data: Data

    public init(name: String, path: String, data: Data) {
        self.name = name
        self.path = path
        self.data = data
    }

    /// The file as text, or `nil` when it isn't valid UTF-8 or contains NUL bytes.
    public var text: String? {
        guard !data.contains(0) else { return nil }
        return String(data: data, encoding: .utf8)
    }
}

public enum RepoContent: Hashable, Sendable {
    case directory([RepoEntry])
    case file(RepoFile)
}
