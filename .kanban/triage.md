# RESTService: triage charter

## What it is
RESTService is the owner's production HTTP client library for Swift. It grew out of the
RESTService module in the SlackTakeHome concept (`~/workspace/SlackTakeHome/Modules/RESTService`).
It supports every HTTP method and turns the HTTP spec into types: methods, status codes, headers
and their typed values (for example the `Retry-After` header on a rate-limited response). Requests
are returned as Afluent units of work, and the client is wired up through the owner's
DependencyInjection framework. It is built for composability: the client is a protocol that is
trivial to mock, it takes a supplied `URLSession`, and each specific service built on it can carry
its own configuration.

## In scope
- The client protocol (`@Mockable`), its internal `_RESTService` conformer and its `Container`
  factory.
- Every HTTP method: GET, HEAD, POST, PUT, PATCH, DELETE, OPTIONS, TRACE, and extension
  methods. CONNECT is refused with `invalidRequest` (URLSession can't open a tunnel), not
  offered as a spelling.
- HTTP vocabulary as types: methods, status codes and their classes, header fields, and typed
  parsing and serializing of common header values (`Retry-After`, `Content-Type`,
  `Cache-Control`, `ETag`, `Location`, `Authorization`, `WWW-Authenticate`, `Link`, ...), per the
  RFCs (9110, 9111 and the header-specific ones).
- Typed responses, so a caller can branch on what the server said (rate limited, retry after N,
  not modified, redirect) without reading raw strings.
- Composable request building (modifiers that return a new request) and response handling
  (Afluent operators such as validation, decoding and retry honoring `Retry-After`).
- Configuration per service: a supplied `URLSession`, base URL, default headers.
- Test support for stubbing the network through a supplied `URLSession`, and fuzz targets for
  header parsers.
- DocC and README examples (the examples are tests).

## Not in scope
- N1. Domain services (a GitHub client, a Slack client). Those are built on top of RESTService in
  the projects that use them.
- N2. Servers, routing and HTTP serving. This is a client. Server work belongs in a `server`-type
  project (Hummingbird).
- N3. A network stack of its own (sockets, a hand-written HTTP/1.1 or HTTP/2 implementation).
  Transports wrap an existing client, `URLSession` or AsyncHTTPClient, behind the transport seam
  (D5); a transport over any other client is out of scope.
- N4. UI, view models or app code. This is a library with no views.
- N5. Global mutable configuration or singletons beyond the DI factory. Configuration travels
  with the service value (house rules: value types, no shared mutable state through globals).
- N6. Wrapping a third-party HTTP client (Alamofire and the like). The house rule prefers
  Foundation and Apple's packages.
- N7. WebSockets, and any other protocol a connection upgrades to away from HTTP (D8).
- N8. Auth flows: token refresh, OAuth, sign-in, credential storage (D9).

## Rules a request must fit
- Every operation returns a lazy Afluent unit of work. Nothing runs until `execute()`, so callers
  can compose, retry and cancel.
- Anything a test must replace is a `@Mockable` protocol with an underscored internal conformer and
  a `Container` factory. Callers never name the conformer.
- Public types are value types. The client's result is the dedicated `RESTServiceResponse`
  (`data`, `response` and the final `url` after redirects), replacing the concept's
  `(data, response)` tuple.
- Failures are typed throws. Nothing traps at run time on network input. A 4xx throws
  `HTTPClientError` and a 5xx `HTTPServerError`, carrying the response and its body, buffered or
  streamed alike (REST-10, REST-74); 1xx to 3xx are responses.
- Use the owner's libraries first, then Apple's (Foundation, swift-http-types), then Mockable and
  swift-property-based. Writing something by hand requires a commit note naming the package that
  was rejected and why.
- Time is a dependency: retry and backoff waits take a `Container`-registered clock, never
  `Task.sleep`.
- Tests are sociable Swift Testing tests through the DI factory (`useProduction()`), and they
  never make a real network request. Every failure a seam can produce has a test.
- Header parsers come with property tests and a fuzz target.
- It keeps building and testing on the template's CI (Linux and macOS). Apple-only code sits behind
  `#if canImport`, using the conditions Afluent itself uses.

## Belongs elsewhere
- Bugs or missing operators in Afluent → Afluent (github.com/Tyler-Keith-Thompson/Afluent).
- Bugs or missing features in DI → DependencyInjection
  (github.com/Tyler-Keith-Thompson/DependencyInjection).
- Build, CI, justfile or layout changes that every project would want → ProjectTemplate
  (github.com/Tyler-Keith-Thompson/ProjectTemplate).
- Bugs in third-party packages (swift-http-types, Mockable) → record them locally as friction.
  Never file them upstream.

## Kinds, labels and Ready
- feature: new API or behavior. docs: README, DocC or AGENTS.md. bug: wrong behavior against
  the RFCs or the documented API. friction: something awkward to use, build or test.
- An item is Ready when it names the types or API it changes, cites the RFC section for any spec
  behavior, and has acceptance criteria that a test or `just` command can show.

## Decisions
- D1. HTTP vocabulary (methods, status, header fields) builds on Apple's swift-http-types
  (`HTTPTypes`, `HTTPTypesFoundation`), per the house rule to use Apple's packages first. Typed
  header *values* that swift-http-types lacks (Retry-After and others) are written here,
  extending its types.
- D2. A request that names an RFC behavior follows the current RFC (9110/9111 over 7230-7235).
- D3. Network stubbing in tests goes through a `URLProtocol` registered on a supplied
  `URLSessionConfiguration`, not OHHTTPStubs' global swizzling. That approach exercises the
  supplied-session path, lets suites run in parallel, and doesn't pull in an Apple-only package.
  The AsyncHTTPClient transport, which has no `URLProtocol`, is tested against an in-process
  NIO HTTP server bound to a Unix domain socket (`http+unix://`), never a TCP port. Core tests
  mock the transport seam.
- D4. Automatic behavior (retrying on 429/503, following `Retry-After`) is an opt-in composable
  operator, never built into the base request.
- D5. The owner asked for transport modules to choose from, so RESTService also serves server-side
  code (REST-47). The core reaches the network through a `@Mockable` transport protocol, modeled
  on swift-openapi-runtime's `ClientTransport`. `RESTServiceURLSession` and
  `RESTServiceAsyncHTTPClient` each implement it, register a DI factory and re-export the core.
  Only the AsyncHTTPClient module depends on AsyncHTTPClient and swift-nio. Transport failures
  reach callers as a transport-neutral error, not `URLError`.
- D6. Networking is supported and tested on Linux, not only built there (owner, REST-48: "Of
  course it should be tested"). Every suite runs on Linux CI and under the Linux SwiftPM test, and
  a gap in swift-corelibs-foundation (URLCache storing nothing, say) is documented and tested
  rather than skipped. The template's minimums stand: macOS 15, iOS 18, tvOS 18, watchOS 11,
  visionOS 2.
- D7. Encoding and decoding bodies (Codable, and any other content type through `ContentDecoder`
  and `ContentEncoder`) is separate from the core (owner, REST-49: "Separate"). It lives in its own
  module, `RESTServiceContent`, which callers import when they want it. The core sends and returns
  bytes, and nothing in it depends on the content module.
- D8. Anything you can do over REST is in scope (owner, REST-50). That covers streaming request
  and response bodies, uploads and downloads of large bodies (from and to files, with progress),
  and server-sent events, which are an HTTP response. Each works through the transport seam (D5),
  so it works with both transports. Background sessions are a URLSession feature and belong to
  the URLSession transport alone. WebSockets are a protocol upgraded away from HTTP, not REST,
  so they're out of scope.
- D9. Auth is a separate concern (owner, REST-51: "It just exposes the ability for something else
  to deal with it"). RESTService gives an auth layer what it needs: typed `Authorization` and
  `WWW-Authenticate` values, request modifiers to attach credentials, and 401 and 403 errors
  carrying the response and its challenges. Flows such as token refresh and OAuth live in a
  separate library built on top of it.
- D10. Caching is left to `URLCache` where possible (owner, REST-52). RESTService doesn't
  implement RFC 9111 storage or freshness itself while the transport has a cache. Where it has
  none (AsyncHTTPClient, and swift-corelibs-foundation's `URLCache`, which stores nothing), the
  typed validators and conditional-request fields (`ETag`, `If-None-Match`, `Last-Modified`,
  `Cache-Control`) let a caller revalidate. A cache of RESTService's own for those transports
  needs a caller who wants it and an item of its own.
- D11. Mostly one module (owner, REST-53: "Probably mostly one module"). The client, HTTP
  vocabulary, typed header fields, Problem Details and pagination stay together in `RESTService`.
  A module of its own is only for code a caller opts into, or code that brings in a dependency
  the core shouldn't carry: the transports (D5), content encoding and decoding (D7) and the
  `#URL` macro.
- D12. The API is free to change (owner, REST-54: "You can change the API"). Nothing from the
  SlackTakeHome concept (the `requestModifier` closure, `urlSession` as a settable protocol
  requirement) is kept only for its existing callers. Before 1.0 a breaking change ships in a
  patch release, and the commit message names what callers must change.

## Open questions
None.
