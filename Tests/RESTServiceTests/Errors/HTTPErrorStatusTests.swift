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
import RESTServiceURLSession
import Testing
import URLMacro

@Suite("RESTService: error statuses", .timeLimit(.minutes(1)))
struct HTTPErrorStatusTests {
    @Test("A 404 throws HTTPClientError whose status, 404, is readable")
    func notFoundThrows() async throws {
        await withTestContainer {
            let url = #URL("https://example.com/users/1")
            let expected: HTTPResponse.Status = .notFound
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(status: .notFound)))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))

            func execute() async throws {
                _ = try await sut.get(url).execute()
            }
            let error = await #expect(throws: HTTPClientError.self) { try await execute() }

            #expect(error?.status == expected)
            #expect(error?.response?.status == expected)
        }
    }

    @Test("A 204 and a 304 are responses, not errors", arguments: [HTTPResponse.Status.noContent, .notModified])
    func noContentAndNotModifiedAreResponses(expected: HTTPResponse.Status) async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users/1")
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(status: expected)))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))

            let actual = try await sut.get(url).execute()

            #expect(actual.response.status == expected)
        }
    }

    @Test("A code at each class boundary, named by HTTPTypes or not, is a response below 400 and its class's error from 400", arguments: [
        (399, HTTPResponse.Status.Kind.redirection), (400, .clientError), (418, .clientError), (499, .clientError),
        (500, .serverError), (590, .serverError), (599, .serverError),
    ])
    func classBoundaries(code: Int, expected: HTTPResponse.Status.Kind) async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let status = HTTPResponse.Status(code: code)
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(status: status)))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))

            let actual: HTTPResponse.Status.Kind
            do {
                actual = try await sut.get(url).execute().response.status.kind
            } catch let error as HTTPClientError where error.status == status {
                actual = .clientError
            } catch let error as HTTPServerError where error.status == status {
                actual = .serverError
            }

            #expect(actual == expected)
        }
    }

    @Test("An HTTPClientError carries the response's status, header fields and body", arguments: [400, 404, 429, 499])
    func clientErrorCarriesResponse(code: Int) async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let headerFields: HTTPFields = [.contentType: "application/problem+json", .retryAfter: "30"]
            let expectedStatus = HTTPResponse.Status(code: code)
            let expectedData = Data(#"{"title":"failed"}"#.utf8)
            let session = URLSession.stubbed(NetworkStub(url, method: .put, respond: StubbedResponse(status: expectedStatus, headerFields: headerFields, body: expectedData)))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))

            func execute() async throws {
                _ = try await sut.put(url, body: nil).execute()
            }
            let error = await #expect(throws: HTTPClientError.self) { try await execute() }

            let actual = try #require(error?.response)
            #expect(actual.status == expectedStatus)
            #expect(actual.headerFields[.contentType] == headerFields[.contentType])
            #expect(actual.headerFields[.retryAfter] == headerFields[.retryAfter])
            #expect(error?.data == expectedData)
        }
    }

    @Test("An HTTPServerError carries the response's status, header fields and body", arguments: [500, 503, 590, 599])
    func serverErrorCarriesResponse(code: Int) async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let headerFields: HTTPFields = [.contentType: "text/plain", .retryAfter: "120"]
            let expectedStatus = HTTPResponse.Status(code: code)
            let expectedData = Data("down".utf8)
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(status: expectedStatus, headerFields: headerFields, body: expectedData)))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))

            func execute() async throws {
                _ = try await sut.get(url).execute()
            }
            let error = await #expect(throws: HTTPServerError.self) { try await execute() }

            let actual = try #require(error?.response)
            #expect(actual.status == expectedStatus)
            #expect(actual.headerFields[.contentType] == headerFields[.contentType])
            #expect(actual.headerFields[.retryAfter] == headerFields[.retryAfter])
            #expect(error?.data == expectedData)
        }
    }

    @Test("An unregistered 5xx, 570, from https://localhost:8080 with no modifier throws HTTPServerError carrying the response")
    func unregisteredServerErrorFromLoopbackCarriesResponse() async throws {
        try await withTestContainer {
            let url = #URL("https://localhost:8080")
            // An empty path is sent as "/" (RFC 9112 §3.2.1), the URL the stub answers.
            let sentURL = #URL("https://localhost:8080/")
            let expectedStatus = HTTPResponse.Status(code: 570)
            let expectedData = Data("unregistered".utf8)
            let session = URLSession.stubbed(NetworkStub(sentURL, method: .options, respond: StubbedResponse(status: expectedStatus, body: expectedData)))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))

            func execute() async throws {
                _ = try await sut.options(url).execute()
            }
            let error = await #expect(throws: HTTPServerError.self) { try await execute() }

            let actual = try #require(error?.response)
            #expect(error?.status == expectedStatus)
            #expect(actual.status == expectedStatus)
            #expect(error?.data == expectedData)
            #expect(error?.request?.method == .options)
        }
    }

    @Test("An error status carries the request as sent, after the request modifier ran")
    func errorCarriesSentRequest() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let expectedMethod: HTTPRequest.Method = .put
            let expectedAuthorization: String = "Bearer token"
            let session = URLSession.stubbed(NetworkStub(url, method: .put, respond: StubbedResponse(status: .conflict)))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))

            func execute() async throws {
                _ = try await sut.get(url) {
                    var request = $0
                    request.method = .put
                    request.headerFields[.authorization] = expectedAuthorization
                    return request
                }.execute()
            }
            let error = await #expect(throws: HTTPClientError.self) { try await execute() }

            let actual = try #require(error?.request)
            #expect(actual.method == expectedMethod)
            #expect(actual.url == url)
            #expect(actual.headerFields[.authorization] == expectedAuthorization)
        }
    }

    @Test("A HEAD answered with an error status carries an empty body")
    func headErrorHasNoBody() async throws {
        await withTestContainer {
            let url = #URL("https://example.com/users")
            let expected = Data()
            let session = URLSession.stubbed(NetworkStub(url, method: .head, respond: StubbedResponse(status: .notFound, body: Data("not content".utf8))))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))

            func execute() async throws {
                _ = try await sut.head(url).execute()
            }
            let error = await #expect(throws: HTTPClientError.self) { try await execute() }

            #expect(error?.data == expected)
        }
    }

    @Test("A catch naming a client error constant matches a thrown error with its status")
    func catchesClientErrorConstant() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users/1")
            let expected: String = "not found"
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(status: .notFound)))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))

            let actual: String
            do {
                _ = try await sut.get(url).execute()
                actual = "response"
            } catch HTTPClientError.gone {
                actual = "gone"
            } catch HTTPClientError.notFound {
                actual = "not found"
            }

            #expect(actual == expected)
        }
    }

    @Test("A catch naming a server error constant matches a thrown error with its status, and a client constant doesn't")
    func catchesServerErrorConstant() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let expected: String = "unavailable"
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(status: .serviceUnavailable)))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))

            let actual: String
            do {
                _ = try await sut.get(url).execute()
                actual = "response"
            } catch HTTPClientError.tooManyRequests {
                actual = "rate limited"
            } catch HTTPServerError.serviceUnavailable {
                actual = "unavailable"
            }

            #expect(actual == expected)
        }
    }

    @Test("A catch of any HTTPError takes both classes", arguments: [404, 500])
    func catchesAnyHTTPError(code: Int) async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let expected = HTTPResponse.Status(code: code)
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(status: expected)))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))

            var actual: HTTPResponse.Status?
            do {
                _ = try await sut.get(url).execute()
            } catch let error as any HTTPError {
                actual = error.status
            }

            #expect(actual == expected)
        }
    }

    @Test("A thrown error equals its status's constant, whatever its response, and no other")
    func equalityByStatus() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(status: .tooManyRequests, body: Data("slow down".utf8))))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))

            func execute() async throws {
                _ = try await sut.get(url).execute()
            }
            let actual = try #require(await #expect(throws: HTTPClientError.self) { try await execute() })

            #expect(actual == HTTPClientError.tooManyRequests)
            #expect(actual != HTTPClientError.badRequest)
            #expect(actual.hashValue == HTTPClientError.tooManyRequests.hashValue)
            #expect(HTTPClientError.tooManyRequests.response == nil)
            #expect(HTTPClientError.tooManyRequests.url == nil)
        }
    }

    @Test("A transport failure is not an error status: it throws RESTServiceError")
    func transportFailureIsNotAnErrorStatus() async throws {
        await withTestContainer {
            let url = #URL("https://example.com/users")
            let session = URLSession.stubbed(NetworkStub(url, fail: URLError(.timedOut)))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))

            func execute() async throws {
                _ = try await sut.get(url).execute()
            }

            await #expect(throws: RESTServiceError.self) { try await execute() }
        }
    }
}
