import Foundation
import OriginAPI

// Translation from generated wire types (every proto3 field optional) to
// domain types. Policy: a missing identity field (slug, name, number, id,
// path) makes the response unusable and throws `malformedResponse`; missing
// descriptive fields degrade to empty or `nil`.

typealias Schemas = Components.Schemas

private func required<T>(_ value: T?, _ field: String) throws(OriginError) -> T {
    guard let value else { throw .malformedResponse("missing \(field)") }
    return value
}

private func nonEmpty(_ value: String?) -> String? {
    guard let value, !value.isEmpty else { return nil }
    return value
}

extension Page {
    init<Wire>(
        _ wire: [Wire],
        next: String?,
        transform: (Wire) throws(OriginError) -> Item
    ) throws(OriginError) {
        var items: [Item] = []
        for element in wire { items.append(try transform(element)) }
        self.init(items: items, nextPageToken: nonEmpty(next))
    }
}

extension OriginNamespace {
    init(_ wire: Schemas.NamespaceListing) throws(OriginError) {
        let owner = try required(wire.namespace, "namespace")
        let kind: Kind =
            switch owner._type {
            case .team: .team
            case .user: .user
            case nil: .unknown
            }
        self.init(slug: try required(nonEmpty(owner.slug), "namespace.slug"), kind: kind)
    }
}

extension Repository {
    init(_ wire: Schemas.Repo) throws(OriginError) {
        let owner = try required(nonEmpty(wire.owner?.value1.slug), "repo.owner.slug")
        let visibility: Visibility =
            switch wire.visibility {
            case ._private: .private
            case ._internal: .internal
            case nil: .unspecified
            }
        self.init(
            ref: RepoRef(owner: owner, name: try required(nonEmpty(wire.name), "repo.name")),
            defaultBranch: nonEmpty(wire.defaultBranch),
            visibility: visibility,
            updatedAt: wire.pushedAt ?? wire.updatedAt,
            isMirror: wire.mirror != nil,
            webURL: nonEmpty(wire.webUrl).flatMap(URL.init(string:))
        )
    }
}

extension Branch {
    init(_ wire: Schemas.Branch) throws(OriginError) {
        self.init(name: try required(nonEmpty(wire.name), "branch.name"), headSHA: wire.commit?.value1.sha)
    }
}

extension OriginActor {
    init?(_ wire: Schemas.OriginActor?) {
        guard let wire else { return nil }
        if let user = wire.user {
            self.init(kind: .user, displayName: nonEmpty(user.displayName) ?? nonEmpty(user.handle) ?? user.email)
        } else if let app = wire.app {
            self.init(kind: .app, displayName: nonEmpty(app.displayName) ?? "App")
        } else if let account = wire.serviceAccount {
            self.init(kind: .serviceAccount, displayName: nonEmpty(account.displayName) ?? "Service account")
        } else {
            return nil
        }
    }
}

extension PullRequestState {
    init(state: String?, draft: Bool, merged: Bool) {
        if merged {
            self = .merged
        } else if state == "closed" {
            self = .closed
        } else if draft {
            self = .draft
        } else {
            self = .open
        }
    }
}

extension PullRequest {
    init(_ wire: Schemas.PullRequest, repo: RepoRef) throws(OriginError) {
        let rawNumber = try required(wire.number, "pullRequest.number")
        guard let number = Int(rawNumber) else { throw .malformedResponse("pullRequest.number '\(rawNumber)'") }
        self.init(
            repo: repo,
            number: number,
            title: wire.title ?? "",
            body: wire.body ?? "",
            state: PullRequestState(state: wire.state, draft: wire.draft ?? false, merged: wire.merged ?? false),
            author: OriginActor(wire.author?.value1),
            headRef: nonEmpty(wire.head?.value1.ref),
            headSHA: nonEmpty(wire.head?.value1.sha),
            baseRef: nonEmpty(wire.base?.value1.ref),
            createdAt: wire.createdAt,
            updatedAt: wire.updatedAt,
            additions: Int(wire.additions ?? 0),
            deletions: Int(wire.deletions ?? 0),
            changedFiles: Int(wire.changedFiles ?? 0),
            labels: (wire.labels ?? []).compactMap { nonEmpty($0.name) },
            webURL: nonEmpty(wire.webUrl).flatMap(URL.init(string:))
        )
    }
}

extension ChangedFile {
    init(_ wire: Schemas.PullRequestFile) throws(OriginError) {
        let status: Status =
            switch wire.status {
            case "added": .added
            case "removed": .removed
            case "modified": .modified
            case "renamed": .renamed
            case "copied": .copied
            case let other: .other(other ?? "")
            }
        self.init(
            path: try required(nonEmpty(wire.filename), "file.filename"),
            previousPath: nonEmpty(wire.previousFilename),
            status: status,
            additions: Int(wire.additions ?? 0),
            deletions: Int(wire.deletions ?? 0),
            patch: nonEmpty(wire.patch)
        )
    }
}

