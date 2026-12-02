// The end of the system's events, which the tests tell the session's delegate of directly, as the
// system does once the session has delivered them.
//
// Whether a wait has registered when it is cancelled, or when the events are delivered, decides
// which path it takes, so a test whose wait must have registered first runs itself and the waiting
// task on a serial queue of its own (Afluent's QueueExecutor, as their task executor), and the
// waiting work's own task too, through `execute(executorPreference:)`. The queue runs one job at a
// time, so a waiting task that sends its gate and then executes the work has reached its wait
// before the queue resumes this test. That holds while the suite and the closures stay nonisolated
// (@MainActor would win over the task executor). The queue is the test's own, not a hook in the
// code under test, so the tests may run alongside any others. Each test makes a session of its
// own, so it starts with no events delivered.

#if canImport(Darwin)
import Afluent
import DependencyInjection
import Foundation
import Logging
import RESTServiceTestSupport
import RESTServiceURLSession
import Testing

@Suite("RESTServiceBackgroundSession: the end of the system's events", .timeLimit(.minutes(1)))
struct RESTServiceBackgroundSessionEventsTests {
    @Test("Waiting work finishes once the session has delivered the system's events")
    func waitFinishesWhenEventsAreDelivered() async throws {
        let executor = QueueExecutor.queue(label: "RESTServiceBackgroundSessionEventsTests")
        try await withTaskExecutorPreference(executor) {
            try await withTestContainer {
                let (made, making) = AsyncStream.makeStream(of: (session: URLSession, delegate: any URLSessionDelegate).self)
                Container.RESTServiceBackgroundSession.useProduction()
                Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
                Container.RESTServiceBackgroundURLSession.register {
                    { _, delegate in
                        let session = URLSession.stubbed([], delegate: delegate)
                        making.yield((session, delegate))
                        return session
                    }
                }
                let sut = Container.RESTServiceBackgroundSession(try BackgroundSessionConfiguration(.background(withIdentifier: UUID().uuidString)))
                var madeIterator = made.makeAsyncIterator()
                let (session, delegate) = try #require(await madeIterator.next())
                defer { session.finishTasksAndInvalidate() }
                let work = sut.eventsDelivered()
                let aboutToWait = SingleValueSubject<Void>()
                let waiting = Task(executorPreference: executor) {
                    try? aboutToWait.send()
                    try await work.execute(executorPreference: executor)
                }
                // The wait has registered before the queue resumes this test.
                try await aboutToWait.execute(executorPreference: executor)

                delegate.urlSessionDidFinishEvents?(forBackgroundURLSession: session)

                try await waiting.value
            }
        }
    }

    @Test("Events delivered before any wait let the next wait finish at once, as the app may hand over the system's handler after the session made at launch delivered them")
    func eventsBeforeTheWaitAreKept() async throws {
        try await withTestContainer {
            let (made, making) = AsyncStream.makeStream(of: (session: URLSession, delegate: any URLSessionDelegate).self)
            Container.RESTServiceBackgroundSession.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceBackgroundURLSession.register {
                { _, delegate in
                    let session = URLSession.stubbed([], delegate: delegate)
                    making.yield((session, delegate))
                    return session
                }
            }
            let sut = Container.RESTServiceBackgroundSession(try BackgroundSessionConfiguration(.background(withIdentifier: UUID().uuidString)))
            var madeIterator = made.makeAsyncIterator()
            let (session, delegate) = try #require(await madeIterator.next())
            defer { session.finishTasksAndInvalidate() }

            delegate.urlSessionDidFinishEvents?(forBackgroundURLSession: session)

            try await sut.eventsDelivered().execute()
        }
    }

