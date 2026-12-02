// Transfers that finish after a relaunch. A background session can't run in a test, so each test
// plays the earlier launch with a stubbed session of its own, made with the delegate of a session
// resolved afterwards, as the relaunched app makes it: the stubbed session's tasks were never
// started by that session, as an earlier launch's tasks never were, and their callbacks reach its
// delegate as the system's do after a relaunch. Each task carries in its description the file its
// transfer moves, as the session's own tasks carry it across launches.
//
// The test of a cancelled reader runs itself and the reader on a serial queue of its own (Afluent's
// QueueExecutor, as their task executor), so a reader that sends its gate and then reads is waiting
// in next() before the queue resumes the test: the queue runs one job at a time, and the read
// registers without suspending first. That holds while the suite and the closures stay
// nonisolated.

#if canImport(Darwin)
import Afluent
import DependencyInjection
import Foundation
import HTTPTypes
import HTTPTypesFoundation
import Logging
import RESTServiceTestSupport
import RESTServiceURLSession
import Testing
import URLMacro

@Suite("RESTServiceBackgroundSession: transfers from an earlier launch", .timeLimit(.minutes(1)))
struct RESTServiceBackgroundSessionRelaunchTests {
    @Test("A download the session never started reaches completedTransfers with its request, its destination and the file moved there")
    func earlierDownloadArrives() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/export")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let expectedDestination = directory.appendingPathComponent("export.csv")
            let expectedContents = Data("first,second".utf8)
            let expectedRequest = HTTPRequest(method: .get, url: url)
            let expectedStatus: HTTPResponse.Status = .ok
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
            let identifier = UUID().uuidString
            let sut = Container.RESTServiceBackgroundSession(try BackgroundSessionConfiguration(.background(withIdentifier: identifier)))
            var madeIterator = made.makeAsyncIterator()
            let (session, delegate) = try #require(await madeIterator.next())
            defer { session.finishTasksAndInvalidate() }
            let earlierLaunch = URLSession.stubbed([NetworkStub(url, respond: StubbedResponse(body: expectedContents))], delegate: delegate)
            defer { earlierLaunch.finishTasksAndInvalidate() }
            let task = earlierLaunch.downloadTask(with: try #require(URLRequest(httpRequest: expectedRequest)))
            task.taskDescription = expectedDestination.absoluteString

            task.resume()
            var transfers = sut.completedTransfers.makeAsyncIterator()
            let actual = try await transfers.next()

            guard case .download(let request, let destination, let result) = actual else {
                Issue.record("The completed transfer was \(String(describing: actual))")
                return
            }
            let download = try result.get()
            #expect(request == expectedRequest)
            #expect(destination == expectedDestination)
            #expect(download.response.status == expectedStatus)
            #expect(download.fileURL == expectedDestination)
            #expect(FileManager.default.contents(atPath: expectedDestination.path) == expectedContents)
        }
    }

    @Test("An upload the session never started reaches completedTransfers with its file and the response's body")
    func earlierUploadArrives() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/uploads")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let expectedFile = directory.appendingPathComponent("recording.bin")
            try Data("recording".utf8).write(to: expectedFile)
            let expectedData = Data(#"{"id":7}"#.utf8)
            let expectedStatus: HTTPResponse.Status = .created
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
            let earlierLaunch = URLSession.stubbed([NetworkStub(url, method: .post, respond: StubbedResponse(status: .created, body: expectedData))], delegate: delegate)
            defer { earlierLaunch.finishTasksAndInvalidate() }
            let task = earlierLaunch.uploadTask(with: try #require(URLRequest(httpRequest: HTTPRequest(method: .post, url: url))), fromFile: expectedFile)
            task.taskDescription = expectedFile.absoluteString

            task.resume()
            var transfers = sut.completedTransfers.makeAsyncIterator()
            let actual = try await transfers.next()

            guard case .upload(_, let fileURL, let result) = actual else {
                Issue.record("The completed transfer was \(String(describing: actual))")
                return
            }
            let output = try result.get()
            #expect(fileURL == expectedFile)
            #expect(output.response.status == expectedStatus)
            #expect(output.data == expectedData)
        }
    }

    @Test("An earlier launch's download answered with a 4xx arrives as HTTPClientError, leaving the destination as it was")
    func earlierFailedDownloadArrives() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/export")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let destination = directory.appendingPathComponent("export.csv")
            let expectedContents = Data("kept".utf8)
            try expectedContents.write(to: destination)
            let expectedStatus: HTTPResponse.Status = .gone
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
            let earlierLaunch = URLSession.stubbed([NetworkStub(url, respond: StubbedResponse(status: .gone))], delegate: delegate)
            defer { earlierLaunch.finishTasksAndInvalidate() }
            let task = earlierLaunch.downloadTask(with: try #require(URLRequest(httpRequest: HTTPRequest(method: .get, url: url))))
            task.taskDescription = destination.absoluteString

            task.resume()
            var transfers = sut.completedTransfers.makeAsyncIterator()
            let actual = try await transfers.next()

            guard case .download(_, _, let result) = actual else {
                Issue.record("The completed transfer was \(String(describing: actual))")
                return
            }
            let error = #expect(throws: HTTPClientError.self) { try result.get() }
            #expect(error?.status == expectedStatus)
            #expect(FileManager.default.contents(atPath: destination.path) == expectedContents)
        }
    }

    @Test("An earlier launch's transfer that ended cancelled arrives as transportFailed(other), as no work here cancelled it")
    func earlierCancelledTransferArrivesAsFailure() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/export")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let destination = directory.appendingPathComponent("export.csv")
            let expected = RESTServiceError.transportFailed(.other, request: HTTPRequest(method: .get, url: url))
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
            let earlierLaunch = URLSession.stubbed([NetworkStub(url, fail: URLError(.cancelled))], delegate: delegate)
            defer { earlierLaunch.finishTasksAndInvalidate() }
            let task = earlierLaunch.downloadTask(with: try #require(URLRequest(httpRequest: HTTPRequest(method: .get, url: url))))
            task.taskDescription = destination.absoluteString

            task.resume()
            var transfers = sut.completedTransfers.makeAsyncIterator()
            let actual = try await transfers.next()

            guard case .download(_, _, let result) = actual else {
                Issue.record("The completed transfer was \(String(describing: actual))")
                return
            }
            #expect(throws: expected) { try result.get() }
        }
    }

    @Test("A reader that is cancelled loses nothing: a later reader gets the transfers that finished after it")
    func cancelledReaderLosesNothing() async throws {
        let executor = QueueExecutor.queue(label: "RESTServiceBackgroundSessionRelaunchTests")
        try await withTaskExecutorPreference(executor) {
            try await withTestContainer {
                let url = #URL("https://example.com/export")
                let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                defer { try? FileManager.default.removeItem(at: directory) }
                let expectedDestination = directory.appendingPathComponent("export.csv")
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
                let earlierLaunch = URLSession.stubbed([NetworkStub(url, respond: StubbedResponse(body: Data("rows".utf8)))], delegate: delegate)
                defer { earlierLaunch.finishTasksAndInvalidate() }
                let task = earlierLaunch.downloadTask(with: try #require(URLRequest(httpRequest: HTTPRequest(method: .get, url: url))))
                task.taskDescription = expectedDestination.absoluteString
                let transfers = sut.completedTransfers
                let aboutToRead = SingleValueSubject<Void>()
                let firstReader = Task(executorPreference: executor) {
                    var reading = transfers.makeAsyncIterator()
                    try? aboutToRead.send()
                    while try await reading.next() != nil {}
                }
                // The reader is waiting in next() before the queue resumes this test.
                try await aboutToRead.execute(executorPreference: executor)

                firstReader.cancel()
                _ = await firstReader.result
                task.resume()
                var secondReader = sut.completedTransfers.makeAsyncIterator()
                let actual = try await secondReader.next()

                guard case .download(_, let destination, _) = actual else {
                    Issue.record("The completed transfer was \(String(describing: actual))")
                    return
                }
                #expect(destination == expectedDestination)
            }
        }
    }

    @Test("A task without the file it was started with is left out of completedTransfers, as there is nothing to tell the caller of")
    func taskWithoutFileIsLeftOut() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/export")
            let laterURL = #URL("https://example.com/later")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let expectedDestination = directory.appendingPathComponent("later.csv")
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
            let taskDelegate = try #require(delegate as? URLSessionTaskDelegate)
            let earlierLaunch = URLSession.stubbed([NetworkStub(laterURL, respond: StubbedResponse())], delegate: delegate)
            // Cancelled rather than left to finish, as the undescribed task is never resumed.
            defer { earlierLaunch.invalidateAndCancel() }
            let undescribed = earlierLaunch.downloadTask(with: try #require(URLRequest(httpRequest: HTTPRequest(method: .get, url: url))))
            let described = earlierLaunch.downloadTask(with: try #require(URLRequest(httpRequest: HTTPRequest(method: .get, url: laterURL))))
            described.taskDescription = expectedDestination.absoluteString

            // Told directly, and so before the described transfer starts: if the undescribed one
            // arrived at all, it would arrive first.
            taskDelegate.urlSession?(earlierLaunch, task: undescribed, didCompleteWithError: nil)
            described.resume()
            var transfers = sut.completedTransfers.makeAsyncIterator()
            let actual = try await transfers.next()

            guard case .download(_, let destination, _) = actual else {
                Issue.record("The completed transfer was \(String(describing: actual))")
                return
            }
            #expect(destination == expectedDestination)
        }
    }
}
#endif
