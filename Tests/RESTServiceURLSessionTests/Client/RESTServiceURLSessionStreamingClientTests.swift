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

@Suite("RESTServiceURLSession: streamed requests through the production client", .timeLimit(.minutes(1)))
struct RESTServiceURLSessionStreamingClientTests {
    @Test("A streamed GET gives the consumer the body the session delivers, and a streamed upload sends its body whole")
    func streamedDownloadAndUpload() async throws {
        try await withTestContainer {
            let download = #URL("https://example.com/export")
            let upload = #URL("https://example.com/uploads")
            let expectedDownload = Data("first,second".utf8)
            let expectedUploads: [Data] = [Data(), Data("part one,part two".utf8)]
            let session = URLSession.stubbed(
                NetworkStub(download, respond: StubbedResponse(), inChunks: [StubbedChunk(Data("first,".utf8)), StubbedChunk(Data("second".utf8))]),
                NetworkStub(upload, method: .post, respond: StubbedResponse(status: .created), inChunks: [])
            )
            Container.RESTServiceURLSessionTransport.useProduction()
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))
            let body = HTTPBody(AsyncStream { feed in
                feed.yield(ArraySlice("part one,".utf8))
                feed.yield(ArraySlice("part two".utf8))
                feed.finish()
            }, length: .unknown)

            let actualDownload = try await sut.streamRequest(download) { streamed in
                var received = Data()
                for try await chunk in streamed.body {
                    received.append(contentsOf: chunk)
                }
                return received
            }
            .execute()
            try await sut.streamRequest(upload, method: .post, body: body) { _ in () }.execute()

            #expect(actualDownload == expectedDownload)
            #expect(session.receivedBodies == expectedUploads)
        }
    }

    @Test("A 4xx with a streamed body throws HTTPClientError carrying the body")
    func clientErrorCarriesStreamedBody() async throws {
        await withTestContainer {
            let url = #URL("https://example.com/export")
            let expected = HTTPClientError.notFound
            let expectedData = Data(#"{"title":"Not Found"}"#.utf8)
            let session = URLSession.stubbed(
                NetworkStub(url, respond: StubbedResponse(status: .notFound), inChunks: [StubbedChunk(Data(#"{"title":"#.utf8)), StubbedChunk(Data(#""Not Found"}"#.utf8))])
            )
            Container.RESTServiceURLSessionTransport.useProduction()
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))

            func execute() async throws {
                try await sut.streamRequest(url) { _ in () }.execute()
            }
            let actual = await #expect(throws: HTTPClientError.self) { try await execute() }

            #expect(actual == expected)
            #expect(actual?.data == expectedData)
        }
    }

    @Test("A connection lost partway through the body throws transportFailed(connectionLost)")
    func connectionLostPartway() async throws {
        await withTestContainer {
            let url = #URL("https://example.com/export")
            let expected = RESTServiceError.transportFailed(.connectionLost, request: HTTPRequest(method: .get, url: url, headerFields: [.userAgent: "RESTService"]))
            let session = URLSession.stubbed(
                NetworkStub(url, respond: StubbedResponse(), inChunks: [StubbedChunk(Data("first,".utf8))], thenFail: URLError(.networkConnectionLost))
            )
            Container.RESTServiceURLSessionTransport.useProduction()
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))

            func execute() async throws {
                try await sut.streamRequest(url) { streamed in
                    for try await _ in streamed.body {}
                }
                .execute()
            }

            await #expect(throws: expected) { try await execute() }
        }
    }

    @Test("Cancelling the work partway through the body stops the session loading it, and throws CancellationError")
    func cancellingTheWorkStopsTheTransfer() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/export")
            let secondGate = ResponseGate()
            let session = URLSession.stubbed(
                NetworkStub(url, respond: StubbedResponse(headerFields: [.contentType: "application/json"]), inChunks: [StubbedChunk(Data("first,".utf8)), StubbedChunk(Data("second".utf8), heldBy: secondGate)])
            )
            Container.RESTServiceURLSessionTransport.useProduction()
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))
            let firstSeen = SingleValueSubject<Void>()
            let work = sut.streamRequest(url) { streamed in
                for try await _ in streamed.body {
                    try? firstSeen.send()
                }
            }
            let execution = Task { try await work.execute() }
            try await secondGate.requestReceived()
            // On Apple platforms the consumer gets the first piece before the second's gate
            // opens; the stated Content-Type keeps URLSession from holding a short piece back to
            // sniff the type. On Linux the body is collected before the consumer runs, so the work is
            // still waiting for the answer, and cancelling it there is the rule.
            #if canImport(Darwin)
            try await firstSeen.execute()
            #endif

            work.cancel()

            func awaitExecution() async throws {
                try await execution.value
            }
            await #expect(throws: CancellationError.self) { try await awaitExecution() }
            try await secondGate.requestStopped()
        }
    }
}
