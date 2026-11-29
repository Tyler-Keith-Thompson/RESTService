import Afluent

/// Holds back a stub's answer until the test opens it, so a test can act while a request is in
/// flight.
///
/// Give it to a ``NetworkStub``: a request that stub matches is recorded, then waits for
/// ``open()`` before it is answered. A request the session cancels meanwhile is never answered.
public struct ResponseGate: Sendable {
    private let received = SingleValueSubject<Void>()
    private let opened = SingleValueSubject<Void>()

    /// A gate that is closed and has held no request yet.
    public init() {}

    /// Waits until a request held by this gate has reached its stub.
    ///
    /// - Throws: `CancellationError` when the waiting task is cancelled.
    public func requestReceived() async throws {
        try await received.arrival()
    }

    /// Lets every held request, and every later one, be answered.
    public func open() {
        // A second open is harmless.
        try? opened.send()
    }

    /// Records that a request arrived, then waits until the gate opens.
    func hold() async throws {
        try? received.send()
        try await opened.arrival()
    }
}

extension SingleValueSubject where Success == Void {
    // Iterated rather than executed: a cancelled `execute()` completes the subject with
    // CancellationError for every waiter, so one cancelled request would leave the gate unable to
    // hold the next. A cancelled iteration ends only itself.
    fileprivate func arrival() async throws {
        for try await _ in toAsyncSequence() {}
    }
}
