import Foundation
import HTTPTypes
import RESTService
import RESTServiceContent
import Testing
import URLMacro

@Suite("ContentDecoder.decode(_:from:)")
struct ContentDecoderRESTServiceResponseTests {
    struct Account: Codable, Equatable, Sendable {
        let id: Int
        let name: String
    }

    /// A decoder of `text/plain` that throws a ContentDecodingError of its own.
    struct NoContentThrowingDecoder: ContentDecoder {
        func canDecode(_ mediaType: MediaType) -> Bool {
            mediaType.type.lowercased() == "text" && mediaType.subtype.lowercased() == "plain"
        }

        func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
            throw ContentDecodingError.noContent
        }
    }

    @Test("A 200 application/json output decodes into the Decodable")
    func decodesJSON() throws {
        let body = Data(#"{"id":1,"name":"Ada"}"#.utf8)
        let expected = Account(id: 1, name: "Ada")
        let output = RESTServiceResponse(data: body, response: HTTPResponse(status: .ok, headerFields: [.contentType: "application/json"]), url: #URL("https://api.example.com/resource"))
        let sut = JSONDecoder()

        let actual = try sut.decode(Account.self, from: output)

        #expect(actual == expected)
    }

    @Test("A 204 throws noContent, whatever its Content-Type and body")
    func noContentStatusThrows() {
        let body = Data(#"{"id":1,"name":"Ada"}"#.utf8)
        let output = RESTServiceResponse(data: body, response: HTTPResponse(status: .noContent, headerFields: [.contentType: "application/json"]), url: #URL("https://api.example.com/resource"))
        let sut = JSONDecoder()

        let actual = #expect(throws: ContentDecodingError.self) { try sut.decode(Account.self, from: output) }

        guard case .noContent = actual else {
            Issue.record("Expected noContent, got \(String(describing: actual))")
            return
        }
    }

    @Test("Zero-length content throws noContent")
    func emptyContentThrows() {
        let output = RESTServiceResponse(data: Data(), response: HTTPResponse(status: .ok, headerFields: [.contentType: "application/json"]), url: #URL("https://api.example.com/resource"))
        let sut = JSONDecoder()

        let actual = #expect(throws: ContentDecodingError.self) { try sut.decode(Account.self, from: output) }

        guard case .noContent = actual else {
            Issue.record("Expected noContent, got \(String(describing: actual))")
            return
        }
    }

    @Test("A Content-Type that isn't a media type throws malformedContentType")
    func malformedContentTypeThrows() {
        let body = Data(#"{"id":1,"name":"Ada"}"#.utf8)
        let output = RESTServiceResponse(data: body, response: HTTPResponse(status: .ok, headerFields: [.contentType: "application/"]), url: #URL("https://api.example.com/resource"))
        let sut = JSONDecoder()

        let actual = #expect(throws: ContentDecodingError.self) { try sut.decode(Account.self, from: output) }

        guard case .malformedContentType = actual else {
            Issue.record("Expected malformedContentType, got \(String(describing: actual))")
            return
        }
    }

    @Test("A media type the decoder doesn't read throws unsupportedMediaType with it")
    func unsupportedMediaTypeThrows() throws {
        let body = Data("<html></html>".utf8)
        let expectedMediaType = try MediaType("text/html; charset=utf-8")
        let output = RESTServiceResponse(data: body, response: HTTPResponse(status: .ok, headerFields: [.contentType: "text/html; charset=utf-8"]), url: #URL("https://api.example.com/resource"))
        let sut = JSONDecoder()

        let actual = #expect(throws: ContentDecodingError.self) { try sut.decode(Account.self, from: output) }

        guard case .unsupportedMediaType(let mediaType) = actual else {
            Issue.record("Expected unsupportedMediaType, got \(String(describing: actual))")
            return
        }
        #expect(mediaType == expectedMediaType)
    }

    @Test("No Content-Type is read as application/octet-stream")
    func missingContentTypeThrows() {
        let body = Data(#"{"id":1,"name":"Ada"}"#.utf8)
        let expectedMediaType: MediaType = .applicationOctetStream
        let output = RESTServiceResponse(data: body, response: HTTPResponse(status: .ok), url: #URL("https://api.example.com/resource"))
        let sut = JSONDecoder()

        let actual = #expect(throws: ContentDecodingError.self) { try sut.decode(Account.self, from: output) }

        guard case .unsupportedMediaType(let mediaType) = actual else {
            Issue.record("Expected unsupportedMediaType, got \(String(describing: actual))")
            return
        }
        #expect(mediaType == expectedMediaType)
    }

    @Test("Content that doesn't decode throws decodingFailed carrying the DecodingError")
    func undecodableContentThrows() {
        let body = Data(#"{"id":"one","name":"Ada"}"#.utf8)
        let expectedKey: String = "id"
        let output = RESTServiceResponse(data: body, response: HTTPResponse(status: .ok, headerFields: [.contentType: "application/json"]), url: #URL("https://api.example.com/resource"))
        let sut = JSONDecoder()

        let actual = #expect(throws: ContentDecodingError.self) { try sut.decode(Account.self, from: output) }

        guard case .decodingFailed(let error) = actual, case .typeMismatch(_, let context) = error as? DecodingError else {
            Issue.record("Expected decodingFailed with a typeMismatch, got \(String(describing: actual))")
            return
        }
        #expect(context.codingPath.map(\.stringValue) == [expectedKey])
    }

    @Test("A ContentDecodingError the decoder itself throws comes back wrapped in decodingFailed")
    func decodersOwnContentDecodingErrorIsWrapped() {
        let body = Data("hello".utf8)
        let output = RESTServiceResponse(data: body, response: HTTPResponse(status: .ok, headerFields: [.contentType: "text/plain"]), url: #URL("https://api.example.com/resource"))
        let sut = NoContentThrowingDecoder()

        let actual = #expect(throws: ContentDecodingError.self) { try sut.decode(String.self, from: output) }

        guard case .decodingFailed(let error) = actual, case .noContent = error as? ContentDecodingError else {
            Issue.record("Expected decodingFailed carrying noContent, got \(String(describing: actual))")
            return
        }
    }
}
