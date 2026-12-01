import Afluent
import DependencyInjection
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import HTTPTypes
import Logging
import Mockable
import RESTService
import RESTServiceContent
import RESTServiceTestSupport
import Synchronization
import Testing
import URLMacro

@Suite("Encodable request bodies", .timeLimit(.minutes(1)))
struct EncodedBodyTests {
    struct Account: Codable, Equatable, Sendable {
        let id: Int
        let name: String
    }

    /// JSON with sorted keys, counting the values it is asked to encode.
    final class CountingEncoder: ContentEncoder {
        let encoded = Mutex(0)

        var mediaType: MediaType { .applicationJSON }

        func encode<T: Encodable>(_ value: T) throws -> Data {
            encoded.withLock { $0 += 1 }
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            return try encoder.encode(value)
        }
    }

    /// How many times a stub's work has run.
    final class Attempts: Sendable {
        let count = Mutex(0)
    }

    @Test("post encodes the body with JSONEncoder and sends Content-Type: application/json")
    func postSendsJSON() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/accounts")
            let account = Account(id: 1, name: "Ada")
            // Sorted keys, so two encodings of one value are the same bytes.
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            let expectedBodies: [Data] = [try encoder.encode(account)]
            let expectedContentTypes: [String?] = ["application/json"]
            let session = URLSession.stubbed(NetworkStub(url, method: .post, respond: StubbedResponse(status: .created)))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            _ = try await sut.post(url, body: account, encoder: encoder).execute()

