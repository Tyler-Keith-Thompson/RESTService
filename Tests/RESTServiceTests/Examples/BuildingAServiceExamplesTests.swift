// The examples of the "Building a service with its own configuration" article, verbatim, so the
// article cannot drift from the code.

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Logging
import Mockable
import RESTService
import RESTServiceContent
import RESTServiceTestSupport
import Testing
import URLMacro

// Building a service with its own configuration, The service's API: from here to the end of
// `GitHubService`.
/// A repository, as GitHub's REST API describes one.
struct Repository: Decodable, Equatable, Sendable {
    let name: String
    let stargazersCount: Int

    enum CodingKeys: String, CodingKey {
        case name
        case stargazersCount = "stargazers_count"
    }
}

/// The part of GitHub's REST API the app uses.
@Mockable
protocol GitHubService: Sendable {
    /// The repository `name` that `owner` owns.
    func repository(owner: String, name: String) -> any AsynchronousUnitOfWork<Repository>
    /// The repositories `owner` owns, a page at a time.
    func repositories(of owner: String) -> any AsyncSequence<[Repository], any Error>
}

// Building a service with its own configuration, Its factories: from here to the end of the
// extension.
extension Container {
    /// The transport GitHub requests go over, with a session of its own.
    static let gitHubTransport = Factory(scope: .cached) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        return Container.RESTServiceURLSessionTransport(URLSession(configuration: configuration))
    }

    /// The credentials GitHub requests carry; none by default, so requests are anonymous.
    static let gitHubAuthorization = Factory { nil as Authorization? }

    /// The app's GitHub service.
    static let gitHubService = Factory { _GitHubService() as GitHubService }
}

// Building a service with its own configuration, The implementation: from here to the end of
// `_GitHubService`.
struct _GitHubService: GitHubService {
    private static let api = #URL("https://api.github.com/")

    private static var configuration: RESTServiceConfiguration {
        var headerFields: HTTPFields = [.accept: "application/vnd.github+json"]
        if let authorization = Container.gitHubAuthorization() {
            headerFields.setValue(authorization)
        }
        return RESTServiceConfiguration(baseURL: api, headerFields: headerFields, transport: Container.gitHubTransport())
    }

    @ConstructorInjected(Container.RESTService, Self.configuration)
    private var restService: any RESTService

    func repository(owner: String, name: String) -> any AsynchronousUnitOfWork<Repository> {
        restService.get(Self.api.appending(path: "repos/\(owner)/\(name)"))
            .decode(type: Repository.self, decoder: JSONDecoder())
    }

    func repositories(of owner: String) -> any AsyncSequence<[Repository], any Error> {
        Pages(startingAt: Self.api.appending(path: "users/\(owner)/repos")) { page in
            restService.get(page)
                .respondToRateLimiting(fallback: {
                    ExponentialBackoffStrategy(initialDelay: .seconds(1), maxDelay: .seconds(60), jitter: .full())
                })
        }
        .map { try JSONDecoder().decode([Repository].self, from: $0) }
    }
}

// Building a service with its own configuration, Resolving the service: from here to the end of
// `RepositoryList`.
/// Every repository an owner has, read a page at a time.
struct RepositoryList {
    @Injected(Container.gitHubService) var gitHub: any GitHubService

    func repositories(of owner: String) async throws -> [Repository] {
        try await gitHub.repositories(of: owner).reduce([], +)
    }
}

// Building a service with its own configuration, Registering credentials: from here to the end of
// `signIn(token:)`.
/// Sends `token` with every GitHub request from now on.
func signIn(token: String) throws {
    let authorization = Authorization(try .bearer(token))
    Container.gitHubAuthorization.register { authorization }
}

// Building a service with its own configuration, Caching with the URLSession transport: from here to the end of the extension.
extension Container {
    /// The session forecast requests go over, keeping their responses in memory.
    static let forecastSession = Factory(scope: .cached) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = URLCache(memoryCapacity: 20_000_000, diskCapacity: 0, diskPath: nil)
        configuration.requestCachePolicy = .useProtocolCachePolicy
        return URLSession(configuration: configuration)
    }
}

// Building a service with its own configuration, Caching with the URLSession transport: from here to the end of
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

// Building a service with its own configuration, Caching with the URLSession transport: from here to the end of the extension.
extension Container {
    /// The session for requests that carry their own validators, so each 304 reaches the caller.
    static let revalidatingSession = Factory(scope: .cached) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration)
    }
}

@Suite("Article examples: building a service", .timeLimit(.minutes(1)))
struct BuildingAServiceExamplesTests {
    @Test("The service decodes a repository from the client's JSON body, with Accept among its default fields")
    func decodesRepository() async throws {
        try await withTestContainer {
            let url = #URL("https://api.github.com/repos/apple/swift")
            let body = Data(#"{"name":"swift","stargazers_count":70000}"#.utf8)
            let expected = Repository(name: "swift", stargazersCount: 70000)
            let expectedAccept: String = "application/vnd.github+json"
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(headerFields: [.contentType: "application/json; charset=utf-8"], body: body)))
            Container.gitHubTransport.register { Container.RESTServiceURLSessionTransport(session) }
            Container.RESTServiceURLSessionTransport.useProduction()
            Container.gitHubAuthorization.register { nil }
            Container.gitHubService.useProduction()
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.gitHubService()

            let actual = try await sut.repository(owner: "apple", name: "swift").execute()

            #expect(actual == expected)
            #expect(session.receivedRequests.first?.headerFields[.accept] == expectedAccept)
            #expect(session.receivedRequests.first?.headerFields[.authorization] == nil)
        }
    }

    @Test("A caller resolving the service with @Injected follows the Link field's next page, each page carrying the registered Authorization")
    func listFollowsPages() async throws {
        try await withTestContainer {
            let first = #URL("https://api.github.com/users/octocat/repos")
            let second = #URL("https://api.github.com/users/octocat/repos?page=2")
            let link: String = #"<https://api.github.com/users/octocat/repos?page=2>; rel="next""#
            let expected = [Repository(name: "one", stargazersCount: 1), Repository(name: "two", stargazersCount: 2)]
            let expectedAuthorization: [String?] = ["Bearer secret", "Bearer secret"]
            let session = URLSession.stubbed(
                NetworkStub(first, respond: StubbedResponse(headerFields: [.contentType: "application/json; charset=utf-8", WebLinks.fieldName: link], body: Data(#"[{"name":"one","stargazers_count":1}]"#.utf8))),
                NetworkStub(second, respond: StubbedResponse(headerFields: [.contentType: "application/json; charset=utf-8"], body: Data(#"[{"name":"two","stargazers_count":2}]"#.utf8)))
            )
            Container.gitHubTransport.register { Container.RESTServiceURLSessionTransport(session) }
            Container.RESTServiceURLSessionTransport.useProduction()
            try signIn(token: "secret")
            Container.gitHubService.useProduction()
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceClock.register { AnyClock(ImmediateClock()) }
            let sut = RepositoryList()

            let actual = try await sut.repositories(of: "octocat")

            #expect(actual == expected)
            #expect(session.receivedRequests.map { $0.headerFields[.authorization] } == expectedAuthorization)
        }
    }

    @Test("A token that isn't a token68 throws MalformedAuthentication when signing in")
    func malformedTokenThrows() {
        withTestContainer {
            let token: String = "not a token"

            #expect(throws: MalformedAuthentication.self) { try signIn(token: token) }
        }
    }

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
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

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
            let client = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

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
            let client = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            let actual = try await bodyIfChanged(at: url, from: client, storedTag: storedTag)

            #expect(actual == expected)
        }
    }
}