extension ReviewVerdict {
    init(_ wire: Schemas.PullRequestReview.VerdictPayload) {
        switch wire {
        case .approve: self = .approve
        case .requestChanges: self = .requestChanges
        case .comment: self = .comment
        }
    }
}

extension Review {
    init(_ wire: Schemas.PullRequestReview) throws(OriginError) {
        self.init(
            id: try required(nonEmpty(wire.id), "review.id"),
            author: OriginActor(wire.author?.value1),
            verdict: wire.verdict.map(ReviewVerdict.init),
            body: wire.body ?? "",
            submittedAt: wire.submittedAt,
            isDismissed: wire.dismissal != nil
        )
    }
}

extension ReviewComment {
    init(_ wire: Schemas.PullRequestComment) throws(OriginError) {
        let thread = wire.thread?.value1
        let line = thread?.endLine.flatMap { $0 > 0 ? $0 : nil } ?? thread?.startLine.flatMap { $0 > 0 ? $0 : nil }
        self.init(
            id: try required(nonEmpty(wire.id), "comment.id"),
            threadID: nonEmpty(thread?.id),
            author: OriginActor(wire.author),
            body: wire.body ?? "",
            createdAt: wire.createdAt,
            path: nonEmpty(thread?.path),
            line: line
        )
    }
}

extension CheckOutcome {
    init(status: Schemas.CheckRun.StatusPayload?, conclusion: Schemas.CheckRun.ConclusionPayload?) {
        switch (status, conclusion) {
        case (.failing, _):
            self = .failure
        case (.completed, .success):
            self = .success
        case (.completed, .failure), (.completed, .timedOut), (.completed, .actionRequired):
            self = .failure
        case (.completed, .neutral), (.completed, .skipped), (.completed, .cancelled), (.completed, .stale),
            (.completed, nil):
            self = .neutral
        case (.queued, _), (.inProgress, _), (.rerequested, _), (nil, _):
            self = .pending
        }
    }
}

extension CheckRun {
    init(_ wire: Schemas.CheckRun) throws(OriginError) {
        let output = wire.output?.value1
        self.init(
            id: try required(nonEmpty(wire.id), "checkRun.id"),
            name: nonEmpty(wire.name) ?? nonEmpty(wire.key) ?? "Check",
            outcome: CheckOutcome(status: wire.status, conclusion: wire.conclusion),
            summary: nonEmpty(output?.title) ?? nonEmpty(output?.summary),
            detailsURL: nonEmpty(wire.detailsUrl).flatMap(URL.init(string:)),
            completedAt: wire.completedAt
        )
    }
}

extension RepoEntry {
    init(_ wire: Schemas.Content) throws(OriginError) {
        let path = try required(nonEmpty(wire.path), "content.path")
        let kind: Kind =
            switch wire._type {
            case "file": .file
            case "dir": .directory
            case let other: .other(other ?? "")
            }
        self.init(name: nonEmpty(wire.name) ?? path, path: path, kind: kind)
    }
}

extension RepoContent {
    init(_ wire: Schemas.Content, requestedPath: String) throws(OriginError) {
        switch wire._type {
        case "dir":
            var entries: [RepoEntry] = []
            for entry in wire.entries ?? [] { entries.append(try RepoEntry(entry)) }
            self = .directory(entries.sorted(by: RepoEntry.browseOrder))
        case "file":
            let path = nonEmpty(wire.path) ?? requestedPath
            guard wire.encoding == nil || wire.encoding == "base64" else {
                throw .malformedResponse("unsupported content encoding '\(wire.encoding ?? "")'")
            }
            guard let data = Data(base64Encoded: wire.content ?? "", options: .ignoreUnknownCharacters) else {
                throw .malformedResponse("content is not valid base64")
            }
            self = .file(RepoFile(name: nonEmpty(wire.name) ?? path, path: path, data: data))
        case let other:
            throw .malformedResponse("unsupported content type '\(other ?? "")'")
        }
    }
}

extension RepoEntry {
    /// Directories first, then case-insensitive name order, like the web browser.
    static func browseOrder(_ lhs: Self, _ rhs: Self) -> Bool {
        let lhsIsDirectory = lhs.kind == .directory
        let rhsIsDirectory = rhs.kind == .directory
        if lhsIsDirectory != rhsIsDirectory { return lhsIsDirectory }
        return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
    }
}
