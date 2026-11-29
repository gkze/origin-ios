public import Foundation
public import Observation
public import OriginKit

/// Both ways to sign in: Cursor's browser sign-in, or a personal user API key.
///
/// Success is observed through the session, which moves the app to `signedIn`.
@MainActor
@Observable
public final class SignInModel {
    public enum Status: Equatable, Sendable {
        case idle
        case exchangingAPIKey
        /// The user is signing in at `url`; the model is polling for completion.
        case awaitingBrowser(url: URL)
        case failed(message: String)
    }

    public var apiKey = ""
    public private(set) var status = Status.idle

    private let session: AuthSession
    private let poller: LoginPoller
    private let website: URL
    private let makeRequest: @Sendable () -> BrowserLoginRequest
    private var browserLogin: Task<Void, Never>?

    public init(
        session: AuthSession,
        poller: LoginPoller,
        website: URL,
        makeRequest: @escaping @Sendable () -> BrowserLoginRequest = { .random() }
    ) {
        self.session = session
        self.poller = poller
        self.website = website
        self.makeRequest = makeRequest
    }

    public var canSubmitAPIKey: Bool {
        status != .exchangingAPIKey && !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public func signInWithAPIKey() async {
        guard canSubmitAPIKey else { return }
        cancelBrowserSignIn()
        status = .exchangingAPIKey
        do {
            try await session.signIn(apiKey: apiKey)
            apiKey = ""
            status = .idle
        } catch {
            status = .failed(message: Self.message(for: error))
        }
    }

    /// Starts a browser sign-in and returns the page to present.
    @discardableResult
    public func startBrowserSignIn() -> URL {
        cancelBrowserSignIn()
        let request = makeRequest()
        let url = request.loginURL(website: website)
        status = .awaitingBrowser(url: url)
        browserLogin = Task {
            do {
                let tokens = try await poller.waitForLogin(request)
                try await session.signIn(browserTokens: tokens)
                status = .idle
            } catch is CancellationError {
                return
            } catch {
                status = .failed(message: Self.message(for: error))
            }
        }
        return url
    }

    public func cancelBrowserSignIn() {
        browserLogin?.cancel()
        browserLogin = nil
        if case .awaitingBrowser = status { status = .idle }
    }

    static func message(for error: any Error) -> String {
        switch error {
        case LoginPoller.Failure.timedOut:
            "Sign-in took too long. Try again."
        case let error as AuthError:
            error.localizedDescription
        case is CursorAuthAPI.Failure:
            "Cursor's sign-in service returned an unexpected response. Try again."
        default:
            error.localizedDescription
        }
    }
}
