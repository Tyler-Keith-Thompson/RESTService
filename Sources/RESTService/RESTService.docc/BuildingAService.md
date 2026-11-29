# Building a service with its own configuration

Build a client for one API on RESTService, with its own session, base URL and default header
fields, and register it on `Container` for its callers.

## Overview

A service built on the client speaks one API. It holds a client built from the configuration its
requests share, turns the client's responses into the API's models, and is the only type its
callers know. This article builds a small client for GitHub's REST API: it reads a repository and
pages through an owner's repositories, sending a bearer token when the app has one.

### The service's API

The service is a protocol whose methods return units of work, as the client's do, so callers
compose, retry and cancel them. Marked `@Mockable`, it gets a `MockGitHubService` in debug builds
for its callers' tests.

```swift
import Foundation
import Mockable
import RESTService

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
```

### Its factories

Each thing a test may replace gets a factory of its own: the session, the credentials and the
service. The session is `.cached`, so every request shares one connection pool, and its
configuration is the place for what a `URLSession` decides, such as timeouts and caching. The
credentials are none until the app signs in. The service is built afresh each time it is
resolved, which costs only a client, and returns the protocol, so a test can register a mock in
its place.

```swift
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
```

### The implementation

The implementation resolves its client from ``DependencyInjection/Container/RESTService`` in its
initializer, with a ``RESTServiceConfiguration`` holding GitHub's base URL, the default header
fields and the session. The injection macros of DependencyInjection 1.0.23, the lowest version
RESTService accepts, don't take a factory's parameter, so the initializer calls the factory
itself. The default fields hold an `Accept` field and, once the app has signed in, an
``Authorization`` set with ``HTTPTypes/HTTPFields/setValue(_:)``.

Each method describes its result as a chain of operators. A repository maps the output to its
body and decodes it with Afluent's `decode`. A page of repositories responds to rate limiting
(see <doc:HandlingRateLimits>), then reads its body and its `Link` field in one `tryMap`:
``WebLinks/url(for:)`` with ``WebLink/RelationType/next`` gives the next page's URL, resolved
against the URL the page was read from, or `nil` on the last page.

```swift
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
```

A body that doesn't decode throws the decoder's `DecodingError`, and a `Link` field that breaks
the grammar throws ``MalformedWebLink``. A 4xx or 5xx never reaches the decoder: it throws
``HTTPClientError`` or ``HTTPServerError`` first, so `catch HTTPClientError.notFound` handles a
repository that doesn't exist.

### Resolving the service

Callers name the protocol, never the implementation, and resolve it with the injection macros:
`@Injected` resolves on every read, `@LazyInjected` on the first, and `@ConstructorInjected` when
the caller is made. This one reads every page of an owner's repositories:

```swift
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
```

### Registering credentials

The app registers the credentials once it has a token, before it resolves the service, as the
service reads them when it is built. ``Credentials/bearer(_:)`` throws
``MalformedAuthentication`` for a token that isn't a token68, such as one holding a space.

```swift
/// Sends `token` with every GitHub request from now on.
func signIn(token: String) throws {
    let authorization = Authorization(try .bearer(token))
    Container.gitHubAuthorization.register { authorization }
}
```

### How the configuration applies

A URL without a scheme resolves against the base URL as RFC 3986 describes, so with
`https://api.github.com/`, `URL(string: "rate_limit")` goes to `https://api.github.com/rate_limit`.
A base that doesn't end in a slash loses its last path segment: `https://api.example.com/v2` with
`forecast` gives `https://api.example.com/forecast`. The base's own query is dropped. A URL with
a scheme ignores the base.

The default header fields go only to the base URL's origin: its scheme, host and port, with a
missing port read as the scheme's default. A request to any other server, through an absolute URL
or a `//host` reference, starts without them, so the `Authorization` above reaches GitHub alone,
even when a `Link` field points elsewhere. Without a base URL, every request gets them. A request
modifier receives the default header fields in the `HTTPRequest`, so it can replace one by
setting a field with the same name, or remove one.

A TRACE never gets the default header fields, because its response echoes the request, and
RFC 9110 §9.3.8 says a client must not send fields with sensitive data, such as stored
credentials, in one. When a request modifier turns another method into TRACE, the defaults it
still returns unchanged are removed, and the fields it set itself are sent. A TRACE can't carry a
body either: a non-empty one throws ``RESTServiceError/invalidRequest`` and sends nothing.

### Testing the service

The service's tests resolve it through its factory with `Container.gitHubService.useProduction()`
and either register a mock client or resolve the real one over a stubbed session.
<doc:TestingCodeThatUsesTheClient> shows both.
