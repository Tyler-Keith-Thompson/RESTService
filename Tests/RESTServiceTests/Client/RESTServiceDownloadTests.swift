// download(_:method:to:) over the production client and a mocked transport whose bodies the test
// supplies: a 2xx body lands at the destination whole, and every other outcome leaves the
// destination as it was, with nothing else left in its directory. Each test makes its files in a
// directory of its own.

import Afluent
import DependencyInjection
import Foundation
import HTTPTypes
import Logging
import Mockable
import RESTService
import Synchronization
import Testing
import URLMacro

@Suite("RESTService: downloads to files", .timeLimit(.minutes(1)))
struct RESTServiceDownloadTests {
    @Test("A 2xx body is written to the destination, and the output names it with the response and the URL it came from")
    func writesBodyToDestination() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/export")
            let answered = #URL("https://cdn.example.com/export")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let destination = directory.appendingPathComponent("export.csv")
            let expectedContents = Data("first,second".utf8)
            let expected = RESTServiceDownloadResponse(response: HTTPResponse(status: .ok, headerFields: [.contentType: "text/csv"]), url: answered, fileURL: destination)
            let expectedFiles: [String] = ["export.csv"]
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willProduce { _, _ in
                    RESTServiceStreamedResponse(
                        response: HTTPResponse(status: .ok, headerFields: [.contentType: "text/csv"]),
                        body: HTTPBody(AsyncStream { feed in
                            feed.yield(ArraySlice("first,".utf8))
                            feed.yield(ArraySlice("second".utf8))
                            feed.finish()
                        }, length: .known(12)),
                        url: answered
                    )
                }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

            let actual = try await sut.download(url, to: destination).execute()

