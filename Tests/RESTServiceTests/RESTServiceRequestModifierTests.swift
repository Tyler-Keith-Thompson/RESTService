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

@Suite("RESTService: request modifiers", .timeLimit(.minutes(1)))
struct RESTServiceRequestModifierTests {
    @Test("A retry runs the request modifier again, so the retried request carries the value it reads then")
    func recalculatesRequestOnRetry() async throws {
        actor HeaderValue {
            var value: String

            init(_ value: String) {
                self.value = value
            }

            func update(_ value: String) {
                self.value = value
            }
        }
        try await withTestContainer {
            let url = try #require(URL(string: "https://example.com/posts"))
            let headerField = try #require(HTTPField.Name("Custom-Header-Field"))
            let firstValue: String = "first"
            let secondValue: String = "second"
            let expectedValues: [String?] = [firstValue, secondValue]
            let expected: RESTService.Output = (data: Data("posts".utf8), response: HTTPResponse(status: .ok))
            let session = URLSession.stubbed(
                NetworkStub(url, fail: URLError(.badServerResponse)),
                NetworkStub(url, respond: StubbedResponse(body: expected.data))
            )
            let configuration = RESTServiceConfiguration(session: session)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)
            let headerValue = HeaderValue(firstValue)

            let actual = try await sut
                .get(url) {
                    var request = $0
                    request.headerFields[headerField] = await headerValue.value
                    return request
                }
                .tryCatch { error -> AnyAsynchronousUnitOfWork<RESTService.Output> in
                    await headerValue.update(secondValue)
                    throw error
                }
                .retry(1)
                .execute()

            #expect(actual == expected)
            #expect(session.receivedRequests.map { $0.headerFields[headerField] } == expectedValues)
        }
    }

    @Test("The modifier's header fields and the call's body reach the server")
    func modifierFieldsAndBodyReachServer() async throws {
        try await withTestContainer {
            let url = try #require(URL(string: "https://example.com/users"))
            let expectedAccept: String = "application/json"
            let expectedAuthorization: String = "Bearer token"
            let body = Data(#"{"name":"Ada"}"#.utf8)
            let expectedBodies: [Data] = [body]
            let session = URLSession.stubbed(NetworkStub(url, method: .post, respond: StubbedResponse(status: .created)))
            let configuration = RESTServiceConfiguration(session: session)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            _ = try await sut.post(url, body: body) {
                var request = $0
                request.headerFields[.accept] = expectedAccept
                request.headerFields[.authorization] = expectedAuthorization
                return request
            }.execute()

            let actual = try #require(session.receivedRequests.first)
            #expect(actual.headerFields[.accept] == expectedAccept)
            #expect(actual.headerFields[.authorization] == expectedAuthorization)
            #expect(session.receivedBodies == expectedBodies)
        }
    }

    @Test("A modifier that throws after adding fields sends nothing, and its error reaches the caller")
    func chainedModifierThrows() async throws {
        struct ModifierFailure: Error, Equatable {}
        try await withTestContainer {
            let url = try #require(URL(string: "https://example.com/users"))
            let expectedReceived: [HTTPRequest] = []
            let session = URLSession.stubbed(NetworkStub(url, method: .post, respond: StubbedResponse()))
            let configuration = RESTServiceConfiguration(session: session)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            func postWithFailingModifier() async throws {
                _ = try await sut.post(url, body: nil) { request -> HTTPRequest in
                    var request = request
                    request.headerFields[.authorization] = "Bearer token"
                    guard request.headerFields[.authorization] == nil else { throw ModifierFailure() }
                    return request
                }.execute()
            }

            await #expect(throws: ModifierFailure()) { try await postWithFailingModifier() }

            #expect(session.receivedRequests == expectedReceived)
        }
    }

    @Test("Without a retry, a transport failure reaches the caller as transportFailed with the session's URLError")
    func transportFailureReachesCaller() async throws {
        try await withTestContainer {
            let url = try #require(URL(string: "https://example.com/users"))
            let expectedCode = URLError.Code.notConnectedToInternet
            let expectedSent: Int = 1
            let session = URLSession.stubbed(NetworkStub(url, fail: URLError(.notConnectedToInternet)))
            let configuration = RESTServiceConfiguration(session: session)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            func get() async throws {
                _ = try await sut.get(url).execute()
            }

            let actual = await #expect(throws: RESTServiceError.self) { try await get() }

            let actualCode: URLError.Code? = if case .transportFailed(let error, _) = actual { error.code } else { nil }
            #expect(actualCode == expectedCode)
            #expect(session.receivedRequests.count == expectedSent)
        }
    }
}
