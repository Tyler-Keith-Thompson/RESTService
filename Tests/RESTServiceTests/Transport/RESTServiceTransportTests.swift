import Afluent
import DependencyInjection
import Foundation
import HTTPTypes
import Logging
import Mockable
import RESTService
import Testing
import URLMacro

@Suite("RESTService: over a mocked transport", .timeLimit(.minutes(1)))
struct RESTServiceTransportTests {
    @Test("The client hands the transport the request it built, after the base URL, default fields and modifier, and the body")
    func handsTransportRequestAndBody() async throws {
        try await withTestContainer {
            let url = #URL("orders")
            let body = Data("order".utf8)
            let traceName = try #require(HTTPField.Name("X-Trace"))
            let expectedRequest = HTTPRequest(
                method: .post,
                scheme: "https",
                authority: "api.example.com",
                path: "/v1/orders",
                headerFields: [.accept: "application/json", .userAgent: "RESTService", traceName: "abc"]
            )
            let response = RESTServiceResponse(data: Data(), response: HTTPResponse(status: .created), url: #URL("https://api.example.com/v1/orders"))
            let transport = MockRESTServiceTransport()
            given(transport)
                .send(.any, body: .any)
                .willReturn(response)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let configuration = RESTServiceConfiguration(baseURL: #URL("https://api.example.com/v1/"), headerFields: [.accept: "application/json"], transport: transport)
            let sut = Container.RESTService(configuration)

            _ = try await sut.post(url, body: body) {
                var request = $0
                request.headerFields[traceName] = "abc"
                return request
            }
            .execute()

            verify(transport).send(.value(expectedRequest), body: .value(body)).called(.once)
        }
    }

    @Test("Nothing reaches the transport until the work is executed, and each execution sends again")
    func lazyUntilExecuted() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let response = RESTServiceResponse(data: Data(), response: HTTPResponse(status: .ok), url: url)
            let transport = MockRESTServiceTransport()
            given(transport)
                .send(.any, body: .any)
                .willReturn(response)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

            let work = sut.get(url)
            verify(transport).send(.any, body: .any).called(.never)
            _ = try await work.execute()
            _ = try await work.execute()

            verify(transport).send(.any, body: .any).called(.exactly(2))
        }
    }

    @Test("A 1xx, 2xx or 3xx answer from the transport arrives as the response, unchanged", arguments: [100, 200, 204, 304, 399])
    func answerArrives(code: Int) async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let answered = #URL("https://cdn.example.com/users")
            let expected = RESTServiceResponse(
                data: Data("body".utf8),
                response: HTTPResponse(status: HTTPResponse.Status(code: code), headerFields: [.eTag: #""v1""#]),
                url: answered
            )
            let transport = MockRESTServiceTransport()
            given(transport)
                .send(.any, body: .any)
                .willReturn(expected)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

            let actual = try await sut.get(url).execute()

            #expect(actual == expected)
        }
    }

    @Test("A 4xx answer throws HTTPClientError and a 5xx HTTPServerError, carrying the request, body and URL", arguments: [400, 404, 499, 500, 503, 599])
    func errorStatusThrows(code: Int) async throws {
        await withTestContainer {
            let url = #URL("https://example.com/users")
            let expectedStatus = HTTPResponse.Status(code: code)
            let expectedBody = Data("problem".utf8)
            let expectedRequest = HTTPRequest(method: .get, scheme: "https", authority: "example.com", path: "/users", headerFields: [.userAgent: "RESTService"])
            let answer = RESTServiceResponse(data: expectedBody, response: HTTPResponse(status: expectedStatus), url: url)
            let transport = MockRESTServiceTransport()
            given(transport)
                .send(.any, body: .any)
                .willReturn(answer)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

            func get() async throws {
                _ = try await sut.get(url).execute()
            }
            let thrown = await #expect(throws: (any Error).self) { try await get() }

            let error = thrown as? any HTTPError
            let isClientError = error is HTTPClientError
            let expectedClientError = code < 500
            #expect(isClientError == expectedClientError)
            #expect(error?.status == expectedStatus)
            #expect(error?.request == expectedRequest)
            #expect(error?.data == expectedBody)
            #expect(error?.url == url)
        }
    }

    @Test("A status outside 100 through 599 throws HTTPServerError as a 500 (RFC 9110 §15), its response keeping the status, with the request, body and URL", arguments: [0, 99, 600, 999])
    func invalidStatusThrowsAsServerError(code: Int) async throws {
        await withTestContainer {
            let url = #URL("https://example.com/users")
            let answered = #URL("https://cdn.example.com/users")
            let expected = HTTPServerError.internalServerError
            let expectedStatus: HTTPResponse.Status = .internalServerError
            let expectedCode = code
            let expectedBody = Data("library failure".utf8)
            let expectedRequest = HTTPRequest(method: .get, scheme: "https", authority: "example.com", path: "/users", headerFields: [.userAgent: "RESTService"])
            let answer = RESTServiceResponse(data: expectedBody, response: HTTPResponse(status: HTTPResponse.Status(code: code)), url: answered)
            let transport = MockRESTServiceTransport()
            given(transport)
                .send(.any, body: .any)
                .willReturn(answer)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

            func get() async throws {
                _ = try await sut.get(url).execute()
            }
            let actual = await #expect(throws: HTTPServerError.self) { try await get() }

            #expect(actual == expected)
            #expect(actual?.status == expectedStatus)
            #expect(actual?.response?.status.code == expectedCode)
            #expect(actual?.request == expectedRequest)
            #expect(actual?.data == expectedBody)
            #expect(actual?.url == answered)
        }
    }