            #expect(actual == expected)
            #expect(FileManager.default.contents(atPath: destination.path) == expectedContents)
            #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path) == expectedFiles)
        }
    }

    @Test("A download replaces the file already at the destination")
    func replacesExistingFile() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/export")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let destination = directory.appendingPathComponent("export.csv")
            try Data("an older, longer export".utf8).write(to: destination)
            let expected = Data("new".utf8)
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willProduce { _, _ in RESTServiceStreamedResponse(response: HTTPResponse(status: .ok), body: HTTPBody(Data("new".utf8)), url: url) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

            _ = try await sut.download(url, to: destination).execute()

            #expect(FileManager.default.contents(atPath: destination.path) == expected)
        }
    }

    @Test("An empty 2xx body writes an empty file")
    func emptyBodyWritesEmptyFile() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/export")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let destination = directory.appendingPathComponent("export.csv")
            let expected = Data()
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willProduce { _, _ in RESTServiceStreamedResponse(response: HTTPResponse(status: .ok), body: HTTPBody(), url: url) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

            let actual = try await sut.download(url, to: destination).execute()

            #expect(actual.fileURL == destination)
            #expect(FileManager.default.contents(atPath: destination.path) == expected)
        }
    }

    @Test("A 4xx throws HTTPClientError with its body, and the destination keeps what it held, with nothing else left")
    func clientErrorWritesNothing() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/export")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let destination = directory.appendingPathComponent("export.csv")
            let previous = Data("yesterday's export".utf8)
            try previous.write(to: destination)
            let expected = HTTPClientError.notFound
            let expectedData = Data(#"{"title":"Not Found"}"#.utf8)
            let expectedFiles: [String] = ["export.csv"]
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willProduce { _, _ in RESTServiceStreamedResponse(response: HTTPResponse(status: .notFound), body: HTTPBody(Data(#"{"title":"Not Found"}"#.utf8)), url: url) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

            func execute() async throws {
                _ = try await sut.download(url, to: destination).execute()
            }

            let actual = await #expect(throws: HTTPClientError.self) { try await execute() }
            #expect(actual == expected)
            #expect(actual?.data == expectedData)
            #expect(FileManager.default.contents(atPath: destination.path) == previous)
            #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path) == expectedFiles)
        }
    }

    @Test("A 304 writes nothing, and gives the response with no file")
    func notModifiedWritesNothing() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/export")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let destination = directory.appendingPathComponent("export.csv")
            let previous = Data("the copy still current".utf8)
            try previous.write(to: destination)
            let expected = RESTServiceDownloadResponse(response: HTTPResponse(status: .notModified), url: url, fileURL: nil)
            let expectedFiles: [String] = ["export.csv"]
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willProduce { _, _ in RESTServiceStreamedResponse(response: HTTPResponse(status: .notModified), body: HTTPBody(), url: url) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

            let actual = try await sut.download(url, to: destination).execute()

            #expect(actual == expected)
            #expect(FileManager.default.contents(atPath: destination.path) == previous)
            #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path) == expectedFiles)
        }
    }

    @Test("A connection lost partway through the body throws transportFailed(connectionLost), and the destination keeps what it held, with nothing else left")
    func connectionLostWritesNothing() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/export")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let destination = directory.appendingPathComponent("export.csv")
            let previous = Data("yesterday's export".utf8)
            try previous.write(to: destination)
            let expected = RESTServiceError.transportFailed(.connectionLost, request: HTTPRequest(method: .get, url: url, headerFields: [.userAgent: "RESTService"]))
            let expectedFiles: [String] = ["export.csv"]
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willProduce { _, _ in
                    RESTServiceStreamedResponse(
                        response: HTTPResponse(status: .ok),
                        body: HTTPBody(AsyncThrowingStream<ArraySlice<UInt8>, any Error> { feed in
                            feed.yield(ArraySlice("first,".utf8))
                            feed.finish(throwing: TransportFailure.connectionLost)
                        }, length: .known(12)),
                        url: url
                    )
                }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

            func execute() async throws {
                _ = try await sut.download(url, to: destination).execute()
            }

            await #expect(throws: expected) { try await execute() }
            #expect(FileManager.default.contents(atPath: destination.path) == previous)
            #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path) == expectedFiles)
        }
    }

    @Test("Cancelling partway through the body throws CancellationError, and removes what was written")
    func cancellingRemovesPartialFile() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/export")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let destination = directory.appendingPathComponent("export.csv")
            let expectedFiles: [String] = []
            let (chunks, feed) = AsyncThrowingStream.makeStream(of: ArraySlice<UInt8>.self)
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willReturn(RESTServiceStreamedResponse(response: HTTPResponse(status: .ok), body: HTTPBody(chunks, length: .known(12)), url: url))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))
            let work = sut.download(url, to: destination)
            var events = work.transferEvents().makeAsyncIterator()
            feed.yield(ArraySlice("first,".utf8))
            // The first chunk's progress is reported once it has been read, and the download writes
            // each chunk it reads.
            _ = try await events.next()

            work.cancel()

            func nextEvent() async throws {
                _ = try await events.next()
            }
            await #expect(throws: CancellationError.self) { try await nextEvent() }
            #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path) == expectedFiles)
        }
    }

    @Test("Work cancelled as the body's last byte arrives throws CancellationError, and the destination keeps what it held, with nothing else left")
    func cancellingAtTheEndKeepsDestination() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/export")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let destination = directory.appendingPathComponent("export.csv")
            let previous = Data("yesterday's export".utf8)
            try previous.write(to: destination)
            let expectedFiles: [String] = ["export.csv"]
            let transport = MockRESTServiceTransport()
            // The body cancels the task reading it as it ends, after the last byte has been
            // written, so the download is cancelled with the whole body on disk and not yet moved.
            given(transport)
                .stream(.any, body: .any)
                .willProduce { _, _ in
                    let sent = Mutex(false)
                    let chunks = AsyncThrowingStream<ArraySlice<UInt8>, any Error> {
                        guard sent.withLock({ $0 }) else {
                            sent.withLock { $0 = true }
                            return ArraySlice("today's export".utf8)
                        }
                        withUnsafeCurrentTask { $0?.cancel() }
                        return nil
                    }
                    return RESTServiceStreamedResponse(response: HTTPResponse(status: .ok), body: HTTPBody(chunks, length: .known(14)), url: url)
                }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

            func execute() async throws {
                _ = try await sut.download(url, to: destination).execute()
            }

            await #expect(throws: CancellationError.self) { try await execute() }
            #expect(FileManager.default.contents(atPath: destination.path) == previous)
            #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path) == expectedFiles)
        }
    }

    @Test("A destination whose directory doesn't exist throws fileWriteUnknown, and nothing is sent")
    func missingDirectory() async throws {
        await withTestContainer {
            let url = #URL("https://example.com/export")
            let destination = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("export.csv")
            let expected = FileTransferError.fileWriteUnknown
            let transport = MockRESTServiceTransport()
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

            func execute() async throws {
                _ = try await sut.download(url, to: destination).execute()
            }

            await #expect(throws: expected) { try await execute() }
            verify(transport).stream(.any, body: .any).called(.never)
        }
    }

    @Test("A destination that isn't a file URL throws fileWriteUnknown, and nothing is sent")
    func notAFileURL() async throws {
        await withTestContainer {
            let url = #URL("https://example.com/export")
            let destination = #URL("https://example.com/export.csv")
            let expected = FileTransferError.fileWriteUnknown
            let transport = MockRESTServiceTransport()
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

            func execute() async throws {
                _ = try await sut.download(url, to: destination).execute()
            }

            await #expect(throws: expected) { try await execute() }
            verify(transport).stream(.any, body: .any).called(.never)
        }
    }

    @Test("A directory at the destination throws fileWriteUnknown once the body has arrived, and is left as it was")
    func directoryAtDestination() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/export")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            let destination = directory.appendingPathComponent("export")
            try FileManager.default.createDirectory(at: destination.appendingPathComponent("inside"), withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let expected = FileTransferError.fileWriteUnknown
            let expectedFiles: [String] = ["export"]
            let expectedInside: [String] = ["inside"]
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willProduce { _, _ in RESTServiceStreamedResponse(response: HTTPResponse(status: .ok), body: HTTPBody(Data("body".utf8)), url: url) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

            func execute() async throws {
                _ = try await sut.download(url, to: destination).execute()
            }

            await #expect(throws: expected) { try await execute() }
            #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path) == expectedFiles)
            #expect(try FileManager.default.contentsOfDirectory(atPath: destination.path) == expectedInside)
        }
    }
}
