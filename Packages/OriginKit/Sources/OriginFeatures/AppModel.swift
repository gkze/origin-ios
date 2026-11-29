public import Observation
public import OriginKit

/// Root of the app: which top-level screen shows, and the dependencies every
/// feature shares.
@MainActor
@Observable
public final class AppModel {
    public enum Phase: Equatable, Sendable {
        case launching, signedOut, signedIn
    }

    public private(set) var phase = Phase.launching
    public private(set) var accountEmail: String?
    /// Set when the Keychain could not be read or written.
    public private(set) var credentialError: AuthError?

    public let client: any OriginClient
    private let session: AuthSession
    private let loginPoller: LoginPoller
    private let endpoints: OriginEndpoints

    public init(
        session: AuthSession,
        client: any OriginClient,
        loginPoller: LoginPoller,
        endpoints: OriginEndpoints = .production
    ) {
        self.session = session
        self.client = client
        self.loginPoller = loginPoller
        self.endpoints = endpoints
    }

    /// Restores the stored session, then follows session changes (including
    /// expiry during a request) for as long as the calling task runs.
    public func run() async {
        do {
            try await session.restore()
        } catch {
            credentialError = error
            phase = .signedOut
        }
        for await state in session.stateUpdates {
            switch state {
            case .signedOut:
                phase = .signedOut
                accountEmail = nil
            case .signedIn:
                phase = .signedIn
                accountEmail = try? await session.accountEmail()
            }
        }
    }

    public func signOut() async {
        do {
            try await session.signOut()
        } catch {
            credentialError = error
        }
    }

    public func makeSignInModel() -> SignInModel {
        SignInModel(session: session, poller: loginPoller, website: endpoints.website)
    }
}
