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
compose, retry and cancel them. A list that comes a page at a time is an asynchronous sequence of
pages instead, each read when the caller asks for it. Marked `@Mockable`, it gets a `MockGitHubService` in debug builds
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

/// The part of GitHub's REST API the app uses.
@Mockable
protocol GitHubService: Sendable {
    /// The repository `name` that `owner` owns.
    func repository(owner: String, name: String) -> any AsynchronousUnitOfWork<Repository>
    /// The repositories `owner` owns, a page at a time.
    func repositories(of owner: String) -> any AsyncSequence<[Repository], any Error>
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
body and decodes it with Afluent's `decode`. An owner's repositories are ``Pages`` from the first
page's URL, each read by a GET that responds to rate limiting (see <doc:HandlingRateLimits>),
and `map` decodes each page's body. See "Following pages" below for how the next page is found.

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

    func repositories(of owner: String) -> any AsyncSequence<[Repository], any Error> {
        Pages(startingAt: Self.api.appending(path: "users/\(owner)/repos")) { page in
            restService.get(page)
                .respondToRateLimiting(fallback: {
                    ExponentialBackoffStrategy(initialDelay: .seconds(1), maxDelay: .seconds(60), jitter: .full())
                })
        }
        .map { try JSONDecoder().decode([Repository].self, from: $0.data) }
    }
}
```

A body that doesn't decode throws the decoder's `DecodingError`, and a `Link` field that breaks
the grammar throws ``MalformedWebLink``. A 4xx or 5xx never reaches the decoder: it throws
``HTTPClientError`` or ``HTTPServerError`` first, so `catch HTTPClientError.notFound` handles a
repository that doesn't exist.

### Following pages

``Pages`` reads one page each time its iterator's `next()` is called, so nothing is sent until a
caller iterates, and a caller that stops after the first page sends one request. A task cancelled
between pages sends nothing more and throws `CancellationError`. Each page's work comes from the
closure, so the operators a page needs, such as `respondToRateLimiting` here, apply to every page
and are the only retries made.

The next page is the target of the page's `Link` field with the relation type ``WebLink/RelationType/next``
(RFC 8288), as ``WebLinks/url(for:)`` finds it: the first such link without an `anchor`, with
`next` read in any case, resolved against the URL the page was read from. The sequence ends after
a page without one. An API that puts the next page's URL in the body instead passes a `next`
closure that reads it from each page's output.

A page's error ends the sequence, and so does a malformed `Link` field, which throws from the
call after its page, so that page still arrives. A `next` link back to a page already read throws
``PageCycle``, as following it would never end. A `next` link to another server gets none of the
default header fields, as "How the configuration applies" below explains, so the `Authorization` stays with GitHub.

### Resolving the service

Callers name the protocol, never the implementation, and resolve it with the injection macros:
`@Injected` resolves on every read, `@LazyInjected` on the first, and `@ConstructorInjected` when
the caller is made. This one reads every page of an owner's repositories:

```swift
/// Every repository an owner has, read a page at a time.
struct RepositoryList {
    @Injected(Container.gitHubService) var gitHub: any GitHubService

    func repositories(of owner: String) async throws -> [Repository] {
        try await gitHub.repositories(of: owner).reduce([], +)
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
