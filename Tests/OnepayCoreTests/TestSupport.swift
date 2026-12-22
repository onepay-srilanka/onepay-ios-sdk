import Foundation
@testable import OnepayCore
import XCTest

/// Opaque values the merchant's server made; any 64 hex characters will do.
let checkoutHash = "1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef"
let identityHash = "fedcba0987654321fedcba0987654321fedcba0987654321fedcba0987654321"

let sampleRequest = PaymentRequest(
    merchantName: "OneTicket.lk",
    orderId: "OT-88213456",
    amountMinor: 10000,
    customer: CustomerInfo(firstName: "Johe", lastName: "Dohe", phone: "+94771234567", email: "onepay@spemai.com"),
    checkoutHash: checkoutHash
)

let sampleTransaction = CheckoutTransaction(ipgTransactionId: "SN5H1", clientSecret: "ocs_TEST", identityHash: identityHash)

/// Answers every request of the sessions it is installed in with `handler`,
/// and keeps what was sent.
final class StubProtocol: URLProtocol, @unchecked Sendable {
    struct Sent {
        let request: URLRequest
        let body: Data
        var json: JSON? { try? JSON.parse(body) }
        /// The path as sent: `URL.path` drops a trailing slash.
        var path: String { URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!.path }
        func header(_ name: String) -> String? { request.value(forHTTPHeaderField: name) }
    }

    enum Reply {
        case json(Int, String)
        case raw(Int, Data)
        case error(URLError.Code)
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var _handler: (Sent) -> Reply = { _ in .json(200, "{}") }
    nonisolated(unsafe) private static var _sent: [Sent] = []

    static func reset(_ handler: @escaping (Sent) -> Reply) {
        lock.lock(); defer { lock.unlock() }
        _handler = handler
        _sent = []
    }

    static var sent: [Sent] {
        lock.lock(); defer { lock.unlock() }
        return _sent
    }

    static func session() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubProtocol.self]
        return URLSession(configuration: config)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var body = request.httpBody ?? Data()
        if body.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let n = stream.read(&buffer, maxLength: buffer.count)
                if n <= 0 { break }
                body.append(buffer, count: n)
            }
            stream.close()
        }
        let sent = Sent(request: request, body: body)
        Self.lock.lock()
        Self._sent.append(sent)
        let handler = Self._handler
        Self.lock.unlock()
        switch handler(sent) {
        case let .json(status, text): respond(status, Data(text.utf8))
        case let .raw(status, data): respond(status, data)
        case let .error(code): client?.urlProtocol(self, didFailWithError: URLError(code))
        }
    }

    private func respond(_ status: Int, _ data: Data) {
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

/// A clock whose sleeps return at once and move time forward, for loops that
/// run on one task.
final class InstantClock: OnepayClock, @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date
    private(set) var sleeps: [TimeInterval] = []

    init(now: Date = Date(timeIntervalSince1970: 1_800_000_000)) { current = now }

    var now: Date {
        lock.lock(); defer { lock.unlock() }
        return current
    }

    func sleep(seconds: TimeInterval) async throws {
        try Task.checkCancellation()
        lock.lock()
        current = current.addingTimeInterval(seconds)
        sleeps.append(seconds)
        lock.unlock()
        await Task.yield()
    }
}

/// A clock that only moves when the test calls ``advance(by:)``.
final class TestClock: OnepayClock, @unchecked Sendable {
    private struct Sleeper {
        let id: UUID
        let deadline: Date
        let continuation: CheckedContinuation<Void, Error>
    }

    private let lock = NSLock()
    private var current = Date(timeIntervalSince1970: 1_800_000_000)
    private var sleepers: [Sleeper] = []

    var now: Date {
        lock.lock(); defer { lock.unlock() }
        return current
    }

    func sleep(seconds: TimeInterval) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
                lock.lock()
                if Task.isCancelled {
                    lock.unlock()
                    c.resume(throwing: CancellationError())
                    return
                }
                sleepers.append(Sleeper(id: id, deadline: current.addingTimeInterval(seconds), continuation: c))
                lock.unlock()
            }
        } onCancel: {
            lock.lock()
            let index = sleepers.firstIndex { $0.id == id }
            let sleeper = index.map { sleepers.remove(at: $0) }
            lock.unlock()
            sleeper?.continuation.resume(throwing: CancellationError())
        }
    }

    /// Moves time forward in one-second steps, waking every sleeper that is
    /// due and letting the woken tasks run.
    @MainActor
    func advance(by seconds: TimeInterval) async {
        // Timers started just before must register their sleep first.
        await settle()
        var left = seconds
        while left > 0 {
            let step = min(1, left)
            left -= step
            lock.lock()
            current = current.addingTimeInterval(step)
            let due = sleepers.filter { $0.deadline <= current }
            sleepers.removeAll { $0.deadline <= current }
            lock.unlock()
            due.forEach { $0.continuation.resume() }
            await settle()
        }
        await settle()
    }

    /// Lets pending work run: yields, plus a few real milliseconds so tasks
    /// on other executors (the fake client, URL loading) get to their next
    /// sleep, until the set of sleepers stops changing.
    @MainActor
    func settle() async {
        var stableRounds = 0
        var last = -1
        while stableRounds < 3 {
            for _ in 0..<10 { await Task.yield() }
            try? await Task.sleep(nanoseconds: 2_000_000)
            lock.lock()
            let count = sleepers.count
            lock.unlock()
            stableRounds = count == last ? stableRounds + 1 : 0
            last = count
        }
    }
}

func httpClient(
    environment: OnepayEnvironment = .sandbox,
    clock: OnepayClock = InstantClock(),
    resultWait: TimeInterval = 60,
    debugLogs: Bool = false
) -> OnepayHTTPClient {
    OnepayHTTPClient(
        environment: environment, appId: "APP1", appToken: "TOKEN1", identityHash: identityHash,
        session: StubProtocol.session(), timeout: 5, debugLogs: debugLogs, resultWait: resultWait, clock: clock,
        deviceInfo: { DeviceInfo(screenWidth: 390, screenHeight: 844, language: "en-LK", timeZoneOffsetMinutes: 330) }
    )
}

func kindOf<T>(_ body: () async throws -> T, file: StaticString = #filePath, line: UInt = #line) async -> OnepayAPIError.Kind? {
    do {
        _ = try await body()
        XCTFail("Expected an OnepayAPIError", file: file, line: line)
        return nil
    } catch let e as OnepayAPIError {
        return e.kind
    } catch {
        XCTFail("Unexpected \(error)", file: file, line: line)
        return nil
    }
}
