// Uploads from files and downloads to files through the production client over a stubbed session.
// On Apple platforms the transport streams both bodies, so a download reports each piece as it
// arrives; on Linux it collects them (see `_URLSessionTransport.stream`), so a download reports
// its whole body at once, which the Linux-only test pins.

import Afluent
import DependencyInjection
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import HTTPTypes
import Logging
import RESTServiceTestSupport
import RESTServiceURLSession
import Testing
import URLMacro

@Suite("RESTServiceURLSession: uploads from files and downloads to files", .timeLimit(.minutes(1)))
struct RESTServiceURLSessionFileTransferTests {
    @Test("A file reaches the session byte for byte, reporting progress up to its size")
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
            let expectedStatus: HTTPResponse.Status = .created
            let expectedTotal: Int64 = 200_000
            let session = URLSession.stubbed(NetworkStub(url, method: .post, respond: StubbedResponse(status: .created), inChunks: []))
            Container.RESTServiceURLSessionTransport.useProduction()
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))

            var progress: [TransferProgress] = []
            var status: HTTPResponse.Status?
            for try await event in sut.upload(url, fromFile: file).transferEvents() {
                switch event {
                case .uploadProgress(let value): progress.append(value)
                case .downloadProgress: break
                case .completed(let output): status = output.response.status
                }
            }

            let counts = progress.map(\.completedUnitCount)
            #expect(session.receivedBodies == expectedBodies)
            #expect(status == expectedStatus)
            #expect(zip(counts, counts.dropFirst()).allSatisfy { $0 < $1 })
            #expect(progress.allSatisfy { $0.totalUnitCount == expectedTotal })
            #expect(counts.last == expectedTotal)
        }
    }

    #if canImport(Darwin)
    @Test("A download reports each piece of the body as it arrives, with the Content-Length, and the file holds the body")
    func downloadsFileWithProgress() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/export")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let destination = directory.appendingPathComponent("export.csv")
            let expectedFirst = TransferEvent<RESTServiceDownloadResponse>.downloadProgress(TransferProgress(completedUnitCount: 6, totalUnitCount: 12))
            let expectedSecond = TransferEvent<RESTServiceDownloadResponse>.downloadProgress(TransferProgress(completedUnitCount: 12, totalUnitCount: 12))
            let expectedContents = Data("first,second".utf8)
            let secondGate = ResponseGate()
            // The stated Content-Type keeps URLSession from holding a short piece back to sniff
            // the type.
            let session = URLSession.stubbed(
                NetworkStub(
                    url,
                    respond: StubbedResponse(headerFields: [.contentType: "text/csv", .contentLength: "12"]),
                    inChunks: [StubbedChunk(Data("first,".utf8)), StubbedChunk(Data("second".utf8), heldBy: secondGate)]
                )
            )
            Container.RESTServiceURLSessionTransport.useProduction()
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))
            var events = sut.download(url, to: destination).transferEvents().makeAsyncIterator()

            let actualFirst = try await events.next()
            secondGate.open()
            let actualSecond = try await events.next()
            let actualLast = try await events.next()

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
    #else
    @Test("On Linux the session's body is collected before it is read, so a download reports it whole, once, and the file holds it")
    func downloadsFileWholeOnLinux() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/export")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let destination = directory.appendingPathComponent("export.csv")
            let expectedProgress: [TransferProgress] = [TransferProgress(completedUnitCount: 12, totalUnitCount: 12)]
            let expectedContents = Data("first,second".utf8)
            let session = URLSession.stubbed(
                NetworkStub(
                    url,
                    respond: StubbedResponse(headerFields: [.contentType: "text/csv", .contentLength: "12"]),
                    inChunks: [StubbedChunk(Data("first,".utf8)), StubbedChunk(Data("second".utf8))]
                )
            )
            Container.RESTServiceURLSessionTransport.useProduction()
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))

            var progress: [TransferProgress] = []
            var download: RESTServiceDownloadResponse?
            for try await event in sut.download(url, to: destination).transferEvents() {
                switch event {
                case .uploadProgress: break
                case .downloadProgress(let value): progress.append(value)
                case .completed(let output): download = output
                }
            }

            #expect(progress == expectedProgress)
            #expect(download?.fileURL == destination)
            #expect(FileManager.default.contents(atPath: destination.path) == expectedContents)
        }
    }
    #endif

    @Test("A connection lost partway through a download throws transportFailed(connectionLost), and the destination keeps what it held, with nothing else left")
    func connectionLostDuringDownload() async throws {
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
            let session = URLSession.stubbed(
                NetworkStub(url, respond: StubbedResponse(), inChunks: [StubbedChunk(Data("first,".utf8))], thenFail: URLError(.networkConnectionLost))
            )
            Container.RESTServiceURLSessionTransport.useProduction()
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))

            func execute() async throws {
                _ = try await sut.download(url, to: destination).execute()
            }

            await #expect(throws: expected) { try await execute() }
            #expect(FileManager.default.contents(atPath: destination.path) == previous)
            #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path) == expectedFiles)
        }
    }

    @Test("A connection lost once the upload was sent throws transportFailed(connectionLost), and the file is left as it was")
    func connectionLostDuringUpload() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/uploads")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let file = directory.appendingPathComponent("recording.bin")
            let contents = Data(repeating: 3, count: 100_000)
            try contents.write(to: file)
            let expected = RESTServiceError.transportFailed(.connectionLost, request: HTTPRequest(method: .post, url: url, headerFields: [.userAgent: "RESTService"]))
            let session = URLSession.stubbed(NetworkStub(url, method: .post, fail: URLError(.networkConnectionLost)))
            Container.RESTServiceURLSessionTransport.useProduction()
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))

            func execute() async throws {
                _ = try await sut.upload(url, fromFile: file).execute()
            }

            await #expect(throws: expected) { try await execute() }
            #expect(FileManager.default.contents(atPath: file.path) == contents)
        }
    }

    @Test("A 404 to a download throws HTTPClientError with its body, and the destination keeps what it held, with nothing else left")
    func clientErrorDuringDownload() async throws {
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
            let session = URLSession.stubbed(
                NetworkStub(url, respond: StubbedResponse(status: .notFound, headerFields: [.contentType: "application/problem+json"], body: Data(#"{"title":"Not Found"}"#.utf8)))
            )
            Container.RESTServiceURLSessionTransport.useProduction()
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))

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

    @Test("Cancelling a download partway stops the session loading it, throws CancellationError and leaves no file")
    func cancellingDownload() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/export")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let destination = directory.appendingPathComponent("export.csv")
            let expectedFiles: [String] = []
            let secondGate = ResponseGate()
            let session = URLSession.stubbed(
                NetworkStub(url, respond: StubbedResponse(headerFields: [.contentType: "text/csv"]), inChunks: [StubbedChunk(Data("first,".utf8)), StubbedChunk(Data("second".utf8), heldBy: secondGate)])
            )
            Container.RESTServiceURLSessionTransport.useProduction()
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))
            let firstSeen = SingleValueSubject<Void>()
            let iteration = Task {
                for try await _ in sut.download(url, to: destination).transferEvents() {
                    try? firstSeen.send()
                }
            }
            try await secondGate.requestReceived()
            // On Apple platforms the first piece's progress arrives before the second's gate
            // opens. On Linux the body is collected before it is read, so the download is still
            // waiting for the answer, and cancelling it there is the rule.
            #if canImport(Darwin)
            try await firstSeen.execute()
            #endif

            iteration.cancel()

            func awaitIteration() async throws {
                try await iteration.value
            }
            await #expect(throws: CancellationError.self) { try await awaitIteration() }
            try await secondGate.requestStopped()
            #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path) == expectedFiles)
        }
    }
}
