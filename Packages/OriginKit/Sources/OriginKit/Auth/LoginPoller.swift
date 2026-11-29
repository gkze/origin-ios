import Foundation

/// Polls the auth host until a browser sign-in completes, with the Origin
/// CLI's schedule: exponential backoff from 1 s by 1.2x, capped at 10 s, for
/// at most 150 attempts, giving up after 3 consecutive errors.
public struct LoginPoller: Sendable {
    public struct Policy: Sendable, Equatable {
        public var maxAttempts = 150
        public var baseDelay = Duration.seconds(1)
        public var multiplier = 1.2
        public var maxDelay = Duration.seconds(10)
        public var maxConsecutiveErrors = 3

        public init() {}

        public func delay(afterAttempt attempt: Int) -> Duration {
            let scaled = baseDelay * Foundation.pow(multiplier, Double(attempt))
            return min(scaled, maxDelay)
        }
    }

    public enum Failure: Error, Equatable, Sendable {
        case timedOut
    }

    private let poll: @Sendable (BrowserLoginRequest) async throws -> CursorAuthAPI.PollResult
    private let sleep: @Sendable (Duration) async throws -> Void
    private let policy: Policy

    public init(
        policy: Policy = Policy(),
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        poll: @escaping @Sendable (BrowserLoginRequest) async throws -> CursorAuthAPI.PollResult
    ) {
        self.policy = policy
        self.sleep = sleep
        self.poll = poll
    }

    public init(api: CursorAuthAPI, policy: Policy = Policy()) {
        self.init(policy: policy, poll: api.poll)
    }

    /// Returns tokens once sign-in completes.
    ///
    /// Cancelling the calling task stops polling and throws `CancellationError`.
    public func waitForLogin(_ request: BrowserLoginRequest) async throws -> TokenPair {
        var consecutiveErrors = 0
        for attempt in 0..<policy.maxAttempts {
            try Task.checkCancellation()
            do {
                if case .complete(let tokens) = try await poll(request) { return tokens }
                consecutiveErrors = 0
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                consecutiveErrors += 1
                if consecutiveErrors >= policy.maxConsecutiveErrors { throw error }
            }
            try await sleep(policy.delay(afterAttempt: attempt))
        }
        throw Failure.timedOut
    }
}
