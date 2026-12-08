// Downloads through the production background session, over a stubbed session that stands in for
// the system's: a background session can't run in a test, and the stand-in is made with the
// background session's own delegate, so every callback reaches the code under test as the system's
// would.

#if canImport(Darwin)
import Afluent
import DependencyInjection
import Foundation
import HTTPTypes
import Logging
import RESTServiceTestSupport
import RESTServiceURLSession
import Testing
import URLMacro

@Suite("RESTServiceBackgroundSession: downloads", .timeLimit(.minutes(1)))
struct RESTServiceBackgroundSessionDownloadTests {
    @Test("A 2xx's body replaces the file at the destination, and the work gives the destination")
    func downloadsToDestination() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/export")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let destination = directory.appendingPathComponent("export.csv")
            try Data("stale".utf8).write(to: destination)
            let expectedContents = Data("first,second".utf8)
            let expectedStatus: HTTPResponse.Status = .ok
            let stubs = [NetworkStub(url, respond: StubbedResponse(headerFields: [.contentType: "text/csv"], body: expectedContents))]
            let (sessions, making) = AsyncStream.makeStream(of: URLSession.self)
            Container.RESTServiceBackgroundSession.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceBackgroundURLSession.register {
                { _, delegate in
                    let session = URLSession.stubbed(stubs, delegate: delegate)
                    making.yield(session)
                    return session
                }
            }
            let configuration = try BackgroundSessionConfiguration(.background(withIdentifier: UUID().uuidString))
            let sut = Container.RESTServiceBackgroundSession(configuration)
            var made = sessions.makeAsyncIterator()
            let session = try #require(await made.next())
            defer { session.finishTasksAndInvalidate() }

            let actual = try await sut.download(url, to: destination).execute()

