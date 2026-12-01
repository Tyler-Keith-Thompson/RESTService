// The examples of the "Sending over a URLSession" article, verbatim, so the article cannot drift
// from the code.

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Logging
import RESTServiceTestSupport
import RESTServiceURLSession
import Testing
import URLMacro

// Sending over a URLSession, Caching: from here to the end of the extension.
extension Container {
    /// The session forecast requests go over, keeping their responses in memory.
    static let forecastSession = Factory(scope: .cached) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = URLCache(memoryCapacity: 20_000_000, diskCapacity: 0, diskPath: nil)
        configuration.requestCachePolicy = .useProtocolCachePolicy
        return URLSession(configuration: configuration)
    }
}

// Sending over a URLSession, Caching: from here to the end of
// `bodyIfChanged(at:from:storedTag:)`.
/// The body at `url`, or `nil` when the copy tagged `storedTag` is still current.
func bodyIfChanged(at url: URL, from client: any RESTService, storedTag: EntityTag) async throws -> Data? {
    let output = try await client.get(url) {
        var request = $0
        request.headerFields.setValue(IfNoneMatch.entityTags([storedTag]))
        return request
    }.execute()
    return output.response.status == .notModified ? nil : output.data
}

// Sending over a URLSession, Caching: from here to the end of the extension.
extension Container {
    /// The session for requests that carry their own validators, so each 304 reaches the caller.
    static let revalidatingSession = Factory(scope: .cached) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration)
    }
}

@Suite("Article examples: sending over a URLSession", .timeLimit(.minutes(1)))
struct SendingOverURLSessionExamplesTests {
    @Test("The forecast session caches in memory alone, up to 20 MB, under the protocol's cache policy")
    func forecastSessionCachesInMemory() {
        withTestContainer {
            let expectedMemoryCapacity: Int = 20_000_000
            let expectedDiskCapacity: Int = 0
            let expectedPolicy: URLRequest.CachePolicy = .useProtocolCachePolicy
            Container.forecastSession.useProduction()

            let sut = Container.forecastSession()

            #expect(sut.configuration.urlCache?.memoryCapacity == expectedMemoryCapacity)
            #expect(sut.configuration.urlCache?.diskCapacity == expectedDiskCapacity)
            #expect(sut.configuration.requestCachePolicy == expectedPolicy)
        }
    }

    @Test("The revalidating session's policy ignores the local cache")
    func revalidatingSessionIgnoresLocalCache() {
        withTestContainer {
            let expectedPolicy: URLRequest.CachePolicy = .reloadIgnoringLocalCacheData
            Container.revalidatingSession.useProduction()

            let sut = Container.revalidatingSession()

            #expect(sut.configuration.requestCachePolicy == expectedPolicy)
        }
    }

    // A URLProtocol stub answers in URLCache's place, holding no stored response and storing
    // none, so these tests don't exercise URLCache's own revalidation. They pin only what
    // RESTService does with the 304 the transport hands back.
    @Test("A transport's 304 to a request carrying its own If-None-Match comes back as the response, with empty data; the stub bypasses URLCache")
    func ownIfNoneMatchGetsTransportNotModified() async throws {
        try await withTestContainer {
            let url = #URL("https://api.github.com/repos/apple/swift")
            let storedTag = try EntityTag(opaqueTag: "v1")
            let expectedFieldValue: String = #""v1""#
            let expectedStatus: HTTPResponse.Status = .notModified
            let expectedData = Data()
            let expectedETag = storedTag
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(status: .notModified, headerFields: [.eTag: #""v1""#])))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))

            let actual = try await sut.get(url) {
                var request = $0
                request.headerFields.setValue(IfNoneMatch.entityTags([storedTag]))
                return request
            }.execute()

            #expect(session.receivedRequests.first?.headerFields[.ifNoneMatch] == expectedFieldValue)
            #expect(actual.response.status == expectedStatus)
            #expect(actual.data == expectedData)
            #expect(try actual.response.headerFields.value(EntityTag.self) == expectedETag)
        }
    }

    @Test("bodyIfChanged gives nil for a transport's 304; the stub bypasses URLCache")
    func bodyIfChangedNotModified() async throws {
        try await withTestContainer {
            let url = #URL("https://api.github.com/repos/apple/swift")
            let storedTag = try EntityTag(opaqueTag: "v1", isWeak: true)
            let expectedFieldValue: String = #"W/"v1""#
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(status: .notModified)))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let client = Container.RESTService(RESTServiceConfiguration(session: session))

            let actual = try await bodyIfChanged(at: url, from: client, storedTag: storedTag)

            #expect(actual == nil)
            #expect(session.receivedRequests.first?.headerFields[.ifNoneMatch] == expectedFieldValue)
        }
    }

    @Test("bodyIfChanged gives a 200's body when the stored copy is no longer current")
    func bodyIfChangedModified() async throws {
        try await withTestContainer {
            let url = #URL("https://api.github.com/repos/apple/swift")
            let storedTag = try EntityTag(opaqueTag: "v1")
            let expected = Data(#"{"name":"swift","stargazers_count":70001}"#.utf8)
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(headerFields: [.eTag: #""v2""#], body: expected)))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let client = Container.RESTService(RESTServiceConfiguration(session: session))

            let actual = try await bodyIfChanged(at: url, from: client, storedTag: storedTag)

            #expect(actual == expected)
        }
    }
}
