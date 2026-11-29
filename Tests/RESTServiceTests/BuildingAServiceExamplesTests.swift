// The examples of the "Building a service with its own configuration" article, verbatim, so the
// article cannot drift from the code.

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Logging
import Mockable
import RESTService
import RESTServiceTestSupport
import Testing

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

/// One page of a list of repositories, and the URL of the page after it.
struct RepositoryPage: Equatable, Sendable {
    let repositories: [Repository]
    let next: URL?
}

/// The part of GitHub's REST API the app uses.
@Mockable
protocol GitHubService: Sendable {
    /// The repository `name` that `owner` owns.
    func repository(owner: String, name: String) -> any AsynchronousUnitOfWork<Repository>
    /// The first page of the repositories `owner` owns.
    func repositories(of owner: String) -> any AsynchronousUnitOfWork<RepositoryPage>
    /// The page of repositories at `page`, a URL a previous page's `next` gave.
    func repositories(at page: URL) -> any AsynchronousUnitOfWork<RepositoryPage>
}

// Building a service with its own configuration, Its factories: from here to the end of the
// extension.
extension Container {
    /// The session GitHub requests go over.
    static let gitHubSession = Factory(scope: .cached) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        return URLSession(configuration: configuration)
    }

    /// The credentials GitHub requests carry; none by default, so requests are anonymous.
    static let gitHubAuthorization = Factory { nil as Authorization? }

    /// The app's GitHub service.
    static let gitHubService = Factory { _GitHubService() as GitHubService }
}

// Building a service with its own configuration, The implementation: from here to the end of
// `_GitHubService`.
struct _GitHubService: GitHubService {
    // A literal that parses, so the unwrap can't fail.
    private static let api = URL(string: "https://api.github.com/")!

    private let restService: any RESTService

    init() {
        var headerFields: HTTPFields = [.accept: "application/vnd.github+json"]
        if let authorization = Container.gitHubAuthorization() {
            headerFields.setValue(authorization)
        }
        restService = Container.RESTService(RESTServiceConfiguration(
            baseURL: Self.api,
            headerFields: headerFields,
            session: Container.gitHubSession()
        ))
    }

    func repository(owner: String, name: String) -> any AsynchronousUnitOfWork<Repository> {
        restService.get(Self.api.appending(path: "repos/\(owner)/\(name)"))
            .map(\.data)
            .decode(type: Repository.self, decoder: JSONDecoder())
    }

    func repositories(of owner: String) -> any AsynchronousUnitOfWork<RepositoryPage> {
        repositories(at: Self.api.appending(path: "users/\(owner)/repos"))
    }

    func repositories(at page: URL) -> any AsynchronousUnitOfWork<RepositoryPage> {
        restService.get(page)
            .respondToRateLimiting(fallback: {
                ExponentialBackoffStrategy(initialDelay: .seconds(1), maxDelay: .seconds(60), jitter: .full())
            })
            .tryMap { output in
                RepositoryPage(
                    repositories: try JSONDecoder().decode([Repository].self, from: output.data),
                    next: try output.response.headerFields.value(WebLinks.self, context: page)?.url(for: .next)
                )
            }
    }
}

// Building a service with its own configuration, Resolving the service: from here to the end of
// `RepositoryList`.
/// Every repository an owner has, read a page at a time.
struct RepositoryList {
    @Injected(Container.gitHubService) var gitHub: any GitHubService

    func repositories(of owner: String) async throws -> [Repository] {
        var page = try await gitHub.repositories(of: owner).execute()
        var repositories = page.repositories
        while let next = page.next {
            page = try await gitHub.repositories(at: next).execute()
            repositories += page.repositories
        }
        return repositories
    }
}

// Building a service with its own configuration, Registering credentials: from here to the end of
// `signIn(token:)`.
/// Sends `token` with every GitHub request from now on.
func signIn(token: String) throws {
    let authorization = Authorization(try .bearer(token))
    Container.gitHubAuthorization.register { authorization }
}

@Suite("Article examples: building a service", .timeLimit(.minutes(1)))
struct BuildingAServiceExamplesTests {
    @Test("The service decodes a repository from the client's body, with Accept among its default fields")
    func decodesRepository() async throws {
        try await withTestContainer {
            let url = try #require(URL(string: "https://api.github.com/repos/apple/swift"))
            let body = Data(#"{"name":"swift","stargazers_count":70000}"#.utf8)
            let expected = Repository(name: "swift", stargazersCount: 70000)
            let expectedAccept: String = "application/vnd.github+json"
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(body: body)))
            Container.gitHubSession.register { session }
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
            let first = try #require(URL(string: "https://api.github.com/users/octocat/repos"))
            let second = try #require(URL(string: "https://api.github.com/users/octocat/repos?page=2"))
            let link: String = #"<https://api.github.com/users/octocat/repos?page=2>; rel="next""#
            let expected = [Repository(name: "one", stargazersCount: 1), Repository(name: "two", stargazersCount: 2)]
            let expectedAuthorization: [String?] = ["Bearer secret", "Bearer secret"]
            let session = URLSession.stubbed(
                NetworkStub(first, respond: StubbedResponse(headerFields: [WebLinks.fieldName: link], body: Data(#"[{"name":"one","stargazers_count":1}]"#.utf8))),
                NetworkStub(second, respond: StubbedResponse(body: Data(#"[{"name":"two","stargazers_count":2}]"#.utf8)))
            )
            Container.gitHubSession.register { session }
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
}
