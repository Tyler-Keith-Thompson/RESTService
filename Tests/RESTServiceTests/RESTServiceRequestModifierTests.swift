import Afluent
import DependencyInjection
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import HTTPTypes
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
            let expected = Response(body: Data("posts".utf8), httpResponse: HTTPResponse(status: .ok))
            let session = URLSession.stubbed(
                NetworkStub(url, fail: URLError(.badServerResponse)),
                NetworkStub(url, respond: StubbedResponse(body: expected.body))
            )
            let configuration = RESTServiceConfiguration(session: session)
            Container.RESTService.useProduction()
            let sut = Container.RESTService(configuration)
            let headerValue = HeaderValue(firstValue)

            let actual = try await sut
                .get(url) { $0.addingValue(await headerValue.value, forHTTPHeaderField: headerField) }
                .tryCatch { error -> AnyAsynchronousUnitOfWork<Response> in
                    await headerValue.update(secondValue)
                    throw error
                }
                .retry(1)
                .execute()

            #expect(actual == expected)
            #expect(session.receivedRequests.map { $0.headerFields[headerField] } == expectedValues)
        }
    }

    @Test("Chained modifiers' header fields and body all reach the server")
    func chainedModifiersReachServer() async throws {
        try await withTestContainer {
            let url = try #require(URL(string: "https://example.com/users"))
            let expectedAccept: String = "application/json"
            let expectedAuthorization: String = "Bearer token"
            let body = Data(#"{"name":"Ada"}"#.utf8)
            let expectedBodies: [Data] = [body]
            let session = URLSession.stubbed(NetworkStub(url, method: .post, respond: StubbedResponse(status: .created)))
            let configuration = RESTServiceConfiguration(session: session)
            Container.RESTService.useProduction()
            let sut = Container.RESTService(configuration)

            _ = try await sut.post(url, body: nil) {
                $0.addingValue(expectedAccept, forHTTPHeaderField: .accept)
                    .addingValue(expectedAuthorization, forHTTPHeaderField: .authorization)
                    .addingData(body)
            }.execute()

            let actual = try #require(session.receivedRequests.first)
            #expect(actual.headerFields[.accept] == expectedAccept)
            #expect(actual.headerFields[.authorization] == expectedAuthorization)
            #expect(session.receivedBodies == expectedBodies)
        }
    }

    @Test("The modifier receives the body passed in, and the body it returns is the one sent")
    func modifierSeesAndReplacesBody() async throws {
        try await withTestContainer {
            let url = try #require(URL(string: "https://example.com/users"))
            let body = Data("Ada".utf8)
            let expectedBodies: [Data] = [Data("Ada Lovelace".utf8)]
            let session = URLSession.stubbed(NetworkStub(url, method: .put, respond: StubbedResponse()))
            let configuration = RESTServiceConfiguration(session: session)
            Container.RESTService.useProduction()
            let sut = Container.RESTService(configuration)

            _ = try await sut.put(url, body: body) { $0.addingData(($0.body ?? Data()) + Data(" Lovelace".utf8)) }.execute()

            #expect(session.receivedBodies == expectedBodies)
        }
    }

    @Test("A modifier that removes the body sends none")
    func modifierRemovesBody() async throws {
        try await withTestContainer {
            let url = try #require(URL(string: "https://example.com/users"))
            let expectedBodies: [Data] = [Data()]
            let session = URLSession.stubbed(NetworkStub(url, method: .patch, respond: StubbedResponse()))
            let configuration = RESTServiceConfiguration(session: session)
            Container.RESTService.useProduction()
            let sut = Container.RESTService(configuration)

            _ = try await sut.patch(url, body: Data("body".utf8)) { request in
                var request = request
                request.body = nil
                return request
            }.execute()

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
            let sut = Container.RESTService(configuration)

            func postWithFailingModifier() async throws {
                _ = try await sut.post(url, body: nil) { request -> Request in
                    _ = request.addingValue("Bearer token", forHTTPHeaderField: .authorization)
                    throw ModifierFailure()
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
            let sut = Container.RESTService(configuration)

            func get() async throws {
                _ = try await sut.get(url).execute()
            }

            let actual = await #expect(throws: RESTServiceError.self) { try await get() }

            let actualCode: URLError.Code? = if case .transportFailed(let error) = actual { error.code } else { nil }
            #expect(actualCode == expectedCode)
            #expect(session.receivedRequests.count == expectedSent)
        }
    }
}
