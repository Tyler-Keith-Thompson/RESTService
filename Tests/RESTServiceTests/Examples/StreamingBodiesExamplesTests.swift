// The examples of the "Streaming bodies" article, verbatim, so the article cannot drift from the
// code.

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Logging
import RESTService
import RESTServiceTestSupport
import RESTServiceURLSession
import Testing
import URLMacro

// Streaming bodies, Overview: from here to the end of `downloadExport(from:to:with:)`.
func downloadExport(from url: URL, to file: FileHandle, with client: any RESTService) async throws -> Int {
    try await client.streamRequest(url) { streamed in
        var written = 0
        for try await chunk in streamed.body {
            try file.write(contentsOf: chunk)
            written += chunk.count
        }
        return written
    }
    .execute()
}

// Streaming bodies, Sending a body as you produce it: from here to the end of
// `uploadRecording(_:byteCount:to:with:)`.
func uploadRecording(_ chunks: AsyncStream<ArraySlice<UInt8>>, byteCount: Int64, to url: URL, with client: any RESTService) async throws -> HTTPResponse.Status {
    let body = HTTPBody(chunks, length: .known(byteCount), iterationBehavior: .single)
    return try await client.streamRequest(url, method: .put, body: body) { streamed in
        streamed.response.status
    }
    .execute()
}

/// The error `downloadOrExplain(from:to:with:)` throws, which the article leaves to the reader.
struct ExportRefused: Error, Equatable {
    let status: HTTPResponse.Status
    let title: String?
}

// Streaming bodies, Error statuses: from here to the end of `downloadOrExplain(from:to:with:)`.
func downloadOrExplain(from url: URL, to file: FileHandle, with client: any RESTService) async throws -> Int {
    do {
        return try await downloadExport(from: url, to: file, with: client)
    } catch let error as any HTTPError {
        let problem = try error.problemDetails()
        throw ExportRefused(status: error.status, title: problem?.title)
    }
}

@Suite("Article examples: streaming bodies", .timeLimit(.minutes(1)))
struct StreamingBodiesExamplesTests {
    @Test("Overview: the export's chunks are written to the file as they arrive, and the work gives the bytes written")
    func downloadWritesChunks() async throws {
        try await withTestContainer {
            let url = #URL("https://api.example.com/export")
            let expectedContents = Data("first,second".utf8)
            let expectedWritten: Int = 12
            let session = URLSession.stubbed(
                NetworkStub(url, respond: StubbedResponse(), inChunks: [StubbedChunk(Data("first,".utf8)), StubbedChunk(Data("second".utf8))])
            )
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let client = Container.RESTService(RESTServiceConfiguration(session: session))
            let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
            #expect(FileManager.default.createFile(atPath: path, contents: nil))
            defer { try? FileManager.default.removeItem(atPath: path) }
            let file = try #require(FileHandle(forWritingAtPath: path))

            let actualWritten = try await downloadExport(from: url, to: file, with: client)
            try file.close()

            let actualContents = FileManager.default.contents(atPath: path)
            #expect(actualWritten == expectedWritten)
            #expect(actualContents == expectedContents)
        }
    }

    @Test("Sending a body as you produce it: the recording's chunks arrive whole, and the work gives the status")
    func uploadSendsChunks() async throws {
        try await withTestContainer {
            let url = #URL("https://api.example.com/recordings/1")
            let expectedStatus: HTTPResponse.Status = .created
            let expectedBodies: [Data] = [Data("part one,part two".utf8)]
            let session = URLSession.stubbed(NetworkStub(url, method: .put, respond: StubbedResponse(status: .created), inChunks: []))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let client = Container.RESTService(RESTServiceConfiguration(session: session))
            let chunks = AsyncStream { feed in
                feed.yield(ArraySlice("part one,".utf8))
                feed.yield(ArraySlice("part two".utf8))
                feed.finish()
            }

            let actual = try await uploadRecording(chunks, byteCount: 17, to: url, with: client)

            #expect(actual == expectedStatus)
            #expect(session.receivedBodies == expectedBodies)
        }
    }

    @Test("Error statuses: a 403 with a problem description throws the caller's error with its title, and nothing is written")
    func errorStatusExplains() async throws {
        try await withTestContainer {
            let url = #URL("https://api.example.com/export")
            let expected = ExportRefused(status: .forbidden, title: "Export disabled")
            let expectedContents = Data()
            let session = URLSession.stubbed(
                NetworkStub(
                    url,
                    respond: StubbedResponse(status: .forbidden, headerFields: [.contentType: "application/problem+json"]),
                    inChunks: [StubbedChunk(Data(#"{"title":"#.utf8)), StubbedChunk(Data(#""Export disabled"}"#.utf8))]
                )
            )
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let client = Container.RESTService(RESTServiceConfiguration(session: session))
            let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
            #expect(FileManager.default.createFile(atPath: path, contents: nil))
            defer { try? FileManager.default.removeItem(atPath: path) }
            let file = try #require(FileHandle(forWritingAtPath: path))

            func download() async throws {
                _ = try await downloadOrExplain(from: url, to: file, with: client)
            }

            await #expect(throws: expected) { try await download() }
            try file.close()
            #expect(FileManager.default.contents(atPath: path) == expectedContents)
        }
    }

    @Test("Failures and cancellation: cancelling the task downloading the export throws CancellationError")
    func cancellingStopsTheDownload() async throws {
        try await withTestContainer {
            let url = #URL("https://api.example.com/export")
            let gate = ResponseGate()
            let session = URLSession.stubbed(
                NetworkStub(url, respond: StubbedResponse(), inChunks: [StubbedChunk(Data("first,".utf8)), StubbedChunk(Data("second".utf8), heldBy: gate)])
            )
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let client = Container.RESTService(RESTServiceConfiguration(session: session))
            let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
            #expect(FileManager.default.createFile(atPath: path, contents: nil))
            defer { try? FileManager.default.removeItem(atPath: path) }
            let file = try #require(FileHandle(forWritingAtPath: path))

            // Streaming bodies, Failures and cancellation: from here to `download.cancel()`.
            let download = Task {
                try await downloadExport(from: url, to: file, with: client)
            }
            // Later, when the person taps Cancel:
            download.cancel()

            func awaitDownload() async throws {
                _ = try await download.value
            }
            await #expect(throws: CancellationError.self) { try await awaitDownload() }
            try file.close()
        }
    }
}
