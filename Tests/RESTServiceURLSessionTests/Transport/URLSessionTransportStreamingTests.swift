// The streamed half of the transport contract, run against the URLSession transport called
// directly over a stubbed session. On Apple platforms each piece of the body reaches the reader as
// the stub delivers it, and the request's body is read as it is sent; on Linux,
// swift-corelibs-foundation can't stream either for a session it didn't make, so the transport
// collects both, and the tests that need a piece to arrive alone run on Apple platforms only.

import Afluent
import DependencyInjection
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import HTTPTypes
import RESTService
import RESTServiceTestSupport
import RESTServiceURLSession
import Testing
import URLMacro

@Suite("URLSession transport: streamed bodies", .timeLimit(.minutes(1)))
struct URLSessionTransportStreamingTests {
    @Test("The answer carries the response's status, header fields and URL, and its body arrives in the order it was sent")
    func answerCarriesResponseAndBody() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/export")
            let field = try #require(HTTPField.Name("X-Contract"))
            let expectedStatus: HTTPResponse.Status = .ok
            let expectedFieldValue: String = "answered"
            let expectedURL = url
            let expectedBody = Data("first,second".utf8)
            let session = URLSession.stubbed(
                NetworkStub(url, respond: StubbedResponse(headerFields: [field: "answered"]), inChunks: [StubbedChunk(Data("first,".utf8)), StubbedChunk(Data("second".utf8))])
            )
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTServiceURLSessionTransport()(session)

            let streamed = try await sut.stream(HTTPRequest(method: .get, url: url), body: nil)
            var actualBody = Data()
            for try await chunk in streamed.body {
                actualBody.append(contentsOf: chunk)
            }

