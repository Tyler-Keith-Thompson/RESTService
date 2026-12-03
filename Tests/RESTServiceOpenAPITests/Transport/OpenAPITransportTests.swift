// The generated client over `openAPITransport`, with a mocked RESTServiceTransport in the
// configuration and the real RESTService client: the request the transport receives, the answers
// the generated client decodes, and the bodies streamed each way.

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

@Suite("RESTServiceOpenAPI: the transport", .timeLimit(.minutes(1)))
struct OpenAPITransportTests {
    @Test("A GET's 200 JSON decodes into the operation's output, from the path appended to the server URL")
    func getDecodesJSON() async throws {
        try await withTestContainer {
            let serverURL = #URL("https://api.example.com/v1")
            let expectedURL = #URL("https://api.example.com/v1/users/42")
            let expectedMethod: HTTPRequest.Method = .get
            let expected = Components.Schemas.User(id: 42, name: "Ada")
            let sent = Mutex<HTTPRequest?>(nil)
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willProduce { request, _ in
                    sent.withLock { $0 = request }
                    return RESTServiceStreamedResponse(
                        response: HTTPResponse(status: .ok, headerFields: [.contentType: "application/json"]),
                        body: HTTPBody(#"{"id":42,"name":"Ada"}"#),
                        url: expectedURL
                    )
                }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let configuration = RESTServiceConfiguration(transport: transport)
            let sut = Client(serverURL: serverURL, transport: configuration.openAPITransport)

            let actual = try await DeferredTask(sut) { try await $0.getUser(path: .init(id: 42)).ok.body.json }.execute()

            #expect(actual == expected)
            #expect(sent.withLock { $0?.url } == expectedURL)
            #expect(sent.withLock { $0?.method } == expectedMethod)
        }
    }

    @Test("A server URL ending in a slash doesn't double the slash before the path")
    func serverURLTrailingSlashIsNotDoubled() async throws {
        await withTestContainer {
            let serverURL = #URL("https://api.example.com/v1/")
            let expectedURL = #URL("https://api.example.com/v1/users/7")
            let sent = Mutex<URL?>(nil)
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willProduce { request, _ in
                    sent.withLock { $0 = request.url }
                    return RESTServiceStreamedResponse(response: HTTPResponse(status: .notFound), body: HTTPBody(), url: expectedURL)
                }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Client(serverURL: serverURL, transport: RESTServiceConfiguration(transport: transport).openAPITransport)

            _ = try? await DeferredTask(sut) { try await $0.getUser(path: .init(id: 7)) }.execute()

            #expect(sent.withLock { $0 } == expectedURL)
        }
    }

    @Test("A path parameter rendered empty, making the path //b, keeps its path under the server URL's rather than becoming a host")
    func pathStartingWithTwoSlashesKeepsItsPath() async throws {
        await withTestContainer {
            let serverURL = #URL("https://api.example.com/v1")
            let expectedURL = #URL("https://api.example.com/v1//b")
            let sent = Mutex<URL?>(nil)
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willProduce { request, _ in
                    sent.withLock { $0 = request.url }
                    return RESTServiceStreamedResponse(response: HTTPResponse(status: .noContent), body: HTTPBody(), url: expectedURL)
                }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Client(serverURL: serverURL, transport: RESTServiceConfiguration(transport: transport).openAPITransport)

            _ = try? await DeferredTask(sut) { try await $0.getB(path: .init(a: "")) }.execute()

            #expect(sent.withLock { $0 } == expectedURL)
        }
    }

    @Test("A relative server URL resolves against the configuration's base URL")
    func relativeServerURLResolvesAgainstBaseURL() async throws {
        try await withTestContainer {
            let baseURL = #URL("https://api.example.com/")
            let serverURL = try #require(URL(string: "/v2"))
            let expectedURL = #URL("https://api.example.com/v2/users/7")
            let sent = Mutex<URL?>(nil)
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willProduce { request, _ in
                    sent.withLock { $0 = request.url }
                    return RESTServiceStreamedResponse(response: HTTPResponse(status: .notFound), body: HTTPBody(), url: expectedURL)
                }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let configuration = RESTServiceConfiguration(baseURL: baseURL, transport: transport)
            let sut = Client(serverURL: serverURL, transport: configuration.openAPITransport)

            _ = try? await DeferredTask(sut) { try await $0.getUser(path: .init(id: 7)) }.execute()

            #expect(sent.withLock { $0 } == expectedURL)
        }
    }

    @Test("The configuration's default header fields go with the operation's request, and the operation's Accept replaces a default Accept")
    func defaultHeaderFieldsApplied() async throws {
        try await withTestContainer {
            let serverURL = #URL("https://api.example.com/v1")
            let traceName = try #require(HTTPField.Name("X-Trace"))
            let expectedAccept: [String] = ["application/json"]
            let expectedAuthorization: String = "Bearer token"
            let expectedTrace: String = "abc"
            let sent = Mutex<HTTPFields>([:])
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willProduce { request, _ in
                    sent.withLock { $0 = request.headerFields }
                    return RESTServiceStreamedResponse(
                        response: HTTPResponse(status: .ok, headerFields: [.contentType: "application/json"]),
                        body: HTTPBody(#"{"id":1,"name":"Ada"}"#),
                        url: serverURL
                    )
                }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let configuration = RESTServiceConfiguration(
                baseURL: serverURL,
                headerFields: [.accept: "text/plain", .authorization: "Bearer token", traceName: "abc"],
                transport: transport
            )
            let sut = Client(serverURL: serverURL, transport: configuration.openAPITransport)

            _ = try await DeferredTask(sut) { try await $0.getUser(path: .init(id: 1)) }.execute()

            let actual = sent.withLock { $0 }
            #expect(actual[values: .accept] == expectedAccept)
            #expect(actual[.authorization] == expectedAuthorization)
            #expect(actual[traceName] == expectedTrace)
        }
    }

    @Test("Default header fields don't go to a server URL of another origin than the configuration's base URL")
    func defaultHeaderFieldsStayWithTheirOrigin() async throws {
        await withTestContainer {
            let serverURL = #URL("https://other.example.com/v1")
            let sent = Mutex<HTTPFields>([:])
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willProduce { request, _ in
                    sent.withLock { $0 = request.headerFields }
                    return RESTServiceStreamedResponse(response: HTTPResponse(status: .notFound), body: HTTPBody(), url: serverURL)
                }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let configuration = RESTServiceConfiguration(
                baseURL: #URL("https://api.example.com/v1/"),
                headerFields: [.authorization: "Bearer token"],
                transport: transport
            )
            let sut = Client(serverURL: serverURL, transport: configuration.openAPITransport)

            _ = try? await DeferredTask(sut) { try await $0.getUser(path: .init(id: 1)) }.execute()

            #expect(sent.withLock { $0[.authorization] } == nil)
        }
    }

    @Test("A documented 201 gives the operation's created output with its Location")
    func documentedCreatedStatus() async throws {
        try await withTestContainer {
            let serverURL = #URL("https://api.example.com/v1")
            let expected: String = "/v1/files/report.csv"
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willReturn(RESTServiceStreamedResponse(
                    response: HTTPResponse(status: .created, headerFields: [.location: "/v1/files/report.csv"]),
                    body: HTTPBody(),
                    url: #URL("https://api.example.com/v1/files")
                ))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Client(serverURL: serverURL, transport: RESTServiceConfiguration(transport: transport).openAPITransport)

            let actual = try await DeferredTask(sut) { try await $0.uploadFile(body: .binary(HTTPBody("a,b"))).created.headers.location }.execute()

            #expect(actual == expected)
        }
    }

    @Test("A streamed request body reaches the transport a chunk at a time, with an unknown length, in a POST")
    func streamedRequestBody() async throws {
        try await withTestContainer {
            let serverURL = #URL("https://api.example.com/v1")
            let expectedURL = #URL("https://api.example.com/v1/files")
            let expectedMethod: HTTPRequest.Method = .post
            let expectedContentType: String = "application/octet-stream"
            let expectedChunks: [ArraySlice<UInt8>] = [ArraySlice("first,".utf8), ArraySlice("second".utf8)]
            let expectedLength: HTTPBody.Length = .unknown
            let sent = Mutex<HTTPRequest?>(nil)
            let length = Mutex<HTTPBody.Length?>(nil)
            // Sent once the transport has read the request body to its end, with its chunks.
            let received = SingleValueSubject<[ArraySlice<UInt8>]>()
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willProduce { request, body in
                    sent.withLock { $0 = request }
                    length.withLock { $0 = body?.length }
                    let reader = body ?? HTTPBody()
                    Task {
                        do {
                            var chunks: [ArraySlice<UInt8>] = []
                            for try await chunk in reader {
                                chunks.append(chunk)
                            }
                            try? received.send(chunks)
                        } catch {
                            try? received.send(error: error)
                        }
                    }
                    return RESTServiceStreamedResponse(
                        response: HTTPResponse(status: .created, headerFields: [.location: "/v1/files/1"]),
                        body: HTTPBody(),
                        url: expectedURL
                    )
                }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Client(serverURL: serverURL, transport: RESTServiceConfiguration(transport: transport).openAPITransport)
            let upload = HTTPBody(AsyncStream { feed in
                feed.yield(ArraySlice("first,".utf8))
                feed.yield(ArraySlice("second".utf8))
                feed.finish()
            }, length: .unknown)

            _ = try await DeferredTask(sut) { try await $0.uploadFile(body: .binary(upload)).created }.execute()
            let actual = try await received.execute()

            #expect(sent.withLock { $0?.url } == expectedURL)
            #expect(sent.withLock { $0?.method } == expectedMethod)
            #expect(sent.withLock { $0?.headerFields[.contentType] } == expectedContentType)
            #expect(length.withLock { $0 } == expectedLength)
            #expect(actual == expectedChunks)
        }
    }

    @Test("A streamed response body reaches the caller a chunk at a time, as the transport hands it on")
    func streamedResponseBody() async throws {
        try await withTestContainer {
            let serverURL = #URL("https://api.example.com/v1")
            let expectedFirst = ArraySlice("first,".utf8)
            let expectedChunks: [ArraySlice<UInt8>] = [ArraySlice("first,".utf8), ArraySlice("second".utf8)]
            let (chunks, feed) = AsyncThrowingStream.makeStream(of: ArraySlice<UInt8>.self)
            let firstSeen = SingleValueSubject<ArraySlice<UInt8>>()
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willReturn(RESTServiceStreamedResponse(
                    response: HTTPResponse(status: .ok, headerFields: [.contentType: "application/octet-stream"]),
                    body: HTTPBody(chunks, length: .unknown),
                    url: #URL("https://api.example.com/v1/files/report.csv")
                ))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Client(serverURL: serverURL, transport: RESTServiceConfiguration(transport: transport).openAPITransport)
            let download = try await DeferredTask(sut) { try await $0.downloadFile(path: .init(name: "report.csv")).ok.body.binary }.execute()
            let reading = Task {
                var received: [ArraySlice<UInt8>] = []
                for try await chunk in download {
                    if received.isEmpty {
                        try? firstSeen.send(chunk)
                    }
                    received.append(chunk)
                }
                return received
            }

            feed.yield(ArraySlice("first,".utf8))
            let actualFirst = try await firstSeen.execute()
            feed.yield(ArraySlice("second".utf8))
            feed.finish()
            let actual = try await reading.value

            #expect(actualFirst == expectedFirst)
            #expect(actual == expectedChunks)
        }
    }

    @Test("A connection lost partway through a streamed response body throws transportFailed(connectionLost) from reading it")
    func streamedResponseBodyConnectionLost() async throws {
        try await withTestContainer {
            let serverURL = #URL("https://api.example.com/v1")
            let expectedRequest = HTTPRequest(method: .get, url: #URL("https://api.example.com/v1/files/report.csv"), headerFields: [.userAgent: "RESTService", .accept: "application/octet-stream"])
            let expected = RESTServiceError.transportFailed(.connectionLost, request: expectedRequest)
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willReturn(RESTServiceStreamedResponse(
                    response: HTTPResponse(status: .ok, headerFields: [.contentType: "application/octet-stream"]),
                    body: HTTPBody(AsyncThrowingStream { feed in
                        feed.yield(ArraySlice("first,".utf8))
                        feed.finish(throwing: TransportFailure.connectionLost)
                    }, length: .unknown),
                    url: #URL("https://api.example.com/v1/files/report.csv")
                ))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Client(serverURL: serverURL, transport: RESTServiceConfiguration(transport: transport).openAPITransport)
            let download = try await DeferredTask(sut) { try await $0.downloadFile(path: .init(name: "report.csv")).ok.body.binary }.execute()

            func read() async throws {
                for try await _ in download {}
            }

            await #expect(throws: expected) { try await read() }
        }
    }

    // Found by FuzzRESTServiceOpenAPI: the joined URL has an empty path, which the client sends
    // as `/`, as RFC 9112 §3.2.1 has a client send an empty path in origin-form.
    @Test("An empty request path under a server URL of the origin and a slash is sent to the origin's /")
    func emptyPathUnderOriginIsSentToRoot() async throws {
        await withTestContainer {
            let serverURL = #URL("https://api.example.com/")
            let request = HTTPRequest(method: .get, scheme: nil, authority: nil, path: "")
            let expectedURL = #URL("https://api.example.com/")
            let sent = Mutex<URL?>(nil)
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willProduce { request, _ in
                    sent.withLock { $0 = request.url }
                    return RESTServiceStreamedResponse(response: HTTPResponse(status: .noContent), body: HTTPBody(), url: expectedURL)
                }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = RESTServiceConfiguration(transport: transport).openAPITransport

            _ = try? await sut.send(request, body: nil, baseURL: serverURL, operationID: "fuzz")

            #expect(sent.withLock { $0 } == expectedURL)
        }
    }

    @Test("A request path holding a character a URL path can't throws invalidRequest and reaches no transport")
    func unreadablePathIsInvalid() async throws {
        await withTestContainer {
            let serverURL = #URL("https://api.example.com/v1")
            let request = HTTPRequest(method: .get, scheme: nil, authority: nil, path: "http://[")
            let expected = RESTServiceError.invalidRequest
            let transport = MockRESTServiceTransport()
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = RESTServiceConfiguration(transport: transport).openAPITransport

            func send() async throws {
                _ = try await sut.send(request, body: nil, baseURL: serverURL, operationID: "getUser")
            }

            await #expect(throws: expected) { try await send() }
            verify(transport).stream(.any, body: .any).called(.never)
        }
    }

    @Test("Making the client and the work reaches no transport until the work is executed")
    func nothingSentUntilExecuted() {
        withTestContainer {
            let serverURL = #URL("https://api.example.com/v1")
            let transport = MockRESTServiceTransport()
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Client(serverURL: serverURL, transport: RESTServiceConfiguration(transport: transport).openAPITransport)

            _ = DeferredTask(sut) { try await $0.getUser(path: .init(id: 1)) }

            verify(transport).stream(.any, body: .any).called(.never)
            verify(transport).send(.any, body: .any).called(.never)
        }
    }
}
