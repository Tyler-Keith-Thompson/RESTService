// The examples of the "Uploading and downloading files" article, verbatim, so the article cannot
// drift from the code.

import Afluent
import DependencyInjection
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import HTTPTypes
import Logging
import Mockable
import RESTService
import RESTServiceTestSupport
import RESTServiceURLSession
import Testing
import URLMacro

// Uploading and downloading files, Overview: from here to the end of `uploadPhoto(at:to:with:)`.
func uploadPhoto(at file: URL, to url: URL, with client: any RESTService) async throws -> RESTServiceResponse {
    try await client.upload(url, method: .put, fromFile: file).execute()
}

// Uploading and downloading files, Overview: from here to the end of
// `downloadReport(from:to:with:)`.
func downloadReport(from url: URL, to file: URL, with client: any RESTService) async throws -> RESTServiceDownloadResponse {
    try await client.download(url, to: file).execute()
}

// Uploading and downloading files, Showing progress: from here to the end of
// `reportDownload(from:to:with:)`.
enum ReportDownload: Equatable {
    case downloading(fractionCompleted: Double?)
    case downloaded(URL)
    case notModified
}

func reportDownload(from url: URL, to file: URL, with client: any RESTService) -> some AsyncSequence<ReportDownload, any Error> {
    client.download(url, to: file).transferEvents().map { event in
        switch event {
        case .uploadProgress: .downloading(fractionCompleted: nil)
        case .downloadProgress(let progress): .downloading(fractionCompleted: progress.fractionCompleted)
        case .completed(let download): download.fileURL.map(ReportDownload.downloaded) ?? .notModified
        }
    }
}

@Suite("Article examples: uploading and downloading files", .timeLimit(.minutes(1)))
struct TransferringFilesExamplesTests {
    @Test("Overview: the photo reaches the session byte for byte, and the work gives the response")
    func uploadSendsFile() async throws {
        try await withTestContainer {
            let url = #URL("https://api.example.com/photos/1")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let file = directory.appendingPathComponent("photo.jpg")
            let contents = Data((0 ..< 100_000).map { UInt8(truncatingIfNeeded: $0) })
            try contents.write(to: file)
            let expectedStatus: HTTPResponse.Status = .created
            let expectedBodies: [Data] = [contents]
            let session = URLSession.stubbed(NetworkStub(url, method: .put, respond: StubbedResponse(status: .created)))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let client = Container.RESTService(RESTServiceConfiguration(session: session))

            let actual = try await uploadPhoto(at: file, to: url, with: client)

            #expect(actual.response.status == expectedStatus)
            #expect(session.receivedBodies == expectedBodies)
        }
    }

    @Test("Overview: the report is written to the file, and the work names it")
    func downloadWritesFile() async throws {
        try await withTestContainer {
            let url = #URL("https://api.example.com/reports/1")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let file = directory.appendingPathComponent("report.pdf")
            let expectedContents = Data("first,second".utf8)
            let session = URLSession.stubbed(
                NetworkStub(url, respond: StubbedResponse(), inChunks: [StubbedChunk(Data("first,".utf8)), StubbedChunk(Data("second".utf8))])
            )
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let client = Container.RESTService(RESTServiceConfiguration(session: session))

            let actual = try await downloadReport(from: url, to: file, with: client)

            #expect(actual.fileURL == file)
            #expect(FileManager.default.contents(atPath: file.path) == expectedContents)
        }
    }

    @Test("Showing progress: the states are the progress of the report's body, then the file")
    func progressMapsToStates() async throws {
        try await withTestContainer {
            let url = #URL("https://api.example.com/reports/1")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let file = directory.appendingPathComponent("report.pdf")
            let expected: [ReportDownload] = [.downloading(fractionCompleted: 1), .downloaded(file)]
            let session = URLSession.stubbed(
                NetworkStub(url, respond: StubbedResponse(headerFields: [.contentType: "application/pdf", .contentLength: "12"]), inChunks: [StubbedChunk(Data("first,second".utf8))])
            )
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let client = Container.RESTService(RESTServiceConfiguration(session: session))

            var actual: [ReportDownload] = []
            for try await state in reportDownload(from: url, to: file, with: client) {
                actual.append(state)
            }

            #expect(actual == expected)
        }
    }

    @Test("Showing progress: a 304 leaves the file in place, and the states end with notModified")
    func notModifiedState() async throws {
        try await withTestContainer {
            let url = #URL("https://api.example.com/reports/1")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let file = directory.appendingPathComponent("report.pdf")
            let previous = Data("the current report".utf8)
            try previous.write(to: file)
            let expected: [ReportDownload] = [.notModified]
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(status: .notModified)))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let client = Container.RESTService(RESTServiceConfiguration(session: session))

            var actual: [ReportDownload] = []
            for try await state in reportDownload(from: url, to: file, with: client) {
                actual.append(state)
            }

            #expect(actual == expected)
            #expect(FileManager.default.contents(atPath: file.path) == previous)
        }
    }

    @Test("Testing code that transfers files: a mock client stubbed for download answers one with no file written")
    func mockAnswersDownload() async throws {
        try await withTestContainer {
            let url = #URL("https://api.example.com/reports/1")
            // Never written: the mock answers without touching the disk.
            let file = URL(fileURLWithPath: "/nonexistent/report.pdf")
            // Testing code that transfers files: from here to the end of the stub.
            let download = RESTServiceDownloadResponse(response: HTTPResponse(status: .ok), url: url, fileURL: file)
            let mock = MockRESTService()
            given(mock)
                .download(.any, method: .any, to: .any, requestModifier: .any)
                .willProduce { _, _, _, _ in DeferredTask { download }.eraseToAnyUnitOfWork() }
            // The stub ends here.
            Container.RESTService.register { _ in mock }
            let client = Container.RESTService(RESTServiceConfiguration(transport: MockRESTServiceTransport()))
            let expected = download

            let actual = try await downloadReport(from: url, to: file, with: client)

            #expect(actual == expected)
            verify(mock).download(.value(url), method: .value(.get), to: .value(file), requestModifier: .any).called(.once)
        }
    }
}
