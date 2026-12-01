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

@Suite("decode(type:decoder:)", .timeLimit(.minutes(1)))
struct DecodeTests {
    struct Account: Codable, Equatable, Sendable {
        let id: Int
        let name: String
    }

    /// A decoder of `text/plain` that counts the bodies it is handed and decodes none.
    final class CountingDecoder: ContentDecoder, Sendable {
        struct Refused: Error {}

        let decoded = Mutex(0)

        func canDecode(_ mediaType: MediaType) -> Bool {
            mediaType.type.lowercased() == "text" && mediaType.subtype.lowercased() == "plain"
        }

        func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
            decoded.withLock { $0 += 1 }
            throw Refused()
        }
    }

    /// How many times an upstream's operation has started.
    final class Operations: Sendable {
        let count = Mutex(0)
    }

    @Test("decode is lazy: building it runs nothing until it is executed")
    func decodeIsLazy() async throws {
        let body = Data(#"{"id":1,"name":"Ada"}"#.utf8)
        let response = HTTPResponse(status: .ok, headerFields: [.contentType: "application/json"])
        let expectedBefore: Int = 0
        let expectedAfter: Int = 1
        let operations = Operations()
        let upstream = DeferredTask { RESTServiceResponse(data: body, response: response, url: #URL("https://api.example.com/resource")) }
            .handleEvents(receiveOperation: { operations.count.withLock { $0 += 1 } })

        let sut = upstream.decode(type: Account.self, decoder: JSONDecoder())

        let before = operations.count.withLock { $0 }
        _ = try await sut.execute()
        let after = operations.count.withLock { $0 }
        #expect(before == expectedBefore)
        #expect(after == expectedAfter)
    }

    @Test("A 200 application/json body decodes into the Decodable")
    func decodesJSON() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/accounts/1")
            let body = Data(#"{"id":1,"name":"Ada"}"#.utf8)
            let expected = Account(id: 1, name: "Ada")
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(headerFields: [.contentType: "application/json"], body: body)))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            let actual = try await sut.get(url).decode(type: Account.self, decoder: JSONDecoder()).execute()

            #expect(actual == expected)
        }
    }

    @Test(
        "JSON decodes under any case, any +json subtype, and with any charset, which RFC 8259 gives no effect",
        arguments: ["APPLICATION/JSON", "application/json; charset=utf-8", "application/json;charset=ISO-8859-1", "application/vnd.github+json", "application/problem+JSON"]
    )
    func decodesJSONMediaTypes(contentType: String) async throws {
        let body = Data(#"{"id":2,"name":"Grace"}"#.utf8)
        let expected = Account(id: 2, name: "Grace")
        let response = HTTPResponse(status: .ok, headerFields: [.contentType: contentType])
        let sut = DeferredTask { RESTServiceResponse(data: body, response: response, url: #URL("https://api.example.com/resource")) }

        let actual = try await sut.decode(type: Account.self, decoder: JSONDecoder()).execute()

        #expect(actual == expected)
    }

    @Test("The decoder decodes with its own configuration, such as a key decoding strategy")
    func decoderConfigurationApplies() async throws {
        struct Profile: Decodable, Equatable, Sendable {
            let displayName: String
        }
        let body = Data(#"{"display_name":"Ada"}"#.utf8)
        let expected = Profile(displayName: "Ada")
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let response = HTTPResponse(status: .ok, headerFields: [.contentType: "application/json"])
        let sut = DeferredTask { RESTServiceResponse(data: body, response: response, url: #URL("https://api.example.com/resource")) }

        let actual = try await sut.decode(type: Profile.self, decoder: decoder).execute()

        #expect(actual == expected)
    }

    @Test("A wrong Content-Type throws unsupportedMediaType with it, and the decoder never sees the body")
    func wrongContentTypeThrows() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/accounts/1")
            let body = Data(#"{"id":1,"name":"Ada"}"#.utf8)
            let expectedMediaType = try MediaType("text/html; charset=utf-8")
            let expectedDecoded: Int = 0
            let decoder = CountingDecoder()
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(headerFields: [.contentType: "text/html; charset=utf-8"], body: body)))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            let actual = await #expect(throws: ContentDecodingError.self) {
                try await sut.get(url).decode(type: Account.self, decoder: decoder).execute()
            }

            guard case .unsupportedMediaType(let mediaType) = actual else {
                Issue.record("Expected unsupportedMediaType, got \(String(describing: actual))")
                return
            }
            #expect(mediaType == expectedMediaType)
            #expect(decoder.decoded.withLock { $0 } == expectedDecoded)
        }
    }

    @Test("A JSON body labeled text/plain isn't decoded as JSON")
    func jsonUnderAnotherTypeThrows() async throws {
        let body = Data(#"{"id":1,"name":"Ada"}"#.utf8)
        let expectedMediaType = try MediaType("text/plain")
        let response = HTTPResponse(status: .ok, headerFields: [.contentType: "text/plain"])
        let sut = DeferredTask { RESTServiceResponse(data: body, response: response, url: #URL("https://api.example.com/resource")) }

        let actual = await #expect(throws: ContentDecodingError.self) {
            try await sut.decode(type: Account.self, decoder: JSONDecoder()).execute()
        }

        guard case .unsupportedMediaType(let mediaType) = actual else {
            Issue.record("Expected unsupportedMediaType, got \(String(describing: actual))")
            return
        }
        #expect(mediaType == expectedMediaType)
    }

    @Test("A response without a Content-Type is read as application/octet-stream, never sniffed")
    func missingContentTypeThrows() async throws {
        let body = Data(#"{"id":1,"name":"Ada"}"#.utf8)
        let expectedMediaType: MediaType = .applicationOctetStream
        let response = HTTPResponse(status: .ok)
        let sut = DeferredTask { RESTServiceResponse(data: body, response: response, url: #URL("https://api.example.com/resource")) }

        let actual = await #expect(throws: ContentDecodingError.self) {
            try await sut.decode(type: Account.self, decoder: JSONDecoder()).execute()
        }

        guard case .unsupportedMediaType(let mediaType) = actual else {
            Issue.record("Expected unsupportedMediaType, got \(String(describing: actual))")
            return
        }
        #expect(mediaType == expectedMediaType)
    }

    @Test(
        "A Content-Type that isn't a media type throws malformedContentType, and so does one sent twice",
        arguments: ["json", "application/", "application/json; charset", "application/json, application/json", ""]
    )
    func malformedContentTypeThrows(contentType: String) async throws {
        let body = Data(#"{"id":1,"name":"Ada"}"#.utf8)
        let response = HTTPResponse(status: .ok, headerFields: [.contentType: contentType])
        let sut = DeferredTask { RESTServiceResponse(data: body, response: response, url: #URL("https://api.example.com/resource")) }

        let actual = await #expect(throws: ContentDecodingError.self) {
            try await sut.decode(type: Account.self, decoder: JSONDecoder()).execute()
        }

        guard case .malformedContentType = actual else {
            Issue.record("Expected malformedContentType, got \(String(describing: actual))")
            return
        }
    }

    @Test("A Content-Type field on two lines throws malformedContentType, as RFC 9110 §8.3 defines it as a singleton")
    func repeatedContentTypeThrows() async throws {
        let body = Data(#"{"id":1,"name":"Ada"}"#.utf8)
        var fields = HTTPFields()
        fields.append(HTTPField(name: .contentType, value: "application/json"))
        fields.append(HTTPField(name: .contentType, value: "application/json"))
        let response = HTTPResponse(status: .ok, headerFields: fields)
        let sut = DeferredTask { RESTServiceResponse(data: body, response: response, url: #URL("https://api.example.com/resource")) }

        let actual = await #expect(throws: ContentDecodingError.self) {
            try await sut.decode(type: Account.self, decoder: JSONDecoder()).execute()
        }

        guard case .malformedContentType = actual else {
            Issue.record("Expected malformedContentType, got \(String(describing: actual))")
            return
        }
    }

    @Test("A body that doesn't decode throws decodingFailed, with the DecodingError reachable")
    func undecodableBodyThrows() async throws {
        await withTestContainer {
            let url = #URL("https://example.com/accounts/1")
            let body = Data(#"{"id":"one","name":"Ada"}"#.utf8)
            let expectedKey: String = "id"
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(headerFields: [.contentType: "application/json"], body: body)))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            let actual = await #expect(throws: ContentDecodingError.self) {
                try await sut.get(url).decode(type: Account.self, decoder: JSONDecoder()).execute()
            }

            guard case .decodingFailed(let error) = actual, case .typeMismatch(_, let context) = error as? DecodingError else {
                Issue.record("Expected decodingFailed with a typeMismatch, got \(String(describing: actual))")
                return
            }
            #expect(context.codingPath.map(\.stringValue) == [expectedKey])
        }
    }

    @Test("A body that isn't JSON throws decodingFailed with DecodingError.dataCorrupted")
    func notJSONThrows() async throws {
        let body = Data("<html></html>".utf8)
        let response = HTTPResponse(status: .ok, headerFields: [.contentType: "application/json"])
        let sut = DeferredTask { RESTServiceResponse(data: body, response: response, url: #URL("https://api.example.com/resource")) }

        let actual = await #expect(throws: ContentDecodingError.self) {
            try await sut.decode(type: Account.self, decoder: JSONDecoder()).execute()
        }

        guard case .decodingFailed(let error) = actual, case .dataCorrupted = error as? DecodingError else {
            Issue.record("Expected decodingFailed with dataCorrupted, got \(String(describing: actual))")
            return
        }
    }

    @Test("A decoder's own error is carried by decodingFailed unchanged")
    func customDecoderErrorIsCarried() async throws {
        let body = Data("hello".utf8)
        let expectedDecoded: Int = 1
        let decoder = CountingDecoder()
        let response = HTTPResponse(status: .ok, headerFields: [.contentType: "Text/Plain; charset=us-ascii"])
        let sut = DeferredTask { RESTServiceResponse(data: body, response: response, url: #URL("https://api.example.com/resource")) }

        let actual = await #expect(throws: ContentDecodingError.self) {
            try await sut.decode(type: String.self, decoder: decoder).execute()
        }

        guard case .decodingFailed(let error) = actual else {
            Issue.record("Expected decodingFailed, got \(String(describing: actual))")
            return
        }
        #expect(error is CountingDecoder.Refused)
        #expect(decoder.decoded.withLock { $0 } == expectedDecoded)
    }

    @Test(
        "A 1xx, 204, 205 or 304 throws noContent, whatever its Content-Type and body",
        arguments: [100, 103, 204, 205, 304]
    )
    func statusWithoutContentThrows(code: Int) async throws {
        let body = Data(#"{"id":1,"name":"Ada"}"#.utf8)
        let response = HTTPResponse(status: HTTPResponse.Status(code: code), headerFields: [.contentType: "application/json"])
        let sut = DeferredTask { RESTServiceResponse(data: body, response: response, url: #URL("https://api.example.com/resource")) }

        let actual = await #expect(throws: ContentDecodingError.self) {
            try await sut.decode(type: Account.self, decoder: JSONDecoder()).execute()
        }

        guard case .noContent = actual else {
            Issue.record("Expected noContent, got \(String(describing: actual))")
            return
        }
    }

    @Test("A 204 from the server throws noContent before its missing Content-Type is read")
    func noContentFromServerThrows() async throws {
        await withTestContainer {
            let url = #URL("https://example.com/accounts/1")
            let session = URLSession.stubbed(NetworkStub(url, method: .put, respond: StubbedResponse(status: .noContent)))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            let actual = await #expect(throws: ContentDecodingError.self) {
                try await sut.put(url, body: nil).decode(type: Account.self, decoder: JSONDecoder()).execute()
            }

            guard case .noContent = actual else {
                Issue.record("Expected noContent, got \(String(describing: actual))")
                return
            }
        }
    }

    @Test("Zero-length content throws noContent, as a HEAD response's does")
    func emptyBodyThrows() async throws {
        let response = HTTPResponse(status: .ok, headerFields: [.contentType: "application/json"])
        let sut = DeferredTask { RESTServiceResponse(data: Data(), response: response, url: #URL("https://api.example.com/resource")) }

        let actual = await #expect(throws: ContentDecodingError.self) {
            try await sut.decode(type: Account.self, decoder: JSONDecoder()).execute()
        }

        guard case .noContent = actual else {
            Issue.record("Expected noContent, got \(String(describing: actual))")
            return
        }
    }

    @Test("A 3xx's content decodes, as only the statuses RFC 9110 gives no content are refused")
    func redirectionContentDecodes() async throws {
        let body = Data(#"{"id":3,"name":"Linus"}"#.utf8)
        let expected = Account(id: 3, name: "Linus")
        let response = HTTPResponse(status: .multipleChoices, headerFields: [.contentType: "application/json"])
        let sut = DeferredTask { RESTServiceResponse(data: body, response: response, url: #URL("https://api.example.com/resource")) }

        let actual = try await sut.decode(type: Account.self, decoder: JSONDecoder()).execute()

        #expect(actual == expected)
    }

    @Test("A 404 with a JSON body throws HTTPClientError unchanged, without decoding")
    func errorStatusPassesThrough() async throws {
        await withTestContainer {
            let url = #URL("https://example.com/accounts/9")
            let body = Data(#"{"id":9,"name":"Nobody"}"#.utf8)
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(status: .notFound, headerFields: [.contentType: "application/json"], body: body)))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            let actual = await #expect(throws: HTTPClientError.notFound) {
                try await sut.get(url).decode(type: Account.self, decoder: JSONDecoder()).execute()
            }

            #expect(actual?.data == body)
        }
    }

    @Test("A transport failure throws RESTServiceError.transportFailed unchanged")
    func transportFailurePassesThrough() async throws {
        await withTestContainer {
            let url = #URL("https://example.com/accounts/1")
            let expectedFailure: TransportFailure = .notSent
            let session = URLSession.stubbed(NetworkStub(url, fail: URLError(.notConnectedToInternet)))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            let actual = await #expect(throws: RESTServiceError.self) {
                try await sut.get(url).decode(type: Account.self, decoder: JSONDecoder()).execute()
            }

            guard case .transportFailed(let error, _) = actual else {
                Issue.record("Expected transportFailed, got \(String(describing: actual))")
                return
            }
            #expect(error == expectedFailure)
        }
    }

    @Test("Cancelled work throws CancellationError, not decodingFailed")
    func cancellationPassesThrough() async throws {
        let started = SingleValueSubject<Void>()
        // Never sent: the upstream waits until it is cancelled.
        let release = SingleValueSubject<Void>()
        let response = HTTPResponse(status: .ok, headerFields: [.contentType: "application/json"])
        let upstream = DeferredTask {
            try? started.send()
            try await release.execute()
            return RESTServiceResponse(data: Data(#"{"id":1,"name":"Ada"}"#.utf8), response: response, url: #URL("https://api.example.com/resource"))
        }
        let sut = upstream.decode(type: Account.self, decoder: JSONDecoder())
        let task = Task { try await sut.execute() }
        try await started.execute()

        task.cancel()

        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test("decode composes over a mock client's work, which answers like a real one")
    func decodesMockOutput() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/accounts/4")
            let body = Data(#"{"id":4,"name":"Barbara"}"#.utf8)
            let expected = Account(id: 4, name: "Barbara")
            let response = HTTPResponse(status: .ok, headerFields: [.contentType: "application/json"])
            let mock = MockRESTService()
            given(mock)
                .request(.value(url), method: .value(.get), body: .value(nil), requestModifier: .any)
                .willProduce { _, _, _, _ in DeferredTask { RESTServiceResponse(data: body, response: response, url: url) }.eraseToAnyUnitOfWork() }
            Container.RESTService.register { _ in mock }
            let sut = Container.RESTService(RESTServiceConfiguration())

            let actual = try await sut.get(url).decode(type: Account.self, decoder: JSONDecoder()).execute()

            #expect(actual == expected)
            verify(mock).request(.value(url), method: .value(.get), body: .value(nil), requestModifier: .any).called(.once)
        }
    }
}
