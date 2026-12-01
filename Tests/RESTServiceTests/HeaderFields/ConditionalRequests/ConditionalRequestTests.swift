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

@Suite("RESTService: conditional requests", .timeLimit(.minutes(1)))
struct ConditionalRequestTests {
    @Test("A modifier's If-None-Match list is sent, and a 304 comes back as the response")
    func ifNoneMatchGetsNotModified() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users/1")
            let storedTags = try [EntityTag(opaqueTag: "v1"), EntityTag(opaqueTag: "v2", isWeak: true)]
            let expectedFieldValue: String = #""v1", W/"v2""#
            let expectedStatus: HTTPResponse.Status = .notModified
            let expectedData = Data()
            let expectedETag = try EntityTag(opaqueTag: "v2", isWeak: true)
            let stubbed = StubbedResponse(status: .notModified, headerFields: [.eTag: #"W/"v2""#])
            let session = URLSession.stubbed(NetworkStub(url, respond: stubbed))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            let actual = try await sut.get(url) {
                var request = $0
                request.headerFields.setValue(IfNoneMatch.entityTags(storedTags))
                return request
            }.execute()

            let actualSent = try #require(session.receivedRequests.first)
            #expect(actualSent.headerFields[.ifNoneMatch] == expectedFieldValue)
            #expect(try actualSent.headerFields.value(IfNoneMatch.self) == .entityTags(storedTags))
            #expect(actual.response.status == expectedStatus)
            #expect(actual.data == expectedData)
            #expect(try actual.response.headerFields.value(EntityTag.self) == expectedETag)
        }
    }

    @Test("A PUT with If-Match whose tag changed throws preconditionFailed carrying the 412 response")
    func ifMatchGetsPreconditionFailed() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/documents/1")
            let readTag = try EntityTag(opaqueTag: "rev-1")
            let expectedFieldValue: String = #""rev-1""#
            let expectedStatus: HTTPResponse.Status = .preconditionFailed
            let expectedBody = Data(#"{"title":"Precondition Failed"}"#.utf8)
            let expectedCurrentTag = try EntityTag(opaqueTag: "rev-2")
            let stubbed = StubbedResponse(status: .preconditionFailed, headerFields: [.eTag: #""rev-2""#], body: expectedBody)
            let session = URLSession.stubbed(NetworkStub(url, method: .put, respond: stubbed))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            func put() async throws {
                _ = try await sut.put(url, body: Data("edited".utf8)) {
                    var request = $0
                    request.headerFields.setValue(IfMatch.entityTags([readTag]))
                    return request
                }.execute()
            }
            let actual = await #expect(throws: HTTPClientError.preconditionFailed) { try await put() }

            let actualSent = try #require(session.receivedRequests.first)
            #expect(actualSent.headerFields[.ifMatch] == expectedFieldValue)
            #expect(actual?.response?.status == expectedStatus)
            #expect(actual?.data == expectedBody)
            #expect(try actual?.response?.headerFields.value(EntityTag.self) == expectedCurrentTag)
        }
    }

    @Test("If-Match * is sent as *")
    func ifMatchAny() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/documents/1")
            let expectedFieldValue: String = "*"
            let session = URLSession.stubbed(NetworkStub(url, method: .delete, respond: StubbedResponse(status: .noContent)))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            _ = try await sut.delete(url) {
                var request = $0
                request.headerFields.setValue(IfMatch.any)
                return request
            }.execute()

            let actual = try #require(session.receivedRequests.first)
            #expect(actual.headerFields[.ifMatch] == expectedFieldValue)
        }
    }

    @Test("A response's Last-Modified is read, and sent back as If-Modified-Since")
    func lastModifiedThenIfModifiedSince() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/report")
            let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)
            let expectedLastModified = Date(timeIntervalSince1970: 784_111_777)
            let expectedFieldValue: String = "Sun, 06 Nov 1994 08:49:37 GMT"
            let expectedStatus: HTTPResponse.Status = .notModified
            let session = URLSession.stubbed(
                NetworkStub(url, respond: StubbedResponse(headerFields: [.lastModified: "Sunday, 06-Nov-94 08:49:37 GMT"], body: Data("report".utf8))),
                NetworkStub(url, respond: StubbedResponse(status: .notModified))
            )
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))
            let first = try await sut.get(url).execute()
            let lastModified = try #require(try first.response.headerFields.value(LastModified.self, context: receivedAt))

            let actual = try await sut.get(url) {
                var request = $0
                request.headerFields.setValue(IfModifiedSince(lastModified.date))
                return request
            }.execute()

            #expect(lastModified.date == expectedLastModified)
            let actualSent = try #require(session.receivedRequests.last)
            #expect(actualSent.headerFields[.ifModifiedSince] == expectedFieldValue)
            #expect(actual.response.status == expectedStatus)
        }
    }

    @Test("A PUT with If-Unmodified-Since sends the date, and a 412 throws preconditionFailed")
    func ifUnmodifiedSinceGetsPreconditionFailed() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/documents/1")
            let expectedFieldValue: String = "Sun, 06 Nov 1994 08:49:37 GMT"
            let expectedStatus: HTTPResponse.Status = .preconditionFailed
            let session = URLSession.stubbed(NetworkStub(url, method: .put, respond: StubbedResponse(status: .preconditionFailed)))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            func put() async throws {
                _ = try await sut.put(url, body: Data("edited".utf8)) {
                    var request = $0
                    request.headerFields.setValue(IfUnmodifiedSince(Date(timeIntervalSince1970: 784_111_777)))
                    return request
                }.execute()
            }
            let actual = await #expect(throws: HTTPClientError.preconditionFailed) { try await put() }

            let actualSent = try #require(session.receivedRequests.first)
            #expect(actualSent.headerFields[.ifUnmodifiedSince] == expectedFieldValue)
            #expect(actual?.response?.status == expectedStatus)
        }
    }

    @Test("A malformed ETag in a response throws MalformedEntityTag when read, while the response still arrives")
    func malformedETagInResponse() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users/1")
            let expectedStatus: HTTPResponse.Status = .ok
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(headerFields: [.eTag: "unquoted"])))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            let actual = try await sut.get(url).execute()

            #expect(actual.response.status == expectedStatus)
            func readETag() throws {
                _ = try actual.response.headerFields.value(EntityTag.self)
            }
            #expect(throws: MalformedEntityTag()) { try readETag() }
        }
    }
}