            #expect(actual.response.status == expectedStatus)
            #expect(actual.url == url)
            #expect(actual.fileURL == destination)
            #expect(FileManager.default.contents(atPath: destination.path) == expectedContents)
        }
    }

    @Test("A download reports the bytes written, up to the body's size, then its output")
    func reportsProgress() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/export")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let destination = directory.appendingPathComponent("export.bin")
            let contents = Data((0 ..< 100_000).map { UInt8(truncatingIfNeeded: $0 &* 7) })
            let expectedTotal: Int64 = 100_000
            let stubs = [
                NetworkStub(url, respond: StubbedResponse(headerFields: [.contentType: "application/octet-stream", .contentLength: "100000"], body: contents)),
            ]
            let (sessions, making) = AsyncStream.makeStream(of: URLSession.self)
            Container.RESTServiceBackgroundSession.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceBackgroundURLSession.register {
                { _, delegate in
                    let session = URLSession.stubbed(stubs, delegate: delegate)
                    making.yield(session)
                    return session
                }
            }
            let configuration = try BackgroundSessionConfiguration(.background(withIdentifier: UUID().uuidString))
            let sut = Container.RESTServiceBackgroundSession(configuration)
            var made = sessions.makeAsyncIterator()
            let session = try #require(await made.next())
            defer { session.finishTasksAndInvalidate() }

            var progress: [TransferProgress] = []
            var fileURL: URL?
            for try await event in sut.download(url, to: destination).transferEvents() {
                switch event {
                case .uploadProgress: break
                case .downloadProgress(let value): progress.append(value)
                case .completed(let download): fileURL = download.fileURL
                }
            }

            let counts = progress.map(\.completedUnitCount)
            #expect(fileURL == destination)
            #expect(zip(counts, counts.dropFirst()).allSatisfy { $0 < $1 })
            #expect(progress.allSatisfy { $0.totalUnitCount == expectedTotal })
            #expect(counts.last == expectedTotal)
        }
    }

    @Test("A 4xx throws HTTPClientError carrying the body, and leaves the destination as it was")
    func clientErrorStatusThrows() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/export")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let destination = directory.appendingPathComponent("export.csv")
            let expectedContents = Data("kept".utf8)
            try expectedContents.write(to: destination)
            let expectedStatus: HTTPResponse.Status = .notFound
            let expectedData = Data(#"{"title":"No such export"}"#.utf8)
            let stubs = [NetworkStub(url, respond: StubbedResponse(status: .notFound, body: expectedData))]
            let (sessions, making) = AsyncStream.makeStream(of: URLSession.self)
            Container.RESTServiceBackgroundSession.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceBackgroundURLSession.register {
                { _, delegate in
                    let session = URLSession.stubbed(stubs, delegate: delegate)
                    making.yield(session)
                    return session
                }
            }
            let sut = Container.RESTServiceBackgroundSession(try BackgroundSessionConfiguration(.background(withIdentifier: UUID().uuidString)))
            var made = sessions.makeAsyncIterator()
            let session = try #require(await made.next())
            defer { session.finishTasksAndInvalidate() }

            let actual = await #expect(throws: HTTPClientError.self) {
                try await sut.download(url, to: destination).execute()
            }

            #expect(actual?.status == expectedStatus)
            #expect(actual?.data == expectedData)
            #expect(actual?.url == url)
            #expect(FileManager.default.contents(atPath: destination.path) == expectedContents)
        }
    }

    @Test("A 5xx throws HTTPServerError carrying the body, and leaves the destination as it was")
    func serverErrorStatusThrows() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/export")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let destination = directory.appendingPathComponent("export.csv")
            let expectedStatus: HTTPResponse.Status = .badGateway
            let expectedData = Data("upstream down".utf8)
            let stubs = [NetworkStub(url, respond: StubbedResponse(status: .badGateway, body: expectedData))]
            let (sessions, making) = AsyncStream.makeStream(of: URLSession.self)
            Container.RESTServiceBackgroundSession.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceBackgroundURLSession.register {
                { _, delegate in
                    let session = URLSession.stubbed(stubs, delegate: delegate)
                    making.yield(session)
                    return session
                }
            }
            let sut = Container.RESTServiceBackgroundSession(try BackgroundSessionConfiguration(.background(withIdentifier: UUID().uuidString)))
            var made = sessions.makeAsyncIterator()
            let session = try #require(await made.next())
            defer { session.finishTasksAndInvalidate() }

            let actual = await #expect(throws: HTTPServerError.self) {
                try await sut.download(url, to: destination).execute()
            }

            #expect(actual?.status == expectedStatus)
            #expect(actual?.data == expectedData)
            #expect(!FileManager.default.fileExists(atPath: destination.path))
        }
    }

    @Test("A status outside 100 through 599 throws HTTPServerError as a 500 (RFC 9110 §15) carrying the body and the status sent, and leaves the destination as it was", arguments: [600, 999])
    func invalidStatusThrowsAsServerError(code: Int) async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/export")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let destination = directory.appendingPathComponent("export.csv")
            let expectedContents = Data("kept".utf8)
            try expectedContents.write(to: destination)
            let expected = HTTPServerError.internalServerError
            let expectedCode = code
            let expectedData = Data("library failure".utf8)
            let stubs = [NetworkStub(url, respond: StubbedResponse(status: HTTPResponse.Status(code: code), body: expectedData))]
            let (sessions, making) = AsyncStream.makeStream(of: URLSession.self)
            Container.RESTServiceBackgroundSession.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceBackgroundURLSession.register {
                { _, delegate in
                    let session = URLSession.stubbed(stubs, delegate: delegate)
                    making.yield(session)
                    return session
                }
            }
            let sut = Container.RESTServiceBackgroundSession(try BackgroundSessionConfiguration(.background(withIdentifier: UUID().uuidString)))
            var made = sessions.makeAsyncIterator()
            let session = try #require(await made.next())
            defer { session.finishTasksAndInvalidate() }

            let actual = await #expect(throws: HTTPServerError.self) {
                try await sut.download(url, to: destination).execute()
            }

            #expect(actual == expected)
            #expect(actual?.response?.status.code == expectedCode)
            #expect(actual?.data == expectedData)
            #expect(actual?.url == url)
            #expect(FileManager.default.contents(atPath: destination.path) == expectedContents)
        }
    }

    @Test("A 304 gives no file and leaves the destination as it was, as it carries no representation")
    func notModifiedKeepsDestination() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/export")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let destination = directory.appendingPathComponent("export.csv")
            let expectedContents = Data("cached".utf8)
            try expectedContents.write(to: destination)
            let expectedStatus: HTTPResponse.Status = .notModified
            let stubs = [NetworkStub(url, respond: StubbedResponse(status: .notModified))]
            let (sessions, making) = AsyncStream.makeStream(of: URLSession.self)
            Container.RESTServiceBackgroundSession.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceBackgroundURLSession.register {
                { _, delegate in
                    let session = URLSession.stubbed(stubs, delegate: delegate)
                    making.yield(session)
                    return session
                }
            }
            let sut = Container.RESTServiceBackgroundSession(try BackgroundSessionConfiguration(.background(withIdentifier: UUID().uuidString)))
            var made = sessions.makeAsyncIterator()
            let session = try #require(await made.next())
            defer { session.finishTasksAndInvalidate() }

            let actual = try await sut.download(url, to: destination).execute()

            #expect(actual.response.status == expectedStatus)
            #expect(actual.fileURL == nil)
            #expect(FileManager.default.contents(atPath: destination.path) == expectedContents)
        }
    }

    @Test("A destination whose directory doesn't exist throws fileWriteUnknown and sends nothing")
    func missingDirectoryThrows() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/export")
            let destination = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("export.csv")
            let expected = FileTransferError.fileWriteUnknown
            let expectedRequests: [HTTPRequest] = []
            let stubs = [NetworkStub(url, respond: StubbedResponse())]
            let (sessions, making) = AsyncStream.makeStream(of: URLSession.self)
            Container.RESTServiceBackgroundSession.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceBackgroundURLSession.register {
                { _, delegate in
                    let session = URLSession.stubbed(stubs, delegate: delegate)
                    making.yield(session)
                    return session
                }
            }
            let sut = Container.RESTServiceBackgroundSession(try BackgroundSessionConfiguration(.background(withIdentifier: UUID().uuidString)))
            var made = sessions.makeAsyncIterator()
            let session = try #require(await made.next())
            defer { session.finishTasksAndInvalidate() }

            let actual = await #expect(throws: FileTransferError.self) {
                try await sut.download(url, to: destination).execute()
            }

            #expect(actual == expected)
            #expect(session.receivedRequests == expectedRequests)
        }
    }

    @Test("A destination that isn't a file URL throws fileWriteUnknown")
    func nonFileDestinationThrows() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/export")
            let destination = #URL("https://example.com/export.csv")
            let expected = FileTransferError.fileWriteUnknown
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

            let actual = await #expect(throws: FileTransferError.self) {
                try await sut.download(url, to: destination).execute()
            }

            #expect(actual == expected)
        }
    }

    @Test("A 2xx whose destination's directory is gone by the time the body has arrived throws fileWriteUnknown")
    func unmovableBodyThrows() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/export")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let destination = directory.appendingPathComponent("export.csv")
            let expected = FileTransferError.fileWriteUnknown
            let gate = ResponseGate()
            let stubs = [NetworkStub(url, respond: StubbedResponse(body: Data("rows".utf8)), heldBy: gate)]
            let (sessions, making) = AsyncStream.makeStream(of: URLSession.self)
            Container.RESTServiceBackgroundSession.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceBackgroundURLSession.register {
                { _, delegate in
                    let session = URLSession.stubbed(stubs, delegate: delegate)
                    making.yield(session)
                    return session
                }
            }
            let sut = Container.RESTServiceBackgroundSession(try BackgroundSessionConfiguration(.background(withIdentifier: UUID().uuidString)))
            var made = sessions.makeAsyncIterator()
            let session = try #require(await made.next())
            defer { session.finishTasksAndInvalidate() }
            let work = sut.download(url, to: destination)
            let running = Task { try await work.execute() }

            try await gate.requestReceived()
            try FileManager.default.removeItem(at: directory)
            gate.open()
            let result = await running.result

            #expect(throws: expected) { try result.get() }
        }
    }

    @Test("A transfer that can't connect throws transportFailed(notSent) with the request sent")
    func transportFailureThrows() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/export")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let destination = directory.appendingPathComponent("export.csv")
            let expected = RESTServiceError.transportFailed(.notSent, request: HTTPRequest(method: .get, url: url, headerFields: [.userAgent: "RESTService"]))
            let stubs = [NetworkStub(url, fail: URLError(.cannotConnectToHost))]
            let (sessions, making) = AsyncStream.makeStream(of: URLSession.self)
            Container.RESTServiceBackgroundSession.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceBackgroundURLSession.register {
                { _, delegate in
                    let session = URLSession.stubbed(stubs, delegate: delegate)
                    making.yield(session)
                    return session
                }
            }
            let sut = Container.RESTServiceBackgroundSession(try BackgroundSessionConfiguration(.background(withIdentifier: UUID().uuidString)))
            var made = sessions.makeAsyncIterator()
            let session = try #require(await made.next())
            defer { session.finishTasksAndInvalidate() }

            let actual = await #expect(throws: RESTServiceError.self) {
                try await sut.download(url, to: destination).execute()
            }

            #expect(actual == expected)
        }
    }

    @Test("An answer that isn't an HTTP response throws notHTTPResponse")
    func notHTTPResponseThrows() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/export")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let destination = directory.appendingPathComponent("export.csv")
            let expected = RESTServiceError.notHTTPResponse
            let stubs = [NetworkStub(url, respondWithoutHTTP: Data("plain".utf8))]
            let (sessions, making) = AsyncStream.makeStream(of: URLSession.self)
            Container.RESTServiceBackgroundSession.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceBackgroundURLSession.register {
                { _, delegate in
                    let session = URLSession.stubbed(stubs, delegate: delegate)
                    making.yield(session)
                    return session
                }
            }
            let sut = Container.RESTServiceBackgroundSession(try BackgroundSessionConfiguration(.background(withIdentifier: UUID().uuidString)))
            var made = sessions.makeAsyncIterator()
            let session = try #require(await made.next())
            defer { session.finishTasksAndInvalidate() }

            let actual = await #expect(throws: RESTServiceError.self) {
                try await sut.download(url, to: destination).execute()
            }

            #expect(actual == expected)
            #expect(!FileManager.default.fileExists(atPath: destination.path))
        }
    }

    @Test("Cancelling the work cancels the download, which throws CancellationError and writes nothing")
    func cancellationCancelsDownload() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/export")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let destination = directory.appendingPathComponent("export.csv")
            let gate = ResponseGate()
            let stubs = [NetworkStub(url, respond: StubbedResponse(body: Data("rows".utf8)), heldBy: gate)]
            let (sessions, making) = AsyncStream.makeStream(of: URLSession.self)
            Container.RESTServiceBackgroundSession.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceBackgroundURLSession.register {
                { _, delegate in
                    let session = URLSession.stubbed(stubs, delegate: delegate)
                    making.yield(session)
                    return session
                }
            }
            let sut = Container.RESTServiceBackgroundSession(try BackgroundSessionConfiguration(.background(withIdentifier: UUID().uuidString)))
            var made = sessions.makeAsyncIterator()
            let session = try #require(await made.next())
            defer { session.finishTasksAndInvalidate() }
            let work = sut.download(url, to: destination)
            let running = Task { try await work.execute() }
            try await gate.requestReceived()

            running.cancel()
            let result = await running.result
            try await gate.requestStopped()

            #expect(throws: CancellationError.self) { try result.get() }
            #expect(!FileManager.default.fileExists(atPath: destination.path))
        }
    }

    // The stand-in session's stub can't see a stored cookie on Apple platforms, where the system's
    // HTTP protocol adds them; whether it does is the request's `httpShouldHandleCookies`, which
    // the stub records (URLSessionTransportTraceCookieTests says how that was checked).
    @Test("A download goes with the cookies the session stores for its URL, unless it is a TRACE (RFC 9110 §9.3.8)", arguments: [
        (HTTPRequest.Method.get, true),
        (.trace, false),
    ])
    func traceDownloadLeavesStoredCookiesOut(method: HTTPRequest.Method, expected: Bool) async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/export")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let destination = directory.appendingPathComponent("export.csv")
            let stored = try #require(HTTPCookie(properties: [.domain: "example.com", .path: "/", .name: "stored", .value: "1"]))
            let stubs = [NetworkStub(url, method: method, respond: StubbedResponse(body: Data("first,second".utf8)))]
            let (sessions, making) = AsyncStream.makeStream(of: URLSession.self)
            Container.RESTServiceBackgroundSession.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceBackgroundURLSession.register {
                { _, delegate in
                    let session = URLSession.stubbed(stubs, delegate: delegate)
                    making.yield(session)
                    return session
                }
            }
            let configuration = try BackgroundSessionConfiguration(.background(withIdentifier: UUID().uuidString))
            let sut = Container.RESTServiceBackgroundSession(configuration)
            var made = sessions.makeAsyncIterator()
            let session = try #require(await made.next())
            defer { session.finishTasksAndInvalidate() }
            let cookieStorage = try #require(session.configuration.httpCookieStorage)
            cookieStorage.setCookie(stored)

            _ = try await sut.download(url, method: method, to: destination).execute()

            let actual = try #require(session.receivedURLRequests.last)
            #expect(actual.httpMethod == method.rawValue)
            #expect(actual.httpShouldHandleCookies == expected)
        }
    }
}
#endif
