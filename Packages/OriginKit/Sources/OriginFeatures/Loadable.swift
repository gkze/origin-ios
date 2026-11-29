public import OriginKit

/// The lifecycle of one piece of remote data on a screen.
public enum Loadable<Value: Sendable>: Sendable {
    case idle
    case loading
    case loaded(Value)
    case failed(OriginError)

    public var value: Value? {
        if case let .loaded(value) = self { return value }
        return nil
    }

    public var error: OriginError? {
        if case let .failed(error) = self { return error }
        return nil
    }
}

extension Loadable: Equatable where Value: Equatable {}
