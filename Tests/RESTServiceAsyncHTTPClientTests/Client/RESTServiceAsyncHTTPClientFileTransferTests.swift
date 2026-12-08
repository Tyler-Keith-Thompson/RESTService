// Uploads from files and downloads to files through the production client over a real HTTP/1.1
// connection, which AsyncHTTPClient streams both ways: the test writes each part of a response and
// reads each part of a request, so progress is read before the next part exists, and a connection
// can drop partway through either body.

import Afluent
import AsyncHTTPClient
import DependencyInjection
import Foundation
import HTTPTypes
import Logging
import NIOCore
import NIOHTTP1
// AsyncHTTPClient has an HTTPClientError of its own, so RESTService's 4xx error is named through
// HTTPErrors, the module RESTService re-exports it from.
import RESTServiceAsyncHTTPClient
import Testing

@Suite("RESTServiceAsyncHTTPClient: uploads from files and downloads to files", .timeLimit(.minutes(1)))
struct RESTServiceAsyncHTTPClientFileTransferTests {
    @Test("A file reaches the server byte for byte with its size as the Content-Length, reporting progress up to that size")
    func uploadsFile() async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                    let url = try #require(server.url("/uploads"))
                    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    defer { try? FileManager.default.removeItem(at: directory) }
                    let file = directory.appendingPathComponent("recording.bin")
                    let contents = Data((0 ..< 200_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
                    try contents.write(to: file)
                    let expectedLength = ["200000"]
                    let expectedStatus: HTTPResponse.Status = .created
                    let expectedTotal: Int64 = 200_000
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    Container.RESTService.useProduction()
                    Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
                    let sut = Container.RESTService(RESTServiceConfiguration(httpClient: httpClient))
                    let iteration = Task {
                        var progress: [TransferProgress] = []
                        var status: HTTPResponse.Status?
                        for try await event in sut.upload(url, fromFile: file).transferEvents() {
                            switch event {
                            case .uploadProgress(let value): progress.append(value)
                            case .downloadProgress: break
                            case .completed(let output): status = output.response.status
                            }
                        }
                        return (progress, status)
                    }
                    let connection = try await server.accept()

                    let (head, body) = try await connection.receiveRequest()
                    try await connection.respond(status: .created)
                    let (progress, status) = try await iteration.value

                    let counts = progress.map(\.completedUnitCount)
                    #expect(head.method == .POST)
                    #expect(head.headers["Content-Length"] == expectedLength)
                    #expect(body == contents)
                    #expect(status == expectedStatus)
                    #expect(zip(counts, counts.dropFirst()).allSatisfy { $0 < $1 })
                    #expect(progress.allSatisfy { $0.totalUnitCount == expectedTotal })
                    #expect(counts.last == expectedTotal)
                }
            }
        }
    }

    @Test("A download reports each part of the body as it is read, with the Content-Length, and the file holds the body")
    func downloadsFileWithProgress() async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                    let url = try #require(server.url("/export"))
                    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    defer { try? FileManager.default.removeItem(at: directory) }
                    let destination = directory.appendingPathComponent("export.csv")
                    let expectedFirst = TransferEvent<RESTServiceDownloadResponse>.downloadProgress(TransferProgress(completedUnitCount: 6, totalUnitCount: 12))
                    let expectedSecond = TransferEvent<RESTServiceDownloadResponse>.downloadProgress(TransferProgress(completedUnitCount: 12, totalUnitCount: 12))
                    let expectedContents = Data("first,second".utf8)
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    Container.RESTService.useProduction()
                    Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
                    let sut = Container.RESTService(RESTServiceConfiguration(httpClient: httpClient))
                    // The events are read in a task of their own, as the request is sent only once
                    // the first is asked for, and the test reads them as they come.
                    let (relayed, relay) = AsyncThrowingStream.makeStream(of: TransferEvent<RESTServiceDownloadResponse>.self)
                    let iteration = Task {
                        do {
                            for try await event in sut.download(url, to: destination).transferEvents() {
                                relay.yield(event)
                            }
                            relay.finish()
                        } catch {
                            relay.finish(throwing: error)
                        }
                    }
                    // Cancelled and awaited on every path, a throwing one included: cancelling the
                    // iterating task waits for the download to stop, and remove any partial file,
                    // before the directory is removed. Dropping the iterator wouldn't wait.
                    func stopIteration() async {
                        iteration.cancel()
                        await iteration.value
                    }
                    var events = relayed.makeAsyncIterator()
                    let actualFirst: TransferEvent<RESTServiceDownloadResponse>?
                    let actualSecond: TransferEvent<RESTServiceDownloadResponse>?
                    let actualLast: TransferEvent<RESTServiceDownloadResponse>?
                    do {
                        let connection = try await server.accept()
                        _ = try await connection.receiveRequest()

                        try await connection.write(.head(HTTPResponseHead(version: .http1_1, status: .ok, headers: ["Content-Length": "12"])))
                        try await connection.write(.body(.byteBuffer(ByteBuffer(string: "first,"))))
                        actualFirst = try await events.next()
                        try await connection.write(.body(.byteBuffer(ByteBuffer(string: "second"))))
                        try await connection.write(.end(nil))
                        actualSecond = try await events.next()
                        actualLast = try await events.next()
                    } catch {
                        await stopIteration()
                        throw error
                    }
                    await stopIteration()

                    #expect(actualFirst == expectedFirst)
                    #expect(actualSecond == expectedSecond)
                    guard case .completed(let download) = actualLast else {
                        Issue.record("The download ended with \(String(describing: actualLast))")
                        return
                    }
                    #expect(download.fileURL == destination)
                    #expect(FileManager.default.contents(atPath: destination.path) == expectedContents)
                }
            }
        }
    }

    @Test("A connection the server closes partway through a download throws transportFailed(connectionLost), and the destination keeps what it held, with nothing else left")
    func connectionLostDuringDownload() async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                    let url = try #require(server.url("/export"))
                    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    defer { try? FileManager.default.removeItem(at: directory) }
                    let destination = directory.appendingPathComponent("export.csv")
                    let previous = Data("yesterday's export".utf8)
                    try previous.write(to: destination)
                    let expected = RESTServiceError.transportFailed(.connectionLost, request: HTTPRequest(method: .get, url: url, headerFields: [.userAgent: "RESTService"]))
                    let expectedFiles: [String] = ["export.csv"]
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    Container.RESTService.useProduction()
                    Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
                    let sut = Container.RESTService(RESTServiceConfiguration(httpClient: httpClient))
                    // The events are read in a task of their own, as the request is sent only once
                    // the first is asked for, and the test reads them as they come.
                    let (relayed, relay) = AsyncThrowingStream.makeStream(of: TransferEvent<RESTServiceDownloadResponse>.self)
                    let iteration = Task {
                        do {
                            for try await event in sut.download(url, to: destination).transferEvents() {
                                relay.yield(event)
                            }
                            relay.finish()
                        } catch {
                            relay.finish(throwing: error)
                        }
                    }
                    // Cancelled and awaited on every path, a throwing one included: cancelling the
                    // iterating task waits for the download to stop, and remove any partial file,
                    // before the directory is checked or removed. Dropping the iterator wouldn't
                    // wait.
                    func stopIteration() async {
                        iteration.cancel()
                        await iteration.value
                    }
                    var events = relayed.makeAsyncIterator()
                    let actual: Result<TransferEvent<RESTServiceDownloadResponse>?, any Error>
                    do {
                        let connection = try await server.accept()
                        _ = try await connection.receiveRequest()
                        try await connection.write(.head(HTTPResponseHead(version: .http1_1, status: .ok, headers: ["Content-Length": "10"])))
                        try await connection.write(.body(.byteBuffer(ByteBuffer(string: "half"))))
                        _ = try await events.next()

                        try await connection.close()

                        do {
                            actual = .success(try await events.next())
                        } catch {
                            actual = .failure(error)
                        }
                    } catch {
                        await stopIteration()
                        throw error
                    }
                    await stopIteration()

                    func nextEvent() throws {
                        _ = try actual.get()
                    }
                    #expect(throws: expected) { try nextEvent() }
                    #expect(FileManager.default.contents(atPath: destination.path) == previous)
                    #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path) == expectedFiles)
                }
            }
        }
    }

    @Test("A connection the server closes partway through an upload throws transportFailed(connectionLost), after progress short of the file's size")
    func connectionLostDuringUpload() async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                    let url = try #require(server.url("/uploads"))
                    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    defer { try? FileManager.default.removeItem(at: directory) }
                    let file = directory.appendingPathComponent("recording.bin")
                    // Far more than the socket's buffers hold, so the upload is still being written
                    // when the server closes the connection.
                    let size: Int64 = 16 * 1_048_576
                    try Data(repeating: 1, count: Int(size)).write(to: file)
                    let expected = RESTServiceError.transportFailed(.connectionLost, request: HTTPRequest(method: .post, url: url, headerFields: [.userAgent: "RESTService"]))
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    Container.RESTService.useProduction()
                    Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
                    let sut = Container.RESTService(RESTServiceConfiguration(httpClient: httpClient))
                    let iteration = Task {
                        var progress: [TransferProgress] = []
                        do {
                            for try await event in sut.upload(url, fromFile: file).transferEvents() {
                                if case .uploadProgress(let value) = event {
                                    progress.append(value)
                                }
                            }
                            return (progress, nil as (any Error)?)
                        } catch {
                            return (progress, error)
                        }
                    }
                    let connection = try await server.accept()
                    guard case .head = try await connection.receive() else {
                        Issue.record("The request didn't start with its head")
                        return
                    }
                    _ = try await connection.receive()

                    try await connection.close()
                    let (progress, error) = await iteration.value

                    #expect(error as? RESTServiceError == expected)
                    #expect((progress.last?.completedUnitCount ?? 0) < size)
                }
            }
        }
    }

    @Test("A 404 to a download throws HTTPClientError with its body, and the destination keeps what it held, with nothing else left")
    func clientErrorDuringDownload() async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                    let url = try #require(server.url("/export"))
                    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    defer { try? FileManager.default.removeItem(at: directory) }
                    let destination = directory.appendingPathComponent("export.csv")
                    let previous = Data("yesterday's export".utf8)
                    try previous.write(to: destination)
                    let expected = HTTPErrors.HTTPClientError.notFound
                    let expectedData = Data(#"{"title":"Not Found"}"#.utf8)
                    let expectedFiles: [String] = ["export.csv"]
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    Container.RESTService.useProduction()
                    Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
                    let sut = Container.RESTService(RESTServiceConfiguration(httpClient: httpClient))
                    let execution = Task { try await sut.download(url, to: destination).execute() }
                    let connection = try await server.accept()
                    _ = try await connection.receiveRequest()

                    try await connection.respond(status: .notFound, headers: ["Content-Type": "application/problem+json"], body: Data(#"{"title":"Not Found"}"#.utf8))

                    func awaitExecution() async throws {
                        _ = try await execution.value
                    }
                    let actual = await #expect(throws: HTTPErrors.HTTPClientError.self) { try await awaitExecution() }
                    #expect(actual == expected)
                    #expect(actual?.data == expectedData)
                    #expect(FileManager.default.contents(atPath: destination.path) == previous)
                    #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path) == expectedFiles)
                }
            }
        }
    }

    @Test("Cancelling a download partway closes the connection, throws CancellationError and leaves no file")
    func cancellingDownload() async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                    let url = try #require(server.url("/export"))
                    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    defer { try? FileManager.default.removeItem(at: directory) }
                    let destination = directory.appendingPathComponent("export.csv")
                    let expectedFiles: [String] = []
                    let firstSeen = SingleValueSubject<Void>()
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    Container.RESTService.useProduction()
                    Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
                    let sut = Container.RESTService(RESTServiceConfiguration(httpClient: httpClient))
                    let iteration = Task {
                        for try await _ in sut.download(url, to: destination).transferEvents() {
                            try? firstSeen.send()
                        }
                    }
                    let connection = try await server.accept()
                    _ = try await connection.receiveRequest()
                    try await connection.write(.head(HTTPResponseHead(version: .http1_1, status: .ok, headers: ["Transfer-Encoding": "chunked"])))
                    try await connection.write(.body(.byteBuffer(ByteBuffer(string: "first,"))))
                    try await firstSeen.execute()

                    iteration.cancel()

                    func awaitIteration() async throws {
                        try await iteration.value
                    }
                    func receiveMore() async throws {
                        _ = try await connection.receive()
                    }
                    await #expect(throws: CancellationError.self) { try await awaitIteration() }
                    await #expect(throws: HTTP1TestServer.Closed.self) { try await receiveMore() }
                    #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path) == expectedFiles)
                }
            }
        }
    }
}
