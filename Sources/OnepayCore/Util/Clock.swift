import Foundation

/// Time source for polling and the payment session, replaceable in tests.
/// (`Clock` from the standard library needs iOS 16.)
public protocol OnepayClock: Sendable {
    var now: Date { get }
    /// Suspends for `seconds`; throws `CancellationError` when cancelled.
    func sleep(seconds: TimeInterval) async throws
}

/// The device clock.
public struct SystemClock: OnepayClock {
    public init() {}
    public var now: Date { Date() }
    public func sleep(seconds: TimeInterval) async throws {
        guard seconds > 0 else { return try Task.checkCancellation() }
        try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }
}

/// Runs `operation`, throwing `timeoutError` if it takes longer than `seconds`.
func withTimeout<T: Sendable>(
    seconds: TimeInterval,
    timeoutError: @autoclosure @escaping @Sendable () -> Error,
    operation: @escaping @Sendable () async throws -> T
) async throws -> T {
    try await withThrowingTaskGroup(of: T.self) { group in
        group.addTask { try await operation() }
        group.addTask {
            try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            throw timeoutError()
        }
        defer { group.cancelAll() }
        return try await group.next()!
    }
}