    // The one test bounded by the real clock: it pins that work doesn't finish, so it gives the work
    // a deadline, and a wait that wrongly finished would beat it however late it fires.
    @Test("One delivery lets one wait through: the wait after a delivery that was waited for waits for the next")
    func deliveryIsClaimedOnce() async throws {
        try await withTestContainer {
            let (made, making) = AsyncStream.makeStream(of: (session: URLSession, delegate: any URLSessionDelegate).self)
            Container.RESTServiceBackgroundSession.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceBackgroundURLSession.register {
                { _, delegate in
                    let session = URLSession.stubbed([], delegate: delegate)
                    making.yield((session, delegate))
                    return session
                }
            }
            let sut = Container.RESTServiceBackgroundSession(try BackgroundSessionConfiguration(.background(withIdentifier: UUID().uuidString)))
            var madeIterator = made.makeAsyncIterator()
            let (session, delegate) = try #require(await madeIterator.next())
            defer { session.finishTasksAndInvalidate() }
            delegate.urlSessionDidFinishEvents?(forBackgroundURLSession: session)
            try await sut.eventsDelivered().execute()

            await #expect(throws: TimeoutError.self) {
                try await sut.eventsDelivered().timeout(.milliseconds(100)).execute()
            }
        }
    }

    @Test("A delivery after the only wait was cancelled while waiting is kept for the next wait")
    func cancelledWaitLeavesDeliveryForTheNext() async throws {
        let executor = QueueExecutor.queue(label: "RESTServiceBackgroundSessionEventsTests")
        try await withTaskExecutorPreference(executor) {
            try await withTestContainer {
                let (made, making) = AsyncStream.makeStream(of: (session: URLSession, delegate: any URLSessionDelegate).self)
                Container.RESTServiceBackgroundSession.useProduction()
                Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
                Container.RESTServiceBackgroundURLSession.register {
                    { _, delegate in
                        let session = URLSession.stubbed([], delegate: delegate)
                        making.yield((session, delegate))
                        return session
                    }
                }
                let sut = Container.RESTServiceBackgroundSession(try BackgroundSessionConfiguration(.background(withIdentifier: UUID().uuidString)))
                var madeIterator = made.makeAsyncIterator()
                let (session, delegate) = try #require(await madeIterator.next())
                defer { session.finishTasksAndInvalidate() }
                let cancelledWork = sut.eventsDelivered()
                let aboutToWait = SingleValueSubject<Void>()
                let cancelled = Task(executorPreference: executor) {
                    try? aboutToWait.send()
                    try await cancelledWork.execute(executorPreference: executor)
                }
                // The wait has registered before the queue resumes this test.
                try await aboutToWait.execute(executorPreference: executor)
                cancelled.cancel()
                _ = await cancelled.result

                delegate.urlSessionDidFinishEvents?(forBackgroundURLSession: session)

                try await sut.eventsDelivered().execute()
            }
        }
    }

    @Test("Cancelling a wait while it waits throws CancellationError")
    func cancelledWaitThrows() async throws {
        let executor = QueueExecutor.queue(label: "RESTServiceBackgroundSessionEventsTests")
        try await withTaskExecutorPreference(executor) {
            try await withTestContainer {
                let (sessions, making) = AsyncStream.makeStream(of: URLSession.self)
                Container.RESTServiceBackgroundSession.useProduction()
                Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
                Container.RESTServiceBackgroundURLSession.register {
                    { _, delegate in
                        let session = URLSession.stubbed([], delegate: delegate)
                        making.yield(session)
                        return session
                    }
                }
                let sut = Container.RESTServiceBackgroundSession(try BackgroundSessionConfiguration(.background(withIdentifier: UUID().uuidString)))
                var made = sessions.makeAsyncIterator()
                let session = try #require(await made.next())
                defer { session.finishTasksAndInvalidate() }
                let work = sut.eventsDelivered()
                let aboutToWait = SingleValueSubject<Void>()
                let waiting = Task(executorPreference: executor) {
                    try? aboutToWait.send()
                    try await work.execute(executorPreference: executor)
                }
                // The wait has registered before the queue resumes this test.
                try await aboutToWait.execute(executorPreference: executor)

                waiting.cancel()
                let result = await waiting.result

                #expect(throws: CancellationError.self) { try result.get() }
            }
        }
    }
}
#endif
