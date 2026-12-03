// The streamed spelling over a mocked transport, whose body is a stream the test feeds: the
// consumer gets the head and each chunk as the transport hands it on, error statuses throw with
// their body's first 1 MiB, HEAD has no body, failures partway are the client's errors, and the
// transfer lasts only as long as the work. The transports' own suites run the same rules over a
// stubbed session and a real socket.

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

@Suite("RESTService: streamed requests", .timeLimit(.minutes(1)))
struct RESTServiceStreamRequestTests {
    @Test("The consumer gets the response's status, header fields and URL, and each chunk as the transport hands it on")
    func consumerGetsHeadAndChunksAsTheyArrive() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/export")
            let answered = #URL("https://cdn.example.com/export")
            let expectedStatus: HTTPResponse.Status = .ok
            let expectedETag: String = #""v1""#
            let expectedURL = answered
            let expectedFirst = ArraySlice("first,".utf8)
            let expectedChunks: [ArraySlice<UInt8>] = [ArraySlice("first,".utf8), ArraySlice("second".utf8)]
            let (chunks, feed) = AsyncThrowingStream.makeStream(of: ArraySlice<UInt8>.self)
            let firstSeen = SingleValueSubject<ArraySlice<UInt8>>()
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willReturn(RESTServiceStreamedResponse(
                    response: HTTPResponse(status: .ok, headerFields: [.eTag: expectedETag]),
                    body: HTTPBody(chunks, length: .unknown),
                    url: answered
                ))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))
            let execution = Task {
                try await sut.streamRequest(url) { streamed in
                    var received: [ArraySlice<UInt8>] = []
                    for try await chunk in streamed.body {
                        if received.isEmpty {
                            try? firstSeen.send(chunk)
                        }
                        received.append(chunk)
                    }
                    return (streamed.response, streamed.url, received)
                }
                .execute()
            }

            feed.yield(ArraySlice("first,".utf8))
            let actualFirst = try await firstSeen.execute()
            feed.yield(ArraySlice("second".utf8))
            feed.finish()
            let actual = try await execution.value

            #expect(actualFirst == expectedFirst)
            #expect(actual.0.status == expectedStatus)
            #expect(actual.0.headerFields[.eTag] == expectedETag)
            #expect(actual.1 == expectedURL)
            #expect(actual.2 == expectedChunks)
        }
    }

    @Test("An empty body gives the consumer no chunks")
    func emptyBodyHasNoChunks() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/export")
            let expected: [ArraySlice<UInt8>] = []
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willReturn(RESTServiceStreamedResponse(response: HTTPResponse(status: .ok), body: HTTPBody(), url: url))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

            let actual = try await sut.streamRequest(url) { streamed in
                var received: [ArraySlice<UInt8>] = []
                for try await chunk in streamed.body {
                    received.append(chunk)
                }
                return received
            }
            .execute()

            #expect(actual == expected)
        }
    }

    @Test("The request sent is built as a buffered one is, with the modifier's changes, and the body is handed to the transport unchanged")
    func requestAndBodyReachTransport() async throws {
        try await withTestContainer {
            let url = #URL("uploads")
            let traceName = try #require(HTTPField.Name("X-Trace"))
            let body = HTTPBody(Data("upload".utf8))
            let expectedRequest = HTTPRequest(
                method: .put,
                scheme: "https",
                authority: "api.example.com",
                path: "/v1/uploads",
                headerFields: [.accept: "application/json", .userAgent: "RESTService", traceName: "abc"]
            )
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willReturn(RESTServiceStreamedResponse(response: HTTPResponse(status: .created), body: HTTPBody(), url: #URL("https://api.example.com/v1/uploads")))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let configuration = RESTServiceConfiguration(baseURL: #URL("https://api.example.com/v1/"), headerFields: [.accept: "application/json"], transport: transport)
            let sut = Container.RESTService(configuration)

            _ = try await sut.streamRequest(url, method: .put, body: body, requestModifier: {
                var request = $0
                request.headerFields[traceName] = "abc"
                return request
            }) { _ in () }
            .execute()

            verify(transport).stream(.value(expectedRequest), body: .value(body)).called(.once)
            verify(transport).send(.any, body: .any).called(.never)
        }
    }

    @Test("A 4xx throws HTTPClientError carrying the streamed body, and the consumer never runs")
    func clientErrorThrowsWithBody() async throws {
        await withTestContainer {
            let url = #URL("https://example.com/export")
            let expected = HTTPClientError.notFound
            let expectedData = Data(#"{"title":"Not Found"}"#.utf8)
            let expectedConsumerRuns: Int = 0
            let consumerRuns = Mutex(0)
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willReturn(RESTServiceStreamedResponse(
                    response: HTTPResponse(status: .notFound),
                    body: HTTPBody(AsyncStream { feed in
                        feed.yield(ArraySlice(#"{"title":"#.utf8))
                        feed.yield(ArraySlice(#""Not Found"}"#.utf8))
                        feed.finish()
                    }, length: .unknown),
                    url: url
                ))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

            func execute() async throws {
                _ = try await sut.streamRequest(url) { _ in consumerRuns.withLock { $0 += 1 } }.execute()
            }
            let actual = await #expect(throws: HTTPClientError.self) { try await execute() }

            #expect(actual == expected)
            #expect(actual?.data == expectedData)
            #expect(actual?.request?.method == .get)
            #expect(consumerRuns.withLock { $0 } == expectedConsumerRuns)
        }
    }

    @Test("A 5xx's body longer than 1 MiB is cut to its first 1 MiB, and the rest is left unread")
    func serverErrorBodyIsBounded() async throws {
        await withTestContainer {
            let url = #URL("https://example.com/export")
            let limit: Int = 1_048_576
            let expected = HTTPServerError.serviceUnavailable
            let expectedData = Data((0 ..< limit).map { UInt8(truncatingIfNeeded: $0) })
            // More than the limit, in uneven chunks, and never finished: reading past the limit, or
            // to the end, would wait for ever.
            let (chunks, feed) = AsyncThrowingStream.makeStream(of: ArraySlice<UInt8>.self)
            let sent = (0 ..< limit + 70_000).map { UInt8(truncatingIfNeeded: $0) }
            var offset = 0
            while offset < sent.count {
                let end = min(offset + 65_537, sent.count)
                feed.yield(sent[offset ..< end])
                offset = end
            }
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willReturn(RESTServiceStreamedResponse(response: HTTPResponse(status: .serviceUnavailable), body: HTTPBody(chunks, length: .unknown), url: url))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

            func execute() async throws {
                _ = try await sut.streamRequest(url) { _ in () }.execute()
            }
            let actual = await #expect(throws: HTTPServerError.self) { try await execute() }

            #expect(actual == expected)
            #expect(actual?.data == expectedData)
        }
    }

    @Test("A status outside 100 through 599 throws HTTPServerError as a 500 (RFC 9110 §15), its response keeping the status, carrying the streamed body, and the consumer never runs", arguments: [600, 999])
    func invalidStatusThrowsAsServerError(code: Int) async throws {
        await withTestContainer {
            let url = #URL("https://example.com/export")
            let answered = #URL("https://cdn.example.com/export")
            let expected = HTTPServerError.internalServerError
            let expectedStatus: HTTPResponse.Status = .internalServerError
            let expectedCode = code
            let expectedData = Data("library failure".utf8)
            let expectedRequest = HTTPRequest(method: .get, scheme: "https", authority: "example.com", path: "/export", headerFields: [.userAgent: "RESTService"])
            let expectedConsumerRuns: Int = 0
            let consumerRuns = Mutex(0)
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willReturn(RESTServiceStreamedResponse(
                    response: HTTPResponse(status: HTTPResponse.Status(code: code)),
                    body: HTTPBody(AsyncStream { feed in
                        feed.yield(ArraySlice("library ".utf8))
                        feed.yield(ArraySlice("failure".utf8))
                        feed.finish()
                    }, length: .unknown),
                    url: answered
                ))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

            func execute() async throws {
                _ = try await sut.streamRequest(url) { _ in consumerRuns.withLock { $0 += 1 } }.execute()
            }
            let actual = await #expect(throws: HTTPServerError.self) { try await execute() }

            #expect(actual == expected)
            #expect(actual?.status == expectedStatus)
            #expect(actual?.response?.status.code == expectedCode)
            #expect(actual?.request == expectedRequest)
            #expect(actual?.data == expectedData)
            #expect(actual?.url == answered)
            #expect(consumerRuns.withLock { $0 } == expectedConsumerRuns)
        }
    }

    @Test("A HEAD answered with a status outside 100 through 599 throws HTTPServerError with an empty body", arguments: [600, 999])
    func invalidStatusHeadHasNoBody(code: Int) async throws {
        await withTestContainer {
            let url = #URL("https://example.com/export")
            let expected = HTTPServerError.internalServerError
            let expectedCode = code
            let expectedData = Data()
            let expectedMethod: HTTPRequest.Method = .head
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willReturn(RESTServiceStreamedResponse(response: HTTPResponse(status: HTTPResponse.Status(code: code)), body: HTTPBody("stray bytes"), url: url))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

            func execute() async throws {
                _ = try await sut.streamRequest(url, method: .head) { _ in () }.execute()
            }
            let actual = await #expect(throws: HTTPServerError.self) { try await execute() }

            #expect(actual == expected)
            #expect(actual?.response?.status.code == expectedCode)
            #expect(actual?.request?.method == expectedMethod)
            #expect(actual?.data == expectedData)
        }
    }

    @Test("The codes at the edges of 100 through 599 keep their class: 100 reaches the consumer, and 599 throws HTTPServerError with status 599", arguments: [
        (100, "consumer"), (599, "server error"),
    ])
    func validRangeEdgesKeepTheirClass(code: Int, expectedOutcome: String) async throws {
        await withTestContainer {
            let url = #URL("https://example.com/export")
            let expectedStatus = HTTPResponse.Status(code: code)
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willReturn(RESTServiceStreamedResponse(response: HTTPResponse(status: expectedStatus), body: HTTPBody(), url: url))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

            func outcome() async -> (String, HTTPResponse.Status?) {
                do {
                    let status = try await sut.streamRequest(url) { streamed in streamed.response.status }.execute()
                    return ("consumer", status)
                } catch let error as HTTPServerError where error.response?.status == error.status {
                    return ("server error", error.status)
                } catch {
                    return ("\(error)", nil)
                }
            }
            let actual = await outcome()

            #expect(actual.0 == expectedOutcome)
            #expect(actual.1 == expectedStatus)
        }
    }

    @Test("A HEAD response's body is empty, whatever the transport delivers")
    func headHasNoBody() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/export")
            let expected: [ArraySlice<UInt8>] = []
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willReturn(RESTServiceStreamedResponse(response: HTTPResponse(status: .ok), body: HTTPBody("stray bytes"), url: url))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

            let actual = try await sut.streamRequest(url, method: .head) { streamed in
                var received: [ArraySlice<UInt8>] = []
                for try await chunk in streamed.body {
                    received.append(chunk)
                }
                return received
            }
            .execute()

            #expect(actual == expected)
        }
    }

    @Test("A connection lost partway through the body throws transportFailed(connectionLost) with the request, from reading the body")
    func connectionLostPartwayIsTransportFailure() async throws {
        await withTestContainer {
            let url = #URL("https://example.com/export")
            let expectedRequest = HTTPRequest(method: .get, url: url, headerFields: [.userAgent: "RESTService"])
            let expected = RESTServiceError.transportFailed(.connectionLost, request: expectedRequest)
            let expectedReceived = ArraySlice("first,".utf8)
            let received = Mutex<ArraySlice<UInt8>>([])
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willReturn(RESTServiceStreamedResponse(
                    response: HTTPResponse(status: .ok),
                    body: HTTPBody(AsyncThrowingStream { feed in
                        feed.yield(ArraySlice("first,".utf8))
                        feed.finish(throwing: TransportFailure.connectionLost)
                    }, length: .unknown),
                    url: url
                ))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

            func execute() async throws {
                try await sut.streamRequest(url) { streamed in
                    for try await chunk in streamed.body {
                        received.withLock { $0.append(contentsOf: chunk) }
                    }
                }
                .execute()
            }

            await #expect(throws: expected) { try await execute() }
            #expect(received.withLock { $0 } == expectedReceived)
        }
    }

    @Test("Cancelling the work while the consumer waits for a chunk throws CancellationError and ends the transport's body")
    func cancellationEndsTransfer() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/export")
            let (chunks, feed) = AsyncThrowingStream.makeStream(of: ArraySlice<UInt8>.self)
            let firstSeen = SingleValueSubject<Void>()
            let bodyEnded = SingleValueSubject<Void>()
            feed.onTermination = { _ in try? bodyEnded.send() }
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willReturn(RESTServiceStreamedResponse(response: HTTPResponse(status: .ok), body: HTTPBody(chunks, length: .unknown), url: url))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))
            let work = sut.streamRequest(url) { streamed in
                for try await _ in streamed.body {
                    try? firstSeen.send()
                }
            }
            let execution = Task { try await work.execute() }
            feed.yield(ArraySlice("first,".utf8))
            try await firstSeen.execute()

            execution.cancel()

            func awaitExecution() async throws {
                try await execution.value
            }
            await #expect(throws: CancellationError.self) { try await awaitExecution() }
            try await bodyEnded.execute()
        }
    }

    @Test("A TRACE with a body whose length isn't known to be zero throws invalidRequest and reaches no transport")
    func traceWithBodyIsInvalid() async throws {
        await withTestContainer {
            let url = #URL("https://example.com/echo")
            let expected = RESTServiceError.invalidRequest
            let transport = MockRESTServiceTransport()
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))
            let body = HTTPBody(AsyncStream<ArraySlice<UInt8>> { $0.finish() }, length: .unknown)

            func execute() async throws {
                try await sut.streamRequest(url, method: .trace, body: body) { _ in () }.execute()
            }

            await #expect(throws: expected) { try await execute() }
            verify(transport).stream(.any, body: .any).called(.never)
        }
    }

    @Test("A TRACE with a body known to be empty is sent")
    func traceWithEmptyBodyIsSent() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/echo")
            let expected: HTTPResponse.Status = .ok
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willReturn(RESTServiceStreamedResponse(response: HTTPResponse(status: .ok), body: HTTPBody(), url: url))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

            let actual = try await sut.streamRequest(url, method: .trace, body: HTTPBody()) { $0.response.status }.execute()

            #expect(actual == expected)
        }
    }

    @Test("A body that can be read once is sent by the first execution, and a later one's transport gets invalidRequest when it reads the body")
    func singlePassBodyIsSentOnce() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/uploads")
            let expectedFirst = Data("upload".utf8)
            let expected = RESTServiceError.invalidRequest
            let transport = MockRESTServiceTransport()
            // The transport answers with the request body it was handed, so the consumer's read is
            // the transport's.
            given(transport)
                .stream(.any, body: .any)
                .willProduce { _, sent in RESTServiceStreamedResponse(response: HTTPResponse(status: .created), body: sent ?? HTTPBody(), url: url) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))
            let body = HTTPBody(AsyncStream { $0.yield(ArraySlice("upload".utf8)); $0.finish() }, length: .unknown)
            let work = sut.streamRequest(url, method: .post, body: body) { streamed in
                try await Data(collecting: streamed.body, upTo: .max)
            }

            let actualFirst = try await work.execute()
            func executeAgain() async throws {
                _ = try await work.execute()
            }

            #expect(actualFirst == expectedFirst)
            await #expect(throws: expected) { try await executeAgain() }
            verify(transport).stream(.any, body: .any).called(.exactly(2))
        }
    }

    @Test("A retry after a notSent failure, whose transport never read the single-pass body, sends the whole body")
    func retryAfterNotSentSendsBody() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/uploads")
            let expected = Data("upload".utf8)
            let transport = MockRESTServiceTransport()
            // The second attempt answers with the request body it was handed, so the consumer's
            // read is the transport's.
            given(transport)
                .stream(.any, body: .any)
                .willThrow(TransportFailure.notSent)
                .stream(.any, body: .any)
                .willProduce { _, sent in RESTServiceStreamedResponse(response: HTTPResponse(status: .created), body: sent ?? HTTPBody(), url: url) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))
            let body = HTTPBody(AsyncStream { $0.yield(ArraySlice("upload".utf8)); $0.finish() }, length: .unknown)

            let actual = try await sut.streamRequest(url, method: .post, body: body) { streamed in
                try await Data(collecting: streamed.body, upTo: .max)
            }
            .retry(1)
            .execute()

            #expect(actual == expected)
            verify(transport).stream(.any, body: .any).called(.exactly(2))
        }
    }

    @Test("A retry after the transport read the single-pass body and failed throws invalidRequest from the retry's read")
    func retryAfterBodyReadThrowsInvalidRequest() async throws {
        await withTestContainer {
            let url = #URL("https://example.com/uploads")
            let expected = RESTServiceError.invalidRequest
            let transport = MockRESTServiceTransport()
            // Each attempt's response body reads the whole request body, then loses the
            // connection, as a transport whose connection drops after the upload.
            given(transport)
                .stream(.any, body: .any)
                .willProduce { _, sent in
                    RESTServiceStreamedResponse(
                        response: HTTPResponse(status: .ok),
                        body: HTTPBody(AsyncThrowingStream<ArraySlice<UInt8>, any Error>(unfolding: {
                            _ = try await Data(collecting: sent ?? HTTPBody(), upTo: .max)
                            throw TransportFailure.connectionLost
                        }), length: .unknown),
                        url: url
                    )
                }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))
            let body = HTTPBody(AsyncStream { $0.yield(ArraySlice("upload".utf8)); $0.finish() }, length: .unknown)

            func execute() async throws {
                _ = try await sut.streamRequest(url, method: .post, body: body) { streamed in
                    try await Data(collecting: streamed.body, upTo: .max)
                }
                .retry(1)
                .execute()
            }

            await #expect(throws: expected) { try await execute() }
            verify(transport).stream(.any, body: .any).called(.exactly(2))
        }
    }

    @Test("Building the work without executing it reaches no transport")
    func buildingWorkSendsNothing() {
        withTestContainer {
            let url = #URL("https://example.com/uploads")
            let transport = MockRESTServiceTransport()
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

            _ = sut.streamRequest(url, method: .post, body: HTTPBody("upload")) { _ in () }

            verify(transport).stream(.any, body: .any).called(.never)
        }
    }

    @Test("A body that can be read again is sent by every execution")
    func multiplePassBodyIsSentEachTime() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/uploads")
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willProduce { _, _ in RESTServiceStreamedResponse(response: HTTPResponse(status: .created), body: HTTPBody(), url: url) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))
            let body = HTTPBody(Data("upload".utf8))
            let work = sut.streamRequest(url, method: .post, body: body) { _ in () }

            try await work.execute()
            try await work.execute()

            verify(transport).stream(.any, body: .value(body)).called(.exactly(2))
        }
    }

    @Test("A transport failure before the head throws transportFailed with the request, as a buffered request does")
    func failureBeforeHeadIsTransportFailure() async throws {
        await withTestContainer {
            let url = #URL("https://example.com/export")
            let expected = RESTServiceError.transportFailed(.notSent, request: HTTPRequest(method: .get, url: url, headerFields: [.userAgent: "RESTService"]))
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willThrow(TransportFailure.notSent)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

            func execute() async throws {
                try await sut.streamRequest(url) { _ in () }.execute()
            }

            await #expect(throws: expected) { try await execute() }
        }
    }

    @Test("An error the consumer throws reaches the caller unchanged")
    func consumerErrorIsUnchanged() async throws {
        struct Refused: Error, Equatable {}
        await withTestContainer {
            let url = #URL("https://example.com/export")
            let expected = Refused()
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willReturn(RESTServiceStreamedResponse(response: HTTPResponse(status: .ok), body: HTTPBody("data"), url: url))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

            func execute() async throws {
                try await sut.streamRequest(url) { _ in throw Refused() }.execute()
            }

            await #expect(throws: expected) { try await execute() }
        }
    }
}
