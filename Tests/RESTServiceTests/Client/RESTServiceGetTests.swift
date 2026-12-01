import Afluent
import DependencyInjection
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import HTTPTypes
import Logging
import RESTService
import RESTServiceTestSupport
import Testing
import URLMacro

@Suite("RESTService: GET", .timeLimit(.minutes(1)))
struct RESTServiceGetTests {
    @Test("A GET gives the stubbed body and status")
    func bodyAndStatus() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let expected = RESTServiceResponse(data: Data(#"[{"id":1}]"#.utf8), response: HTTPResponse(status: .ok), url: url)
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(status: .ok, body: expected.data)))
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            let actual = try await sut.get(url).execute()

            #expect(actual == expected)
        }
    }

    @Test("Nothing is sent until the work is executed, and each execution sends the request again")
    func lazyUntilExecuted() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let expectedBefore: Int = 0
            let expectedAfterFirst: Int = 1
            let expectedAfterSecond: Int = 2
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse()))
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            let work = sut.get(url)
            let actualBefore = session.receivedRequests.count
            _ = try await work.execute()
            let actualAfterFirst = session.receivedRequests.count
            _ = try await work.execute()
            let actualAfterSecond = session.receivedRequests.count

            #expect(actualBefore == expectedBefore)
            #expect(actualAfterFirst == expectedAfterFirst)
            #expect(actualAfterSecond == expectedAfterSecond)
        }
    }

    @Test("Cancelling an execution while its request is in flight throws CancellationError, and the request is sent once")
    func cancelledInFlight() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let expectedSent: Int = 1
            let gate = ResponseGate()
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(), heldBy: gate))
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)
            let execution = Task { try await sut.get(url).execute() }
            try await gate.requestReceived()

            execution.cancel()

            func awaitExecution() async throws {
                _ = try await execution.value
            }
            await #expect(throws: CancellationError.self) { try await awaitExecution() }
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("Once its execution is cancelled, the same work throws CancellationError and sends nothing more")
    func cancellationIsPermanent() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let expectedSent: Int = 1
            let gate = ResponseGate()
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(), heldBy: gate))
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)
            let work = sut.get(url)
            let execution = Task { try await work.execute() }
            try await gate.requestReceived()
            execution.cancel()
            _ = await execution.result
            gate.open()

            func executeAgain() async throws {
                _ = try await work.execute()
            }

            await #expect(throws: CancellationError.self) { try await executeAgain() }
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("The request sent is a GET to the URL", arguments: [
        "https://example.com/users",
        "https://example.com/users?page=2&per_page=10",
        "http://localhost:8080/health",
    ])
    func requestSent(urlString: String) async throws {
        try await withTestContainer {
            let url = try #require(URL(string: urlString))
            let expectedMethods: [HTTPRequest.Method] = [.get]
            let expectedURLs: [URL?] = [url]
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse()))
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            _ = try await sut.get(url).execute()

            let actual = session.receivedRequests
            #expect(actual.map(\.method) == expectedMethods)
            #expect(actual.map(\.url) == expectedURLs)
        }
    }

    @Test("A 2xx or 3xx status is a response, not an error", arguments: [
        HTTPResponse.Status.ok, .created, .noContent, .movedPermanently, .notModified, HTTPResponse.Status(code: 399),
    ])
    func successAndRedirectionAreResponses(status: HTTPResponse.Status) async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let expected = RESTServiceResponse(data: Data("failure".utf8), response: HTTPResponse(status: status), url: url)
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(status: status, body: expected.data)))
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            let actual = try await sut.get(url).execute()

            #expect(actual == expected)
        }
    }

    @Test("A response with no body has an empty body")
    func emptyBody() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users/1")
            let expected = RESTServiceResponse(data: Data(), response: HTTPResponse(status: .noContent), url: url)
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(status: .noContent)))
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            let actual = try await sut.get(url).execute()

            #expect(actual == expected)
        }
    }

    @Test("The response's header fields are carried over")
    func headerFields() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let retryAfter = try #require(HTTPField.Name("Retry-After"))
            let expectedContentType: String = "application/json"
            let expectedETag: String = #""v1""#
            let expectedRetryAfter: String = "120"
            let stubbedFields: HTTPFields = [.contentType: expectedContentType, .eTag: expectedETag, retryAfter: expectedRetryAfter]
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(status: .accepted, headerFields: stubbedFields)))
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            let actual = try await sut.get(url).execute().response.headerFields

            #expect(actual[.contentType] == expectedContentType)
            #expect(actual[.eTag] == expectedETag)
            #expect(actual[retryAfter] == expectedRetryAfter)
        }
    }

    @Test("The request modifier's header fields are sent")
    func requestModifierFields() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let expectedAuthorization: String = "Bearer token"
            let expectedAccept: String = "application/json"
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse()))
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            _ = try await sut.get(url) {
                var request = $0
                request.headerFields[.authorization] = expectedAuthorization
                request.headerFields[.accept] = expectedAccept
                return request
            }.execute()

            let actual = try #require(session.receivedRequests.first)
            #expect(actual.headerFields[.authorization] == expectedAuthorization)
            #expect(actual.headerFields[.accept] == expectedAccept)
        }
    }

    @Test("A request no stub answers throws transportFailed(.other)")
    func transportFailure() async throws {
        await withTestContainer {
            let stubbedURL = #URL("https://example.com/users")
            let unstubbedURL = #URL("https://example.com/teams")
            let expectedFailure = TransportFailure.other
            let session = URLSession.stubbed(NetworkStub(stubbedURL, respond: StubbedResponse()))
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            func getUnstubbed() async throws {
                _ = try await sut.get(unstubbedURL).execute()
            }

            let actual = await #expect(throws: RESTServiceError.self) { try await getUnstubbed() }

            let actualFailure: TransportFailure? = if case .transportFailed(let failure, _) = actual { failure } else { nil }
            #expect(actualFailure == expectedFailure)
        }
    }

    @Test("An error the request modifier throws reaches the caller, and nothing is sent")
    func requestModifierThrows() async throws {
        struct ModifierFailure: Error, Equatable {}
        await withTestContainer {
            let url = #URL("https://example.com/users")
            let expectedSent: Int = 0
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse()))
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            func getWithFailingModifier() async throws {
                _ = try await sut.get(url) { _ in throw ModifierFailure() }.execute()
            }

            await #expect(throws: ModifierFailure()) { try await getWithFailingModifier() }

            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("A request modifier can supply the host a URL lacks")
    func requestModifierSuppliesHost() async throws {
        try await withTestContainer {
            let hostless = #URL("https:///users")
            let url = #URL("https://example.com/users")
            let expected = RESTServiceResponse(data: Data("users".utf8), response: HTTPResponse(status: .ok), url: url)
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(body: expected.data)))
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            let actual = try await sut.get(hostless) { request in
                var request = request
                request.authority = "example.com"
                return request
            }.execute()

            #expect(actual == expected)
        }
    }

    // Found by FuzzRESTService: a URL with a scheme but no host reaches the modifier, so the
    // modifier's error, not RESTServiceError.invalidRequest, is what the caller sees.
    @Test("For a URL with a scheme but no host, the request modifier's error reaches the caller", arguments: [
        "https://",
        "localhost:8080",
    ])
    func requestModifierThrowsForHostlessURL(urlString: String) async throws {
        struct ModifierFailure: Error, Equatable {}
        try await withTestContainer {
            let url = try #require(URL(string: urlString))
            let expectedSent: Int = 0
            let session = URLSession.stubbed()
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            func getWithFailingModifier() async throws {
                _ = try await sut.get(url) { _ in throw ModifierFailure() }.execute()
            }

            await #expect(throws: ModifierFailure()) { try await getWithFailingModifier() }

            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("A request modifier that removes the scheme throws invalidRequest, and nothing is sent")
    func requestModifierRemovesURL() async throws {
        await withTestContainer {
            let url = #URL("https://example.com/users")
            let expected: RESTServiceError = .invalidRequest
            let expectedSent: Int = 0
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse()))
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            func getWithoutScheme() async throws {
                _ = try await sut.get(url) { request in
                    var request = request
                    request.scheme = nil
                    return request
                }.execute()
            }

            await #expect(throws: expected) { try await getWithoutScheme() }

            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("A URL without a scheme or host throws invalidRequest, and nothing is sent", arguments: [
        "/users",
        "example.com/users",
        "mailto:someone@example.com",
    ])
    func urlWithoutSchemeOrHost(urlString: String) async throws {
        try await withTestContainer {
            let url = try #require(URL(string: urlString))
            let expected: RESTServiceError = .invalidRequest
            let expectedSent: Int = 0
            let session = URLSession.stubbed()
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            func get() async throws {
                _ = try await sut.get(url).execute()
            }

            await #expect(throws: expected) { try await get() }

            #expect(session.receivedRequests.count == expectedSent)
        }
    }
}
