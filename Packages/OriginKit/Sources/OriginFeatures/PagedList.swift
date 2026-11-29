public import Observation
public import OriginKit

/// A token-paginated list: first page, refresh, and loading further pages as the user scrolls.
///
/// Only one page request runs at a time.
@MainActor
@Observable
public final class PagedList<Item: Identifiable & Sendable> {
    public enum Phase: Equatable, Sendable {
        case idle
        case loadingFirstPage
        case loaded
        case loadingNextPage
        /// The first page failed; `items` is empty.
        case failed(OriginError)
        /// A later page failed; earlier items stay visible.
        case nextPageFailed(OriginError)
    }

    public private(set) var items: [Item] = []
    public private(set) var phase = Phase.idle
    private var nextPageToken: String?
    private let fetch: @Sendable (String?) async throws(OriginError) -> Page<Item>

    public init(fetch: @escaping @Sendable (String?) async throws(OriginError) -> Page<Item>) {
        self.fetch = fetch
    }

    public var hasMore: Bool { nextPageToken != nil }

    /// Loads the first page, replacing any items, unless a request is running.
    public func refresh() async {
        guard phase != .loadingFirstPage, phase != .loadingNextPage else { return }
        phase = .loadingFirstPage
        do {
            let page = try await fetch(nil)
            items = page.items
            nextPageToken = page.nextPageToken
            phase = .loaded
        } catch {
            items = []
            nextPageToken = nil
            phase = .failed(error)
        }
    }

    /// Loads the next page when `item` is the last one shown.
    public func loadMore(after item: Item) async {
        guard item.id == items.last?.id else { return }
        await loadNextPage()
    }

    public func loadNextPage() async {
        guard let token = nextPageToken, phase == .loaded || isNextPageFailure else { return }
        phase = .loadingNextPage
        do {
            let page = try await fetch(token)
            items.append(contentsOf: page.items)
            nextPageToken = page.nextPageToken
            phase = .loaded
        } catch {
            phase = .nextPageFailed(error)
        }
    }

    private var isNextPageFailure: Bool {
        if case .nextPageFailed = phase { return true }
        return false
    }
}
