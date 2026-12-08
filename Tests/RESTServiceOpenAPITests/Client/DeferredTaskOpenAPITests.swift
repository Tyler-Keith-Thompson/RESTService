// `DeferredTask(_:operation:)` over the generated client: the errors the work throws are
// RESTService's, unwrapped from the generated client's ClientError, and any other error stays a
// ClientError.

import Afluent
import DependencyInjection
import Foundation
import HTTPTypes
import Logging
import Mockable
import OpenAPIRuntime
import RESTService
import RESTServiceOpenAPI
import Synchronization
import Testing
import URLMacro

@Suite("RESTServiceOpenAPI: a generated client's call as a unit of work", .timeLimit(.minutes(1)))
struct DeferredTaskOpenAPITests {
    @Test("A documented 404 throws HTTPClientError carrying the request and the body, not the operation's output")
    func documentedNotFoundThrowsClientError() async throws {
        await withTestContainer {
            let serverURL = #URL("https://api.example.com/v1")
            let expected = HTTPClientError.notFound
            let expectedData = Data(#"{"title":"No such user"}"#.utf8)
            let expectedURL = #URL("https://api.example.com/v1/users/42")
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willReturn(RESTServiceStreamedResponse(
                    response: HTTPResponse(status: .notFound, headerFields: [.contentType: "application/problem+json"]),
                    body: HTTPBody(#"{"title":"No such user"}"#),
                    url: expectedURL
                ))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Client(serverURL: serverURL, transport: RESTServiceConfiguration(transport: transport).openAPITransport)

            func execute() async throws {
                _ = try await DeferredTask(sut) { try await $0.getUser(path: .init(id: 42)) }.execute()
            }
            let actual = await #expect(throws: HTTPClientError.self) { try await execute() }

            #expect(actual == expected)
            #expect(actual?.data == expectedData)
            #expect(actual?.request?.url == expectedURL)
        }
    }

    @Test("Called without the unit of work, the generated client wraps the 404's HTTPClientError in its ClientError")
    func generatedClientAloneWrapsTheError() async throws {
        await withTestContainer {
            let serverURL = #URL("https://api.example.com/v1")
            let expected = HTTPClientError.notFound
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willReturn(RESTServiceStreamedResponse(response: HTTPResponse(status: .notFound), body: HTTPBody(), url: #URL("https://api.example.com/v1/users/42")))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Client(serverURL: serverURL, transport: RESTServiceConfiguration(transport: transport).openAPITransport)

            func call() async throws {
                _ = try await sut.getUser(path: .init(id: 42))
            }
            let actual = await #expect(throws: ClientError.self) { try await call() }

            #expect(actual?.underlyingError as? HTTPClientError == expected)
        }
    }

    @Test("A 500 throws HTTPServerError carrying the body")
    func serverErrorThrowsServerError() async throws {
        await withTestContainer {
            let serverURL = #URL("https://api.example.com/v1")
            let expected = HTTPServerError.internalServerError
            let expectedData = Data("failed".utf8)
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willReturn(RESTServiceStreamedResponse(
                    response: HTTPResponse(status: .internalServerError),
                    body: HTTPBody("failed"),
                    url: #URL("https://api.example.com/v1/users/42")
                ))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Client(serverURL: serverURL, transport: RESTServiceConfiguration(transport: transport).openAPITransport)

            func execute() async throws {
                _ = try await DeferredTask(sut) { try await $0.getUser(path: .init(id: 42)) }.execute()
            }
            let actual = await #expect(throws: HTTPServerError.self) { try await execute() }

            #expect(actual == expected)
            #expect(actual?.data == expectedData)
        }
    }

    @Test("A transport failure throws transportFailed with the request sent")
    func transportFailureThrowsTransportFailed() async throws {
        await withTestContainer {
            let serverURL = #URL("https://api.example.com/v1")
            let expectedRequest = HTTPRequest(method: .get, url: #URL("https://api.example.com/v1/users/42"), headerFields: [.userAgent: "RESTService", .accept: "application/json"])
            let expected = RESTServiceError.transportFailed(.notSent, request: expectedRequest)
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willThrow(TransportFailure.notSent)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Client(serverURL: serverURL, transport: RESTServiceConfiguration(transport: transport).openAPITransport)

            func execute() async throws {
                _ = try await DeferredTask(sut) { try await $0.getUser(path: .init(id: 42)) }.execute()
            }

            await #expect(throws: expected) { try await execute() }
        }
    }

    @Test("A relative server URL with no base URL throws invalidRequest and reaches no transport")
    func relativeServerURLWithoutBaseIsInvalid() async throws {
        try await withTestContainer {
            let serverURL = try #require(URL(string: "/v1"))
            let expected = RESTServiceError.invalidRequest
            let transport = MockRESTServiceTransport()
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Client(serverURL: serverURL, transport: RESTServiceConfiguration(transport: transport).openAPITransport)

            func execute() async throws {
                _ = try await DeferredTask(sut) { try await $0.getUser(path: .init(id: 42)) }.execute()
            }

            await #expect(throws: expected) { try await execute() }
            verify(transport).stream(.any, body: .any).called(.never)
        }
    }

    // REST-149: this test once cancelled as soon as the transport was called, and on Linux about
    // one run in five it hung at `try await bodyEnded.execute()`; the CancellationError had
    // already arrived. The cause was the test, not RESTServiceOpenAPI. When the cancel landed
    // after the transport returned and before the generated client began to read, the work threw
    // at a cancellation check and released the body unread. Releasing the body is how a transport
    // learns it was abandoned: URLSession's ReceivedBody cancels its task when it's released, and
    // AsyncHTTPClient cancels the request when its body is dropped. Here, though, the test's own
    // `chunks` and `feed` kept the stream alive, so its termination handler never ran. The test
    // now cancels only after the first chunk has been read, which makes this the mid-read case
    // every time. `cancellationBeforeReadEndsTheBody` covers the cancel that lands before the read.
    @Test("Cancelling the work while the generated client reads the response throws CancellationError and ends the transport's body")
    func cancellationThrowsCancellationError() async throws {
        try await withTestContainer {
            let serverURL = #URL("https://api.example.com/v1")
            let (chunks, feed) = AsyncThrowingStream.makeStream(of: ArraySlice<UInt8>.self)
            let firstChunkRead = SingleValueSubject<Void>()
            let bodyEnded = SingleValueSubject<Void>()
            feed.onTermination = { _ in try? bodyEnded.send() }
            // A plain map, with no cancellation check of its own, so the generated client's next
            // read reaches the stream, and cancelling that read ends it.
            let readChunks = chunks.map { chunk in
                try? firstChunkRead.send()
                return chunk
            }
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willReturn(RESTServiceStreamedResponse(
                    response: HTTPResponse(status: .ok, headerFields: [.contentType: "application/json"]),
                    body: HTTPBody(readChunks, length: .unknown, iterationBehavior: .single),
                    url: #URL("https://api.example.com/v1/users/42")
                ))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Client(serverURL: serverURL, transport: RESTServiceConfiguration(transport: transport).openAPITransport)
            let execution = Task { try await DeferredTask(sut) { try await $0.getUser(path: .init(id: 42)) }.execute() }
            feed.yield(ArraySlice(#"{"id":"#.utf8))
            try await firstChunkRead.execute()

            execution.cancel()

            func awaitExecution() async throws {
                _ = try await execution.value
            }
            await #expect(throws: CancellationError.self) { try await awaitExecution() }
            try await bodyEnded.execute()
        }
    }

    @Test("Cancelling the work after the transport returns and before the generated client reads the body throws CancellationError and ends the transport's body")
    func cancellationBeforeReadEndsTheBody() async throws {
        try await withTestContainer {
            let serverURL = #URL("https://api.example.com/v1")
            let started = SingleValueSubject<Void>()
            let bodyEnded = SingleValueSubject<Void>()
            let bodyRead = Mutex(false)
            let execution = Mutex<Task<Void, any Error>?>(nil)
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willProduce { _, _ in
                    // The caller cancels just as the transport answers. The cancel lands before
                    // the response is handed back, so nothing has asked for the body yet.
                    execution.withLock { $0?.cancel() }
                    // Made here, and held only by the response, as a transport's body is, so it
                    // ends only when it's read to the end, its read is cancelled, or it's released.
                    let (chunks, feed) = AsyncThrowingStream.makeStream(of: ArraySlice<UInt8>.self)
                    feed.onTermination = { _ in try? bodyEnded.send() }
                    // A chunk waits in the body, so a read would take it and be seen.
                    feed.yield(ArraySlice(#"{"id":42}"#.utf8))
                    let readChunks = chunks.map { chunk in
                        bodyRead.withLock { $0 = true }
                        return chunk
                    }
                    return RESTServiceStreamedResponse(
                        response: HTTPResponse(status: .ok, headerFields: [.contentType: "application/json"]),
                        body: HTTPBody(readChunks, length: .unknown, iterationBehavior: .single),
                        url: #URL("https://api.example.com/v1/users/42")
                    )
                }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Client(serverURL: serverURL, transport: RESTServiceConfiguration(transport: transport).openAPITransport)
            // Held back until the stub can reach the task, so the stub's cancel always lands.
            let task = Task {
                try await started.execute()
                _ = try await DeferredTask(sut) { try await $0.getUser(path: .init(id: 42)) }.execute()
            }
            execution.withLock { $0 = task }

            try started.send()

            func awaitExecution() async throws {
                try await task.value
            }
            await #expect(throws: CancellationError.self) { try await awaitExecution() }
            try await bodyEnded.execute()
            let actual = bodyRead.withLock { $0 }
            #expect(!actual)
        }
    }

    @Test("A 200 whose body doesn't decode as the operation's type stays the generated client's ClientError")
    func undecodableBodyStaysClientError() async throws {
        await withTestContainer {
            let serverURL = #URL("https://api.example.com/v1")
            let expectedOperationID: String = "getUser"
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willReturn(RESTServiceStreamedResponse(
                    response: HTTPResponse(status: .ok, headerFields: [.contentType: "application/json"]),
                    body: HTTPBody(#"{"id":"forty-two"}"#),
                    url: #URL("https://api.example.com/v1/users/42")
                ))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Client(serverURL: serverURL, transport: RESTServiceConfiguration(transport: transport).openAPITransport)

            func execute() async throws {
                _ = try await DeferredTask(sut) { try await $0.getUser(path: .init(id: 42)) }.execute()
            }
            let actual = await #expect(throws: ClientError.self) { try await execute() }

            #expect(actual?.operationID == expectedOperationID)
            #expect(actual?.underlyingError is DecodingError)
        }
    }

    @Test("An error a transport hands on from the request body, not RESTService's, stays the generated client's ClientError")
    func requestBodyErrorStaysClientError() async throws {
        await withTestContainer {
            struct Unreadable: Error {}
            let serverURL = #URL("https://api.example.com/v1")
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willThrow(Unreadable())
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Client(serverURL: serverURL, transport: RESTServiceConfiguration(transport: transport).openAPITransport)

            func execute() async throws {
                _ = try await DeferredTask(sut) { try await $0.uploadFile(body: .binary(HTTPBody("a,b"))) }.execute()
            }
            let actual = await #expect(throws: ClientError.self) { try await execute() }

            #expect(actual?.underlyingError is Unreadable)
        }
    }

    @Test("An error the operation closure throws of its own reaches the caller unchanged")
    func operationErrorUnchanged() async throws {
        await withTestContainer {
            struct Declined: Error, Equatable {}
            let serverURL = #URL("https://api.example.com/v1")
            let expected = Declined()
            let transport = MockRESTServiceTransport()
            let sut = Client(serverURL: serverURL, transport: RESTServiceConfiguration(transport: transport).openAPITransport)

            func execute() async throws {
                _ = try await DeferredTask(sut) { _ in throw Declined() }.execute()
            }

            await #expect(throws: expected) { try await execute() }
        }
    }
}
