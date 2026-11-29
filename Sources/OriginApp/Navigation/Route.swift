import Foundation
import OriginKit
import SwiftUI

/// Every pushed screen.
///
/// Values are IDs, so destinations load their own data.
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
        case .namespace(let slug):
            RepositoryListView(client: client, owner: slug)
        case .repository(let ref):
            RepositoryView(client: client, ref: ref)
        case .pullRequests(let ref):
            PullRequestListView(client: client, repo: ref)
        case .pullRequest(let ref, let number):
            PullRequestDetailView(client: client, repo: ref, number: number)
        case .changedFiles(let ref, let number):
            ChangedFilesView(client: client, repo: ref, number: number)
        case .fileDiff(let file):
            FileDiffView(file: file)
        case .branches(let ref):
            BranchListView(client: client, repo: ref)
        case .browse(let ref, let path, let gitRef):
            FileBrowserView(client: client, repo: ref, path: path, gitRef: gitRef)
        }
    }
}
