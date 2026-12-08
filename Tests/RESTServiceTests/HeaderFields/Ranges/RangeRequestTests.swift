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

@Suite("RESTService: range requests", .timeLimit(.minutes(1)))
struct RangeRequestTests {
    @Test("A modifier's Range and If-Range are sent, and a 206 comes back as the response with its Accept-Ranges readable")
    func resumesWithRangeAndIfRange() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/files/video")
            let entityTag = try EntityTag(opaqueTag: "v1")
            let received: UInt64 = 1000
            let expectedRange: String = "bytes=1000-"
            let expectedIfRange: String = #""v1""#
            let expectedStatus: HTTPResponse.Status = .partialContent
            let expectedData = Data("rest".utf8)
            let expectedUnits: [RangeUnit] = [.bytes]
            let stubbed = StubbedResponse(status: .partialContent, headerFields: [.acceptRanges: "bytes", .contentRange: "bytes 1000-1003/1004"], body: expectedData)
            let session = URLSession.stubbed(NetworkStub(url, respond: stubbed))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))

            let actual = try await sut.get(url) {
                var request = $0
                request.headerFields.setValue(try RangesSpecifier(unit: .bytes, rangeSet: [.intRange(firstPosition: received, lastPosition: nil)]))
                request.headerFields.setValue(try IfRange(entityTag: entityTag))
                return request
            }.execute()

            let actualSent = try #require(session.receivedRequests.first)
            #expect(actualSent.headerFields[.range] == expectedRange)
            #expect(actualSent.headerFields[.ifRange] == expectedIfRange)
            #expect(actual.response.status == expectedStatus)
            #expect(actual.data == expectedData)
            #expect(try actual.response.headerFields.value(AcceptRanges.self)?.units == expectedUnits)
        }
    }

    @Test("A 206's Content-Range reads through the client as the range it encloses")
    func partialContentCarriesContentRange() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/files/video")
            let expected = try ContentRange(unit: "bytes", range: .satisfied(1000 ... 1003, completeLength: 1004))
            let stubbed = StubbedResponse(status: .partialContent, headerFields: [.contentRange: "bytes 1000-1003/1004"], body: Data("rest".utf8))
            let session = URLSession.stubbed(NetworkStub(url, respond: stubbed))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))

            let response = try await sut.get(url).execute().response

            let actual = try response.headerFields.value(ContentRange.self)
            #expect(actual == expected)
        }
    }

    @Test("A 416's unsatisfied Content-Range reads from the thrown HTTPClientError")
    func rangeNotSatisfiableCarriesContentRange() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/files/video")
            let expected = try ContentRange(unit: "bytes", range: .unsatisfied(completeLength: 1004))
            let stubbed = StubbedResponse(status: .rangeNotSatisfiable, headerFields: [.contentRange: "bytes */1004"])
            let session = URLSession.stubbed(NetworkStub(url, respond: stubbed))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))

            func get() async throws {
                _ = try await sut.get(url).execute()
            }
            let error = await #expect(throws: HTTPClientError.rangeNotSatisfiable) { try await get() }

            let actual = try #require(try error?.response?.headerFields.value(ContentRange.self))
            #expect(actual == expected)
        }
    }

    @Test("A 206 whose Content-Range ends before it starts throws MalformedContentRange when read (RFC 9110 §14.4)")
    func malformedContentRangeThrows() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/files/video")
            let stubbed = StubbedResponse(status: .partialContent, headerFields: [.contentRange: "bytes 1003-1000/1004"], body: Data("rest".utf8))
            let session = URLSession.stubbed(NetworkStub(url, respond: stubbed))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))

            let response = try await sut.get(url).execute().response

            func read() throws {
                _ = try response.headerFields.value(ContentRange.self)
            }
            #expect(throws: MalformedContentRange.self) { try read() }
        }
    }
}
