import Foundation
import OriginFeatures
import OriginKit
import SwiftUI

struct ErrorStateView: View {
    let error: OriginError
    let retry: () async -> Void

    var body: some View {
        ContentUnavailableView {
            Label("Couldn't Load", systemImage: "exclamationmark.triangle")
        } description: {
            Text(error.localizedDescription)
        } actions: {
            Button("Try Again") { Task { await retry() } }
                .buttonStyle(.borderedProminent)
        }
    }
}

/// Spinner, error with retry, or content for one `Loadable`.
struct LoadableView<Value: Sendable, Content: View>: View {
    let state: Loadable<Value>
    let reload: () async -> Void
    @ViewBuilder let content: (Value) -> Content

    var body: some View {
        switch state {
        case .idle, .loading:
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let error):
            ErrorStateView(error: error, retry: reload)
        case .loaded(let value):
            content(value)
        }
    }
}

/// A token-paginated list with pull-to-refresh, empty and error states, and
/// automatic loading of the next page at the end.
struct PagedListView<Item: Identifiable & Sendable, Row: View>: View {
    let list: PagedList<Item>
    let emptyTitle: String
    let emptySystemImage: String
    let emptyDescription: String
    @ViewBuilder let row: (Item) -> Row

    var body: some View {
        Group {
            if list.items.isEmpty {
                switch list.phase {
                case .idle, .loadingFirstPage:
                    ProgressView()
                case .failed(let error):
                    ErrorStateView(error: error) { await list.refresh() }
                case .loaded, .loadingNextPage, .nextPageFailed:
                    ContentUnavailableView(
                        emptyTitle,
                        systemImage: emptySystemImage,
                        description: Text(emptyDescription)
                    )
                }
            } else {
                List {
                    ForEach(list.items) { item in
                        row(item)
                            .task { await list.loadMore(after: item) }
                    }
                    footer
                }
            }
        }
        .refreshable { await list.refresh() }
        .task {
            if list.phase == .idle { await list.refresh() }
        }
    }

    @ViewBuilder private var footer: some View {
        switch list.phase {
        case .loadingNextPage:
            ProgressView().frame(maxWidth: .infinity)
        case .nextPageFailed(let error):
            VStack(alignment: .leading, spacing: 8) {
                Text(error.localizedDescription).font(.footnote).foregroundStyle(.secondary)
                Button("Load More") { Task { await list.loadNextPage() } }
            }
        case .idle, .loadingFirstPage, .loaded, .failed:
            EmptyView()
        }
    }
}

extension PullRequestState {
    var title: String {
        switch self {
        case .draft: "Draft"
        case .open: "Open"
        case .merged: "Merged"
        case .closed: "Closed"
        }
    }

    var systemImage: String {
        switch self {
        case .draft: "circle.dashed"
        case .open: "arrow.triangle.pull"
        case .merged: "arrow.triangle.merge"
        case .closed: "xmark.circle"
        }
    }

    var tint: Color {
        switch self {
        case .draft: .secondary
        case .open: .green
        case .merged: .purple
        case .closed: .red
        }
    }
}

struct StateBadge: View {
    let state: PullRequestState

    var body: some View {
        Label(state.title, systemImage: state.systemImage)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .foregroundStyle(state.tint)
            .background(state.tint.opacity(0.12), in: Capsule())
    }
}

extension CheckOutcome {
    var title: String {
        switch self {
        case .pending: "Pending"
        case .success: "Passed"
        case .neutral: "Neutral"
        case .failure: "Failed"
        }
    }

    var systemImage: String {
        switch self {
        case .pending: "clock"
        case .success: "checkmark.circle.fill"
        case .neutral: "minus.circle"
        case .failure: "xmark.circle.fill"
        }
    }

    var tint: Color {
        switch self {
        case .pending: .orange
        case .success: .green
        case .neutral: .secondary
        case .failure: .red
        }
    }
}

extension OriginActor {
    var systemImage: String {
        switch kind {
        case .user: "person.circle"
        case .app: "app.badge"
        case .serviceAccount: "gearshape.circle"
        case .unknown: "questionmark.circle"
        }
    }
}
