import Foundation
import OriginKit
import SwiftUI

/// Every pushed screen. Values are IDs, so destinations load their own data.
enum Route: Hashable {
    case namespace(String)
    case repository(RepoRef)
    case pullRequests(RepoRef)
    case pullRequest(RepoRef, number: Int)
    case changedFiles(RepoRef, number: Int)
    case fileDiff(ChangedFile)
    case branches(RepoRef)
    case browse(RepoRef, path: String, gitRef: String?)

    @ViewBuilder
    func destination(client: any OriginClient) -> some View {
        switch self {
        case let .namespace(slug):
            RepositoryListView(client: client, owner: slug)
        case let .repository(ref):
            RepositoryView(client: client, ref: ref)
        case let .pullRequests(ref):
            PullRequestListView(client: client, repo: ref)
        case let .pullRequest(ref, number):
            PullRequestDetailView(client: client, repo: ref, number: number)
        case let .changedFiles(ref, number):
            ChangedFilesView(client: client, repo: ref, number: number)
        case let .fileDiff(file):
            FileDiffView(file: file)
        case let .branches(ref):
            BranchListView(client: client, repo: ref)
        case let .browse(ref, path, gitRef):
            FileBrowserView(client: client, repo: ref, path: path, gitRef: gitRef)
        }
    }
}
