// Uploads through the production background session, over a stubbed session that stands in for
// the system's: a background session can't run in a test, and the stand-in is made with the
// background session's own delegate, so its callbacks reach the code under test as the system's
// would. A URLProtocol stub reports no upload progress, so the progress test calls the delegate
// itself with the task in flight.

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

@Suite("RESTServiceBackgroundSession: uploads", .timeLimit(.minutes(1)))
struct RESTServiceBackgroundSessionUploadTests {
    @Test("A file reaches the session byte for byte with the modifier's method and fields, and the work gives the response and its body")
    func uploadsFile() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/uploads")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let file = directory.appendingPathComponent("recording.bin")
            let contents = Data((0 ..< 200_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
            try contents.write(to: file)
            let expectedBodies: [Data] = [contents]
            let expectedMethods: [HTTPRequest.Method] = [.put]
            let expectedContentTypes: [String?] = ["application/octet-stream"]
            let expectedStatus: HTTPResponse.Status = .created
            let expectedData = Data(#"{"id":7}"#.utf8)
            let stubs = [NetworkStub(url, method: .put, respond: StubbedResponse(status: .created, body: expectedData))]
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

            let actual = try await sut.upload(url, method: .post, fromFile: file) { request in
                var request = request
                request.method = .put
                request.headerFields[.contentType] = "application/octet-stream"
                return request
            }.execute()

            #expect(session.receivedBodies == expectedBodies)
            #expect(session.receivedRequests.map(\.method) == expectedMethods)
            #expect(session.receivedRequests.map { $0.headerFields[.contentType] } == expectedContentTypes)
            #expect(actual.response.status == expectedStatus)
            #expect(actual.data == expectedData)
            #expect(actual.url == url)
        }
    }

    @Test("The bytes the session reports sent reach transferEvents as upload progress, of the size it expects, before the output")
    func reportsProgress() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/uploads")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let file = directory.appendingPathComponent("recording.bin")
            try Data(count: 200).write(to: file)
            let expectedFirst = TransferEvent<HTTPResponse.Status>.uploadProgress(TransferProgress(completedUnitCount: 120, totalUnitCount: 200))
            let expectedSecond = TransferEvent<HTTPResponse.Status>.uploadProgress(TransferProgress(completedUnitCount: 200, totalUnitCount: nil))
            let expectedLast = TransferEvent<HTTPResponse.Status>.completed(.created)
            let gate = ResponseGate()
            let stubs = [NetworkStub(url, method: .post, respond: StubbedResponse(status: .created), heldBy: gate)]
            let (made, making) = AsyncStream.makeStream(of: (session: URLSession, delegate: any URLSessionDelegate).self)
            Container.RESTServiceBackgroundSession.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceBackgroundURLSession.register {
                { _, delegate in
                    let session = URLSession.stubbed(stubs, delegate: delegate)
                    making.yield((session, delegate))
                    return session
                }
            }
            let sut = Container.RESTServiceBackgroundSession(try BackgroundSessionConfiguration(.background(withIdentifier: UUID().uuidString)))
            var madeIterator = made.makeAsyncIterator()
            let (session, delegate) = try #require(await madeIterator.next())
            defer { session.finishTasksAndInvalidate() }
            let taskDelegate = try #require(delegate as? URLSessionTaskDelegate)
            let work = sut.upload(url, fromFile: file).map { $0.response.status }
            // Each event is passed on as it is read, so the test reports the next progress only
            // once the reader has had the last: unread progress is coalesced.
            let (received, receiving) = AsyncStream.makeStream(of: TransferEvent<HTTPResponse.Status>.self)
            let reading = Task {
                defer { receiving.finish() }
                for try await event in work.transferEvents() {
                    receiving.yield(event)
                }
            }
            var events = received.makeAsyncIterator()

            try await gate.requestReceived()
            let task = try #require(await session.allTasks.first)
            taskDelegate.urlSession?(session, task: task, didSendBodyData: 120, totalBytesSent: 120, totalBytesExpectedToSend: 200)
            let actualFirst = await events.next()
            taskDelegate.urlSession?(session, task: task, didSendBodyData: 80, totalBytesSent: 200, totalBytesExpectedToSend: NSURLSessionTransferSizeUnknown)
            let actualSecond = await events.next()
            gate.open()
            let actualLast = await events.next()
            try await reading.value

            #expect(actualFirst == expectedFirst)
            #expect(actualSecond == expectedSecond)
            #expect(actualLast == expectedLast)
        }
    }

    @Test("A 4xx throws HTTPClientError carrying the request sent, the response and its body")
    func clientErrorStatusThrows() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/uploads")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let file = directory.appendingPathComponent("recording.bin")
            try Data("recording".utf8).write(to: file)
            let expectedStatus: HTTPResponse.Status = .contentTooLarge
            let expectedData = Data(#"{"title":"Too large"}"#.utf8)
            let expectedMethod: HTTPRequest.Method = .post
            let stubs = [NetworkStub(url, method: .post, respond: StubbedResponse(status: .contentTooLarge, body: expectedData))]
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
                try await sut.upload(url, fromFile: file).execute()
            }

            #expect(actual?.status == expectedStatus)
            #expect(actual?.data == expectedData)
            #expect(actual?.request?.method == expectedMethod)
            #expect(actual?.url == url)
        }
    }

    @Test("A 5xx throws HTTPServerError carrying the response and its body")
    func serverErrorStatusThrows() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/uploads")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let file = directory.appendingPathComponent("recording.bin")
            try Data("recording".utf8).write(to: file)
            let expectedStatus: HTTPResponse.Status = .serviceUnavailable
            let expectedData = Data("down".utf8)
            let stubs = [NetworkStub(url, method: .post, respond: StubbedResponse(status: .serviceUnavailable, body: expectedData))]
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
                try await sut.upload(url, fromFile: file).execute()
            }

            #expect(actual?.status == expectedStatus)
            #expect(actual?.data == expectedData)
        }
    }

    @Test("A status outside 100 through 599 throws HTTPServerError as a 500 (RFC 9110 §15) carrying the body and the status sent", arguments: [600, 999])
    func invalidStatusThrowsAsServerError(code: Int) async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/uploads")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let file = directory.appendingPathComponent("recording.bin")
            try Data("recording".utf8).write(to: file)
            let expected = HTTPServerError.internalServerError
            let expectedCode = code
            let expectedData = Data("library failure".utf8)
            let expectedMethod: HTTPRequest.Method = .post
            let stubs = [NetworkStub(url, method: .post, respond: StubbedResponse(status: HTTPResponse.Status(code: code), body: expectedData))]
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
                try await sut.upload(url, fromFile: file).execute()
            }

            #expect(actual == expected)
            #expect(actual?.response?.status.code == expectedCode)
            #expect(actual?.data == expectedData)
            #expect(actual?.request?.method == expectedMethod)
            #expect(actual?.url == url)
        }
    }

    @Test("A transfer that times out throws transportFailed(timedOut) with the request sent")
    func transportFailureThrows() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/uploads")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let file = directory.appendingPathComponent("recording.bin")
            try Data("recording".utf8).write(to: file)
            let expected = RESTServiceError.transportFailed(.timedOut, request: HTTPRequest(method: .post, url: url, headerFields: [.userAgent: "RESTService"]))
            let stubs = [NetworkStub(url, method: .post, fail: URLError(.timedOut))]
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
                try await sut.upload(url, fromFile: file).execute()
            }

            #expect(actual == expected)
        }
    }

    @Test("An answer that isn't an HTTP response throws notHTTPResponse")
    func notHTTPResponseThrows() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/uploads")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let file = directory.appendingPathComponent("recording.bin")
            try Data("recording".utf8).write(to: file)
            let expected = RESTServiceError.notHTTPResponse
            let stubs = [NetworkStub(url, method: .post, respondWithoutHTTP: Data())]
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
                try await sut.upload(url, fromFile: file).execute()
            }

            #expect(actual == expected)
        }
    }

    @Test("A file that doesn't exist throws fileReadNoSuchFile and sends nothing")
    func missingFileThrows() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/uploads")
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("missing.bin")
            let expected = FileTransferError.fileReadNoSuchFile
            let expectedRequests: [HTTPRequest] = []
            let stubs = [NetworkStub(url, method: .post, respond: StubbedResponse())]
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
                try await sut.upload(url, fromFile: file).execute()
            }

            #expect(actual == expected)
            #expect(session.receivedRequests == expectedRequests)
        }
    }

    @Test("A directory in the file's place throws fileReadUnknown")
    func directoryThrows() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/uploads")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let expected = FileTransferError.fileReadUnknown
            let stubs = [NetworkStub(url, method: .post, respond: StubbedResponse())]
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
                try await sut.upload(url, fromFile: directory).execute()
            }

            #expect(actual == expected)
        }
    }

    @Test("A URL without a scheme throws invalidRequest, as there is no base URL to resolve it against")
    func relativeURLThrows() async throws {
        try await withTestContainer {
            let url = try #require(URL(string: "uploads"))
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let file = directory.appendingPathComponent("recording.bin")
            try Data("recording".utf8).write(to: file)
            let expected = RESTServiceError.invalidRequest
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

            let actual = await #expect(throws: RESTServiceError.self) {
                try await sut.upload(url, fromFile: file).execute()
            }

            #expect(actual == expected)
        }
    }

    @Test("A modifier that makes the request a TRACE or a CONNECT throws invalidRequest and sends nothing", arguments: [HTTPRequest.Method.trace, .connect])
    func unsendableMethodThrows(method: HTTPRequest.Method) async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/uploads")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let file = directory.appendingPathComponent("recording.bin")
            try Data("recording".utf8).write(to: file)
            let expected = RESTServiceError.invalidRequest
            let expectedRequests: [HTTPRequest] = []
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

            let actual = await #expect(throws: RESTServiceError.self) {
                try await sut.upload(url, method: .post, fromFile: file) { request in
                    var request = request
                    request.method = method
                    return request
                }.execute()
            }

            #expect(actual == expected)
            #expect(session.receivedRequests == expectedRequests)
        }
    }

    @Test("A modifier that adds bearer credentials to an upload to an http URL throws invalidRequest and sends nothing (RFC 6750 §5.3)")
    func bearerOverHTTPThrows() async throws {
        try await withTestContainer {
            let url = #URL("http://example.com/uploads")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let file = directory.appendingPathComponent("recording.bin")
            try Data("recording".utf8).write(to: file)
            let expected = RESTServiceError.invalidRequest
            let expectedRequests: [HTTPRequest] = []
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

            let actual = await #expect(throws: RESTServiceError.self) {
                try await sut.upload(url, method: .post, fromFile: file) { request in
                    var request = request
                    request.headerFields[.authorization] = "Bearer mF_9.B5f-4.1JqM"
                    return request
                }.execute()
            }

            #expect(actual == expected)
            #expect(session.receivedRequests == expectedRequests)
        }
    }

    @Test("A modifier that makes the upload an OPTIONS without a valid Content-Type throws invalidRequest and sends nothing", arguments: [String?.none, "not a media type", "text/"])
    func optionsWithoutValidContentTypeThrows(contentType: String?) async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/uploads")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let file = directory.appendingPathComponent("recording.bin")
            try Data("recording".utf8).write(to: file)
            let expected = RESTServiceError.invalidRequest
            let expectedRequests: [HTTPRequest] = []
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

            let actual = await #expect(throws: RESTServiceError.self) {
                try await sut.upload(url, method: .post, fromFile: file) { request in
                    var request = request
                    request.method = .options
                    request.headerFields[.contentType] = contentType
                    return request
                }.execute()
            }

            #expect(actual == expected)
            #expect(session.receivedRequests == expectedRequests)
        }
    }

    @Test("A modifier that makes the upload an OPTIONS with a valid Content-Type sends the file")
    func optionsWithContentTypeIsSent() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/uploads")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let file = directory.appendingPathComponent("recording.bin")
            let contents = Data("recording".utf8)
            try contents.write(to: file)
            let expectedBodies: [Data] = [contents]
            let expectedMethods: [HTTPRequest.Method] = [.options]
            let expectedContentTypes: [String?] = ["application/octet-stream"]
            let expectedStatus: HTTPResponse.Status = .noContent
            let stubs = [NetworkStub(url, method: .options, respond: StubbedResponse(status: .noContent))]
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

            let actual = try await sut.upload(url, method: .post, fromFile: file) { request in
                var request = request
                request.method = .options
                request.headerFields[.contentType] = "application/octet-stream"
                return request
            }.execute()

            #expect(session.receivedBodies == expectedBodies)
            #expect(session.receivedRequests.map(\.method) == expectedMethods)
            #expect(session.receivedRequests.map { $0.headerFields[.contentType] } == expectedContentTypes)
            #expect(actual.response.status == expectedStatus)
        }
    }

    @Test("An error the request modifier throws arrives unchanged")
    func modifierErrorArrivesUnchanged() async throws {
        struct TokenExpired: Error, Equatable {}
        try await withTestContainer {
            let url = #URL("https://example.com/uploads")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let file = directory.appendingPathComponent("recording.bin")
            try Data("recording".utf8).write(to: file)
            let expected = TokenExpired()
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

            let actual = await #expect(throws: TokenExpired.self) {
                try await sut.upload(url, method: .post, fromFile: file) { _ in throw TokenExpired() }.execute()
            }

            #expect(actual == expected)
        }
    }

    @Test("Cancelling the work cancels the upload, which throws CancellationError and never reaches completedTransfers")
    func cancellationCancelsUpload() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/uploads")
            let laterURL = #URL("https://example.com/later")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let file = directory.appendingPathComponent("recording.bin")
            try Data("recording".utf8).write(to: file)
            let expectedLaterFile = directory.appendingPathComponent("later.bin")
            let gate = ResponseGate()
            let stubs = [
                NetworkStub(url, method: .post, respond: StubbedResponse(), heldBy: gate),
                NetworkStub(laterURL, method: .post, respond: StubbedResponse()),
            ]
            let (made, making) = AsyncStream.makeStream(of: (session: URLSession, delegate: any URLSessionDelegate).self)
            Container.RESTServiceBackgroundSession.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceBackgroundURLSession.register {
                { _, delegate in
                    let session = URLSession.stubbed(stubs, delegate: delegate)
                    making.yield((session, delegate))
                    return session
                }
            }
            let sut = Container.RESTServiceBackgroundSession(try BackgroundSessionConfiguration(.background(withIdentifier: UUID().uuidString)))
            var madeIterator = made.makeAsyncIterator()
            let (session, _) = try #require(await madeIterator.next())
            defer { session.finishTasksAndInvalidate() }
            let work = sut.upload(url, fromFile: file)
            let running = Task { try await work.execute() }
            try await gate.requestReceived()

            running.cancel()
            let result = await running.result
            try await gate.requestStopped()
            // A transfer no work waits for, started on the session itself, so the first transfer
            // completedTransfers gives shows whether the cancelled one went there first.
            let laterRequest = try #require(URLRequest(httpRequest: HTTPRequest(method: .post, url: laterURL)))
            let later = session.uploadTask(with: laterRequest, fromFile: file)
            later.taskDescription = expectedLaterFile.absoluteString
            later.resume()
            var transfers = sut.completedTransfers.makeAsyncIterator()
            let first = try await transfers.next()

            #expect(throws: CancellationError.self) { try result.get() }
            guard case .upload(_, let fileURL, _) = first else {
                Issue.record("The first completed transfer was \(String(describing: first))")
                return
            }
            #expect(fileURL == expectedLaterFile)
        }
    }
}
#endif