            #expect(session.receivedBodies == expectedBodies)
            #expect(session.receivedRequests.map { $0.headerFields[.contentType] } == expectedContentTypes)
        }
    }

    @Test("put, patch and request send the method asked for, with the encoded body and its Content-Type")
    func otherMethodsSendJSON() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/accounts/1")
            let account = Account(id: 1, name: "Ada")
            // Sorted keys, so two encodings of one value are the same bytes.
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            let encoded = try encoder.encode(account)
            let expectedMethods: [HTTPRequest.Method] = [.put, .patch, .post]
            let expectedBodies: [Data] = [encoded, encoded, encoded]
            let expectedContentTypes: [String?] = ["application/json", "application/json", "application/json"]
            let session = URLSession.stubbed(
                NetworkStub(url, method: .put, respond: StubbedResponse()),
                NetworkStub(url, method: .patch, respond: StubbedResponse()),
                NetworkStub(url, method: .post, respond: StubbedResponse())
            )
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            _ = try await sut.put(url, body: account, encoder: encoder).execute()
            _ = try await sut.patch(url, body: account, encoder: encoder).execute()
            _ = try await sut.request(url, method: .post, body: account, encoder: encoder).execute()

            #expect(session.receivedRequests.map(\.method) == expectedMethods)
            #expect(session.receivedBodies == expectedBodies)
            #expect(session.receivedRequests.map { $0.headerFields[.contentType] } == expectedContentTypes)
        }
    }

    @Test("The encoder's Content-Type replaces a default one, and the request modifier sees it and may change it")
    func modifierSeesAndChangesContentType() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/accounts")
            let account = Account(id: 1, name: "Ada")
            let expectedSeen: String? = "application/json"
            let expectedContentTypes: [String?] = ["application/vnd.example+json"]
            let seen = SingleValueSubject<String?>()
            let session = URLSession.stubbed(NetworkStub(url, method: .post, respond: StubbedResponse()))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(headerFields: [.contentType: "text/plain"], transport: Container.RESTServiceURLSessionTransport(session)))

            _ = try await sut.post(url, body: account, encoder: JSONEncoder()) {
                var request = $0
                try? seen.send(request.headerFields[.contentType])
                request.headerFields[.contentType] = "application/vnd.example+json"
                return request
            }.execute()

            #expect(try await seen.execute() == expectedSeen)
            #expect(session.receivedRequests.map { $0.headerFields[.contentType] } == expectedContentTypes)
        }
    }

    @Test("A body that doesn't encode throws the encoder's EncodingError and sends nothing")
    func encodingFailureThrows() async throws {
        await withTestContainer {
            let url = #URL("https://example.com/measurements")
            let notANumber: Double = .nan
            let expectedRequests: Int = 0
            let session = URLSession.stubbed(NetworkStub(url, method: .post, respond: StubbedResponse()))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            await #expect(throws: EncodingError.self) {
                try await sut.post(url, body: notANumber, encoder: JSONEncoder()).execute()
            }

            #expect(session.receivedRequests.count == expectedRequests)
        }
    }

    @Test("Nothing is sent before the work is executed, and the body is encoded once however often it is sent")
    func encodedOnceSentPerExecution() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/accounts")
            let account = Account(id: 1, name: "Ada")
            let encoder = CountingEncoder()
            let expectedBefore: Int = 0
            let expectedEncoded: Int = 1
            let expectedSends: Int = 2
            let session = URLSession.stubbed(NetworkStub(url, method: .post, respond: StubbedResponse()))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))
            let work = sut.post(url, body: account, encoder: encoder)
            let before = session.receivedRequests.count

            _ = try await work.execute()
            _ = try await work.execute()

            let bodies = session.receivedBodies
            #expect(before == expectedBefore)
            #expect(encoder.encoded.withLock { $0 } == expectedEncoded)
            #expect(bodies.count == expectedSends)
            #expect(bodies.first == bodies.last)
        }
    }

    @Test("A retried encoded request calls the requirement once and re-runs its work, as the Data overloads do")
    func retryCallsRequirementOnce() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/accounts")
            let account = Account(id: 1, name: "Ada")
            // Sorted keys, so two encodings of one value are the same bytes.
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            let encoded = try encoder.encode(account)
            let expectedStatus: HTTPResponse.Status = .created
            let expectedAttempts: Int = 3
            let attempts = Attempts()
            let mock = MockRESTService()
            given(mock)
                .request(.value(url), method: .value(.post), body: .value(encoded), requestModifier: .any)
                .willProduce { _, _, _, _ in
                    DeferredTask {
                        let attempt = attempts.count.withLock { count in
                            count += 1
                            return count
                        }
                        guard attempt > 2 else { throw RESTServiceError.transportFailed(.timedOut) }
                        return RESTServiceResponse(data: Data(), response: HTTPResponse(status: .created), url: url)
                    }
                    .eraseToAnyUnitOfWork()
                }
            Container.RESTService.register { _ in mock }
            let sut = Container.RESTService(RESTServiceConfiguration())

            let actual = try await sut.post(url, body: account, encoder: encoder).retry(2).execute()

            #expect(actual.response.status == expectedStatus)
            #expect(attempts.count.withLock { $0 } == expectedAttempts)
            verify(mock).request(.value(url), method: .value(.post), body: .value(encoded), requestModifier: .any).called(.once)
        }
    }

    @Test("A mock stubbing request receives the encoded body, as the named methods call it")
    func mockReceivesEncodedBody() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/accounts")
            let account = Account(id: 1, name: "Ada")
            // Sorted keys, so two encodings of one value are the same bytes.
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            let encoded = try encoder.encode(account)
            let mock = MockRESTService()
            given(mock)
                .request(.value(url), method: .value(.post), body: .value(encoded), requestModifier: .any)
                .willProduce { _, _, _, _ in DeferredTask { RESTServiceResponse(data: Data(), response: HTTPResponse(status: .created), url: url) }.eraseToAnyUnitOfWork() }
            Container.RESTService.register { _ in mock }
            let sut = Container.RESTService(RESTServiceConfiguration())

            _ = try await sut.post(url, body: account, encoder: encoder).execute()

            verify(mock).request(.value(url), method: .value(.post), body: .value(encoded), requestModifier: .any).called(.once)
        }
    }

    @Test("A Data body passed without an encoder is sent as it is, with no Content-Type set")
    func dataBodyIsUnchanged() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/raw")
            let body = Data([0, 1, 2])
            let expectedBodies: [Data] = [body]
            let expectedContentTypes: [String?] = [nil]
            let session = URLSession.stubbed(NetworkStub(url, method: .post, respond: StubbedResponse()))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            _ = try await sut.post(url, body: body).execute()

            #expect(session.receivedBodies == expectedBodies)
            #expect(session.receivedRequests.map { $0.headerFields[.contentType] } == expectedContentTypes)
        }
    }
}