    @Test("A HEAD answered with a status outside 100 through 599 throws HTTPServerError with an empty body", arguments: [600, 999])
    func invalidStatusHeadHasNoBody(code: Int) async throws {
        await withTestContainer {
            let url = #URL("https://example.com/users")
            let expected = HTTPServerError.internalServerError
            let expectedCode = code
            let expectedBody = Data()
            let expectedMethod: HTTPRequest.Method = .head
            let transport = MockRESTServiceTransport()
            given(transport)
                .send(.any, body: .any)
                .willReturn(RESTServiceResponse(data: Data("not content".utf8), response: HTTPResponse(status: HTTPResponse.Status(code: code)), url: url))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

            func head() async throws {
                _ = try await sut.head(url).execute()
            }
            let actual = await #expect(throws: HTTPServerError.self) { try await head() }

            #expect(actual == expected)
            #expect(actual?.response?.status.code == expectedCode)
            #expect(actual?.request?.method == expectedMethod)
            #expect(actual?.data == expectedBody)
        }
    }

    @Test("A TransportFailure from the transport arrives as transportFailed, carrying the request sent", arguments: [
        TransportFailure.notSent, .timedOut, .connectionLost, .other,
    ])
    func failureArrivesWithRequest(failure: TransportFailure) async throws {
        await withTestContainer {
            let url = #URL("https://example.com/users")
            let sent = HTTPRequest(method: .put, scheme: "https", authority: "example.com", path: "/users", headerFields: [.userAgent: "RESTService"])
            let transport = MockRESTServiceTransport()
            given(transport)
                .send(.any, body: .any)
                .willThrow(failure)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

            func put() async throws {
                _ = try await sut.put(url, body: Data()).execute()
            }

            await #expect(throws: RESTServiceError.transportFailed(failure, request: sent)) { try await put() }
        }
    }

    @Test("An error the transport throws that isn't a TransportFailure passes through unchanged", arguments: [
        RESTServiceError.notHTTPResponse, .invalidRequest,
    ])
    func otherErrorPassesThrough(error: RESTServiceError) async throws {
        await withTestContainer {
            let url = #URL("https://example.com/users")
            let transport = MockRESTServiceTransport()
            given(transport)
                .send(.any, body: .any)
                .willThrow(error)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

            func get() async throws {
                _ = try await sut.get(url).execute()
            }

            await #expect(throws: error) { try await get() }
        }
    }

    @Test("A CancellationError from the transport passes through, not as a transport failure")
    func cancellationPassesThrough() async throws {
        await withTestContainer {
            let url = #URL("https://example.com/users")
            let transport = MockRESTServiceTransport()
            given(transport)
                .send(.any, body: .any)
                .willThrow(CancellationError())
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

            func get() async throws {
                _ = try await sut.get(url).execute()
            }

            await #expect(throws: CancellationError.self) { try await get() }
        }
    }

    @Test("A HEAD answer's body is dropped, and its status and fields are kept")
    func headBodyDropped() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let expected = RESTServiceResponse(data: Data(), response: HTTPResponse(status: .ok, headerFields: [.contentLength: "4"]), url: url)
            let transport = MockRESTServiceTransport()
            given(transport)
                .send(.any, body: .any)
                .willReturn(RESTServiceResponse(data: Data("body".utf8), response: expected.response, url: url))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

            let actual = try await sut.head(url).execute()

            #expect(actual == expected)
        }
    }

    @Test("A CONNECT, and a TRACE with content, throw invalidRequest without reaching the transport", arguments: [
        (HTTPRequest.Method.connect, Data?.none), (.trace, Data("content".utf8)),
    ])
    func refusedBeforeTransport(method: HTTPRequest.Method, body: Data?) async throws {
        await withTestContainer {
            let url = #URL("https://example.com/users")
            let transport = MockRESTServiceTransport()
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

            func send() async throws {
                _ = try await sut.request(url, method: method, body: body).execute()
            }

            await #expect(throws: RESTServiceError.invalidRequest) { try await send() }
            verify(transport).send(.any, body: .any).called(.never)
        }
    }

    @Test("A transport failure's description holds neither the URL's host, path nor query")
    func failureDescriptionHidesURL() async throws {
        await withTestContainer {
            let url = #URL("https://host-marker-5521.example.com/accounts/path-marker-4417?email=query-marker-9023")
            let markers: [String] = ["host-marker-5521", "path-marker-4417", "query-marker-9023"]
            let expected: String = "RESTServiceError.transportFailed(timedOut, GET)"
            let transport = MockRESTServiceTransport()
            given(transport)
                .send(.any, body: .any)
                .willThrow(TransportFailure.timedOut)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

            func get() async throws {
                _ = try await sut.get(url).execute()
            }
            let error = await #expect(throws: RESTServiceError.self) { try await get() }

            let described = error.map { "\($0)" } ?? ""
            let reflected = error.map { String(reflecting: $0) } ?? ""
            let markersDescribed = markers.filter { described.contains($0) }
            let markersReflected = markers.filter { reflected.contains($0) }
            #expect(described == expected)
            #expect(markersDescribed.isEmpty)
            #expect(markersReflected.isEmpty)
        }
    }
}
