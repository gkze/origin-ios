public import Foundation

/// Owns the signed-in user's credentials: persistence, renewal, and sign-out.
///
/// Invariants:
/// - At most one renewal is in flight; concurrent callers share its result.
/// - A credential the auth host refuses is deleted, and the session reports
///   `signedOut`. A transient failure keeps the credential.
/// - A renewal that finishes after sign-out is discarded.
public actor AuthSession {
    public enum State: Sendable, Equatable {
        case signedOut, signedIn
    }

    /// Latest state, for one observer (the app's root model).
    nonisolated public let stateUpdates: AsyncStream<State>

    private let continuation: AsyncStream<State>.Continuation
    private let store: any CredentialStore
    private let authAPI: CursorAuthAPI
    private let now: @Sendable () -> Date
    private var credentials: Credentials?
    private var renewal: Task<Credentials, any Error>?

    public init(store: any CredentialStore, authAPI: CursorAuthAPI, now: @escaping @Sendable () -> Date = { Date() }) {
        (stateUpdates, continuation) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
        self.store = store
        self.authAPI = authAPI
        self.now = now
    }

    public var state: State { credentials == nil ? .signedOut : .signedIn }

    /// Loads stored credentials, if any.
    @discardableResult
    public func restore() throws(AuthError) -> State {
        credentials = try store.load()
        publish()
        return state
    }

    public func signIn(apiKey: String) async throws {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw AuthError.invalidAPIKey }
        let tokens: TokenPair
        do {
            tokens = try await authAPI.exchangeAPIKey(key)
        } catch CursorAuthAPI.Failure.rejected {
            throw AuthError.invalidAPIKey
        }
        try adopt(Credentials(accessToken: AccessToken(tokens.accessToken), grant: .apiKey(key)))
    }

    public func signIn(browserTokens tokens: TokenPair) throws(AuthError) {
        try adopt(
            Credentials(
                accessToken: AccessToken(tokens.accessToken),
                grant: .browserLogin(refreshToken: tokens.refreshToken)
            )
        )
    }

    public func signOut() throws(AuthError) {
        renewal?.cancel()
        renewal = nil
        credentials = nil
        publish()
        try store.delete()
    }

    /// A token for the next request, renewed first if it is about to expire.
    public func accessToken() async throws -> String {
        guard let current = credentials else { throw AuthError.signedOut }
        guard current.accessToken.needsRefresh(at: now()) else { return current.accessToken.rawValue }
        return try await renew(from: current).accessToken.rawValue
    }

    /// Called after Origin rejects `rejected`.
    ///
    /// Renews unless another caller already replaced that token.
    public func renewAccessToken(rejected: String) async throws -> String {
        guard let current = credentials else { throw AuthError.signedOut }
        guard current.accessToken.rawValue == rejected else { return current.accessToken.rawValue }
        return try await renew(from: current).accessToken.rawValue
    }

    /// The signed-in account's email, for display.
    public func accountEmail() async throws -> String? {
        try await authAPI.accountEmail(accessToken: accessToken())
    }

    private func renew(from current: Credentials) async throws -> Credentials {
        if let renewal { return try await renewal.value }
        let task = Task { try await performRenewal(from: current) }
        renewal = task
        defer { renewal = nil }
        return try await task.value
    }

    private func performRenewal(from current: Credentials) async throws -> Credentials {
        let tokens: TokenPair
        do {
            switch current.grant {
            case .browserLogin(let refreshToken):
                tokens = try await authAPI.refresh(refreshToken: refreshToken)
            case .apiKey(let key):
                tokens = try await authAPI.exchangeAPIKey(key)
            }
        } catch CursorAuthAPI.Failure.rejected {
            expire()
            throw AuthError.sessionExpired
        } catch let CursorAuthAPI.Failure.unexpectedStatus(status) {
            throw AuthError.refreshUnavailable(status: status)
        }
        guard credentials == current else { throw AuthError.signedOut }

        let grant: Grant =
            switch current.grant {
            case .browserLogin: .browserLogin(refreshToken: tokens.refreshToken)
            case .apiKey: current.grant
            }
        let renewed = Credentials(accessToken: AccessToken(tokens.accessToken), grant: grant)
        try adopt(renewed)
        return renewed
    }

    private func adopt(_ new: Credentials) throws(AuthError) {
        try store.save(new)
        credentials = new
        publish()
    }

    /// Drops refused credentials.
    ///
    /// If deleting the stored copy fails, the next launch restores it and its first renewal is
    /// refused again, so the refusal stays the error that callers see.
    private func expire() {
        credentials = nil
        publish()
        try? store.delete()
    }

    private func publish() {
        continuation.yield(state)
    }
}