            #expect(streamed.response.status == expectedStatus)
            #expect(streamed.response.headerFields[field] == expectedFieldValue)
            #expect(streamed.url == expectedURL)
            #expect(actualBody == expectedBody)
        }
    }

    #if canImport(Darwin)
    @Test("A piece of the body reaches the reader before the next one is sent")
    func pieceArrivesBeforeTheNextIsSent() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/export")
            let expectedFirst = Data("first,".utf8)
            let expectedBody = Data("first,second".utf8)
            let secondGate = ResponseGate()
            let session = URLSession.stubbed(
                NetworkStub(url, respond: StubbedResponse(headerFields: [.contentType: "application/json"]), inChunks: [StubbedChunk(expectedFirst), StubbedChunk(Data("second".utf8), heldBy: secondGate)])
            )
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTServiceURLSessionTransport()(session)

            let streamed = try await sut.stream(HTTPRequest(method: .get, url: url), body: nil)
            var chunks = streamed.body.makeAsyncIterator()
            let actualFirst = try await chunks.next().map { Data($0) }
            secondGate.open()
            var actualBody = actualFirst ?? Data()
            while let chunk = try await chunks.next() {
                actualBody.append(contentsOf: chunk)
            }

            #expect(actualFirst == expectedFirst)
            #expect(actualBody == expectedBody)
        }
    }
    #endif

    @Test("An empty body arrives with no bytes")
    func emptyBodyHasNoBytes() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/export")
            let expected = Data()
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(), inChunks: []))
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTServiceURLSessionTransport()(session)

            let streamed = try await sut.stream(HTTPRequest(method: .get, url: url), body: nil)
            var actual = Data()
            for try await chunk in streamed.body {
                actual.append(contentsOf: chunk)
            }

            #expect(actual == expected)
        }
    }

    @Test("An error status is an answer like any other, with its body")
    func errorStatusIsAnswer() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/export")
            let expectedStatus: HTTPResponse.Status = .notFound
            let expectedBody = Data("problem".utf8)
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(status: .notFound), inChunks: [StubbedChunk(expectedBody)]))
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTServiceURLSessionTransport()(session)

            let streamed = try await sut.stream(HTTPRequest(method: .get, url: url), body: nil)
            var actualBody = Data()
            for try await chunk in streamed.body {
                actualBody.append(contentsOf: chunk)
            }

            #expect(streamed.response.status == expectedStatus)
            #expect(actualBody == expectedBody)
        }
    }

    @Test("A connection lost partway through the body throws connectionLost")
    func connectionLostPartwayIsConnectionLost() async throws {
        await withTestContainer {
            let url = #URL("https://example.com/export")
            let expected = TransportFailure.connectionLost
            let session = URLSession.stubbed(
                NetworkStub(url, respond: StubbedResponse(), inChunks: [StubbedChunk(Data("first,".utf8))], thenFail: URLError(.networkConnectionLost))
            )
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTServiceURLSessionTransport()(session)

            // On Apple platforms reading the body throws; on Linux, where the body is collected
            // before the answer returns, the answer does.
            func streamAndRead() async throws {
                let streamed = try await sut.stream(HTTPRequest(method: .get, url: url), body: nil)
                for try await _ in streamed.body {}
            }

            await #expect(throws: expected) { try await streamAndRead() }
        }
    }

    @Test("Cancelling the task reading the body stops the session loading it, and throws CancellationError")
    func cancellationStopsLoading() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/export")
            let secondGate = ResponseGate()
            let session = URLSession.stubbed(
                NetworkStub(url, respond: StubbedResponse(headerFields: [.contentType: "application/json"]), inChunks: [StubbedChunk(Data("first,".utf8)), StubbedChunk(Data("second".utf8), heldBy: secondGate)])
            )
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTServiceURLSessionTransport()(session)
            let firstSeen = SingleValueSubject<Void>()
            let reading = Task {
                let streamed = try await sut.stream(HTTPRequest(method: .get, url: url), body: nil)
                for try await _ in streamed.body {
                    try? firstSeen.send()
                }
            }
            try await secondGate.requestReceived()
            // On Apple platforms the reader gets the first piece before the second's gate opens;
            // the stated Content-Type keeps URLSession from holding a short piece back to sniff
            // the type. On Linux the body is collected before the answer returns, so the reader is still
            // waiting for the answer, and cancelling it there is the rule.
            #if canImport(Darwin)
            try await firstSeen.execute()
            #endif

            reading.cancel()

            func awaitReading() async throws {
                try await reading.value
            }
            await #expect(throws: CancellationError.self) { try await awaitReading() }
            try await secondGate.requestStopped()
        }
    }

    #if canImport(Darwin)
    @Test("Releasing the body before its end stops the session loading it")
    func releasingBodyStopsLoading() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/export")
            let secondGate = ResponseGate()
            let session = URLSession.stubbed(
                NetworkStub(url, respond: StubbedResponse(headerFields: [.contentType: "application/json"]), inChunks: [StubbedChunk(Data("first,".utf8)), StubbedChunk(Data("second".utf8), heldBy: secondGate)])
            )
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTServiceURLSessionTransport()(session)

            func readFirstChunkOnly() async throws {
                let streamed = try await sut.stream(HTTPRequest(method: .get, url: url), body: nil)
                var chunks = streamed.body.makeAsyncIterator()
                _ = try await chunks.next()
            }
            try await readFirstChunkOnly()

            try await secondGate.requestStopped()
        }
    }
    #endif

    @Test("A request body read in chunks arrives whole")
    func requestBodyArrivesWhole() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/uploads")
            let expectedBodies: [Data] = [Data("first,second,third".utf8)]
            let session = URLSession.stubbed(NetworkStub(url, method: .post, respond: StubbedResponse(status: .created), inChunks: []))
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTServiceURLSessionTransport()(session)
            let body = HTTPBody(AsyncStream { feed in
                feed.yield(ArraySlice("first,".utf8))
                feed.yield(ArraySlice("second,".utf8))
                feed.yield(ArraySlice("third".utf8))
                feed.finish()
            }, length: .unknown)

            let streamed = try await sut.stream(HTTPRequest(method: .post, url: url), body: body)
            for try await _ in streamed.body {}

            #expect(session.receivedBodies == expectedBodies)
        }
    }

    @Test("An error the request body throws is thrown unchanged")
    func requestBodyErrorIsUnchanged() async throws {
        struct Unreadable: Error, Equatable {}
        await withTestContainer {
            let url = #URL("https://example.com/uploads")
            let expected = Unreadable()
            let session = URLSession.stubbed(NetworkStub(url, method: .post, respond: StubbedResponse(status: .created), inChunks: []))
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTServiceURLSessionTransport()(session)
            let body = HTTPBody(AsyncThrowingStream { feed in
                feed.yield(ArraySlice("first,".utf8))
                feed.finish(throwing: Unreadable())
            }, length: .unknown)

            func streamAndRead() async throws {
                let streamed = try await sut.stream(HTTPRequest(method: .post, url: url), body: body)
                for try await _ in streamed.body {}
            }

            await #expect(throws: expected) { try await streamAndRead() }
        }
    }

    // On Linux the request body is collected before it is sent, so there is no stream to stall.
    #if canImport(Darwin)
    @Test("Cancelling an upload larger than the stream's buffer while the server has stopped reading it ends the task writing the body")
    func cancellingStalledUploadEndsWriting() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/uploads")
            let expectedBodies: [Data] = [Data(repeating: 0x61, count: 1024)]
            let gate = ResponseGate()
            let released = SingleValueSubject<Void>()
            let session = URLSession.stubbed(NetworkStub(url, stallAfterReading: 1024, heldBy: gate))
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTServiceURLSessionTransport()(session)
            let body = HTTPBody(StalledUpload(released: released), length: .unknown, iterationBehavior: .single)
            let uploading = Task {
                let streamed = try await sut.stream(HTTPRequest(method: .post, url: url), body: body)
                for try await _ in streamed.body {}
            }
            try await gate.requestReceived()

            uploading.cancel()

            func awaitUploading() async throws {
                try await uploading.value
            }
            await #expect(throws: CancellationError.self) { try await awaitUploading() }
            try await gate.requestStopped()
            try await released.execute()
            #expect(session.receivedBodies == expectedBodies)
        }
    }
    #endif

    @Test("A 303 answering a streamed POST is followed as a GET without the body")
    func seeOtherIsFollowed() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/uploads")
            let other = #URL("https://example.com/uploads/1")
            let expectedStatus: HTTPResponse.Status = .ok
            let expectedURL = other
            let expectedMethods: [HTTPRequest.Method] = [.post, .get]
            let session = URLSession.stubbed(
                NetworkStub(url, method: .post, redirect: .seeOther, to: other),
                NetworkStub(other, respond: StubbedResponse(), inChunks: [StubbedChunk(Data("created".utf8))])
            )
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTServiceURLSessionTransport()(session)
            let body = HTTPBody(AsyncStream { feed in
                feed.yield(ArraySlice("upload".utf8))
                feed.finish()
            }, length: .unknown)

            let streamed = try await sut.stream(HTTPRequest(method: .post, url: url), body: body)
            for try await _ in streamed.body {}

            #expect(streamed.response.status == expectedStatus)
            #expect(streamed.url == expectedURL)
            #expect(session.receivedRequests.map(\.method) == expectedMethods)
        }
    }

    // On Apple platforms the stub learns how a redirect was decided only from the session's
    // delegate, and the transport refuses this one without asking it, so the stub never delivers
    // the refused redirect there (NetworkStub's redirect initializer says so).
    #if !canImport(Darwin)
    @Test("A 307 answering a streamed POST isn't followed, as it would send the body again, and is the answer")
    func temporaryRedirectIsTheAnswer() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/uploads")
            let other = #URL("https://example.com/elsewhere")
            let expectedStatus: HTTPResponse.Status = .temporaryRedirect
            let expectedMethods: [HTTPRequest.Method] = [.post]
            let session = URLSession.stubbed(
                NetworkStub(url, method: .post, redirect: .temporaryRedirect, to: other),
                NetworkStub(other, method: .post, respond: StubbedResponse())
            )
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTServiceURLSessionTransport()(session)
            let body = HTTPBody(AsyncStream { feed in
                feed.yield(ArraySlice("upload".utf8))
                feed.finish()
            }, length: .unknown)

            let streamed = try await sut.stream(HTTPRequest(method: .post, url: url), body: body)
            for try await _ in streamed.body {}

            #expect(streamed.response.status == expectedStatus)
            #expect(session.receivedRequests.map(\.method) == expectedMethods)
        }
    }
    #endif
}

#if canImport(Darwin)
/// An upload of one 256 KiB chunk, four times the bound pair's 64 KiB buffer, so writing it waits
/// for room a stalled server never makes. Its iterator sends `released` when it is released,
/// which is when the task writing the body has ended; a second read waits until cancelled.
private struct StalledUpload: AsyncSequence, Sendable {
    let released: SingleValueSubject<Void>

    func makeAsyncIterator() -> Iterator {
        Iterator(tracker: Tracker(released: released))
    }

    struct Iterator: AsyncIteratorProtocol {
        let tracker: Tracker
        var sent = false

        mutating func next() async throws -> ArraySlice<UInt8>? {
            guard sent else {
                sent = true
                return ArraySlice(repeating: 0x61, count: 256 * 1024)
            }
            try await SingleValueSubject<Void>().execute()
            return nil
        }
    }

    final class Tracker: Sendable {
        let released: SingleValueSubject<Void>

        init(released: SingleValueSubject<Void>) {
            self.released = released
        }

        deinit {
            try? released.send()
        }
    }
}
#endif
