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

    @Test("Cancelling the work while the generated client reads the response throws CancellationError and ends the transport's body")
    func cancellationThrowsCancellationError() async throws {
        try await withTestContainer {
            let serverURL = #URL("https://api.example.com/v1")
            let (chunks, feed) = AsyncThrowingStream.makeStream(of: ArraySlice<UInt8>.self)
            let headSent = SingleValueSubject<Void>()
            let bodyEnded = SingleValueSubject<Void>()
            feed.onTermination = { _ in try? bodyEnded.send() }
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willProduce { _, _ in
                    try? headSent.send()
                    return RESTServiceStreamedResponse(
                        response: HTTPResponse(status: .ok, headerFields: [.contentType: "application/json"]),
                        body: HTTPBody(chunks, length: .unknown),
                        url: #URL("https://api.example.com/v1/users/42")
                    )
                }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Client(serverURL: serverURL, transport: RESTServiceConfiguration(transport: transport).openAPITransport)
            let execution = Task { try await DeferredTask(sut) { try await $0.getUser(path: .init(id: 42)) }.execute() }
            try await headSent.execute()

            execution.cancel()

            func awaitExecution() async throws {
                _ = try await execution.value
            }
            await #expect(throws: CancellationError.self) { try await awaitExecution() }
            try await bodyEnded.execute()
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
