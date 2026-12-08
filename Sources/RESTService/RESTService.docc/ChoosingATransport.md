# Choosing a transport

Send over a `URLSession` in an app and over AsyncHTTPClient on a server, configure each for the
service that uses it, and replace either one in tests.

## Overview

The client sends every request through a ``RESTServiceTransport``. RESTService ships two, each a
product of its own, so a target builds only the HTTP stack it sends with. Both re-export
RESTService, so a service imports one module.

| Module | Sends over | Suits |
|---|---|---|
| [RESTServiceURLSession](https://tyler-keith-thompson.github.io/RESTService/documentation/restserviceurlsession) | Foundation's `URLSession` | Apps on Apple platforms, and tools on Linux |
| [RESTServiceAsyncHTTPClient](https://tyler-keith-thompson.github.io/RESTService/documentation/restserviceasynchttpclient) | AsyncHTTPClient's `HTTPClient`, on SwiftNIO | Servers, and other code that runs on SwiftNIO |

On Apple platforms `URLSession` is part of the system, so an app adds no HTTP package, and the
session brings its cache, cookies and timeouts. On Linux it comes from swift-corelibs-foundation's
FoundationNetworking, which suits a tool but stores no responses in its cache. A server built on
SwiftNIO, as Vapor and Hummingbird are, sends over AsyncHTTPClient on the event loops it already
runs.

A target can import both. `RESTServiceConfiguration()` with no arguments then means the URLSession
one, because the AsyncHTTPClient initializer has no default client.

### Configuring a URLSession

The session's configuration decides timeouts, cookies and caching, so a service that needs its own
gets a session of its own from a factory. `timeoutIntervalForRequest` bounds the wait for the next
bytes of a response, and `timeoutIntervalForResource` the whole request:

```swift
extension Container {
    /// The session weather requests go over, giving up on a response after 10 seconds without a
    /// byte, and on any request after a minute.
    static let weatherSession = Factory(scope: .cached) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 10
        configuration.timeoutIntervalForResource = 60
        return URLSession(configuration: configuration)
    }
}
```

A configuration made over the session sends every request with it:

```swift
/// A client for the weather API, over the weather session.
func weatherClient() -> any RESTService {
    Container.RESTService(RESTServiceConfiguration(baseURL: #URL("https://api.weather.example/v1/"), session: Container.weatherSession()))
}
```

[Sending over a URLSession](https://tyler-keith-thompson.github.io/RESTService/documentation/restserviceurlsession/sendingoverurlsession)
covers what the session does with redirects and its cache, and how tests stub it.

### Configuring an HTTPClient

The `HTTPClient`'s configuration decides timeouts, TLS and proxies. The transport follows
redirects itself, so the client's `redirectConfiguration` is `.disallow`, and the configuration
says how many to follow. An `HTTPClient` holds connections and must be shut down before it is
released. The transport never shuts one down, because the caller made it and may share it among
services. A server that keeps a client of its own for its whole run makes it at startup and shuts
it down when it stops:

```swift
/// The weather API's client, over an HTTP client of its own that gives up on a connection after
/// 5 seconds and on a response after 30 seconds without a byte, and follows at most 3 redirects.
struct WeatherAPI {
    static let baseURL = #URL("https://api.weather.example/v1/")

    private let httpClient: HTTPClient
    private let configuration: RESTServiceConfiguration

    init() {
        var httpConfiguration = HTTPClient.Configuration()
        httpConfiguration.timeout = HTTPClient.Configuration.Timeout(connect: .seconds(5), read: .seconds(30))
        httpConfiguration.redirectConfiguration = .disallow
        httpClient = HTTPClient(configuration: httpConfiguration)
        configuration = RESTServiceConfiguration(baseURL: Self.baseURL, httpClient: httpClient, maximumRedirects: 3)
    }

    /// A client that sends over the HTTP client.
    var restService: any RESTService {
        Container.RESTService(configuration)
    }

    /// Shuts the HTTP client down, once the server sends no more requests.
    func shutdown() async throws {
        try await httpClient.shutdown()
    }
}
```

[Sending over AsyncHTTPClient](https://tyler-keith-thompson.github.io/RESTService/documentation/restserviceasynchttpclient/sendingoverasynchttpclient)
covers a client made and shut down around one piece of work, the timeouts and redirects, and how
tests reach a server of their own.

### Caching

RESTService leaves HTTP caching (RFC 9111) to the transport, and only one transport has a cache:

- URLSession on Apple platforms caches in its configuration's `urlCache`, under its
  `requestCachePolicy`.
- URLSession on Linux stores no responses, so every request goes to the server.
- AsyncHTTPClient has no cache.

A service on a server that needs caching keeps its own copies. It stores a response's body with
its ``EntityTag``, sends the tag back in ``IfNoneMatch``, and uses the stored copy when the server
answers 304 Not Modified, which comes back as the response rather than an error.
[Sending over a URLSession](https://tyler-keith-thompson.github.io/RESTService/documentation/restserviceurlsession/sendingoverurlsession#Caching)
has a function that does this over any client.

### Replacing the transport in tests

A configuration made with `session:` or `httpClient:` gets its transport from the maker that
`Container.RESTServiceURLSessionTransport` or `Container.RESTServiceAsyncHTTPClientTransport`
resolves to, a function that takes the session or HTTP client. It resolves the maker as it is
made, in the container current then, makes the transport on its first request, and keeps it for
every later request. Inside `withTestContainer`, register a maker that gives a
`MockRESTServiceTransport` on that factory before the configuration is made, and the real client
sends through it:

```swift
@Test("The weather client sends to the weather API")
func weatherClientSendsToItsAPI() async throws {
    try await withTestContainer {
        let url = #URL("https://api.weather.example/v1/forecast/oslo")
        let expected = Data("sunny".utf8)
        let transport = MockRESTServiceTransport()
        given(transport)
            .send(.any, body: .any)
            .willReturn(RESTServiceResponse(data: expected, response: HTTPResponse(status: .ok), url: url))
        Container.RESTServiceURLSessionTransport.register { { _ in transport } }
        Container.weatherSession.useProduction()
        Container.RESTService.useProduction()
        Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
        let sut = weatherClient()

        let actual = try await sut.get(#URL("forecast/oslo")).execute()

        #expect(actual.data == expected)
        verify(transport).send(.matching { $0.path == "/v1/forecast/oslo" }, body: .value(nil)).called(.once)
    }
}
```

Over AsyncHTTPClient the registration is
`Container.RESTServiceAsyncHTTPClientTransport.register { { _, _ in transport } }`. Code that takes a
transport rather than a session or client is handed the mock in
``RESTServiceConfiguration/init(baseURL:headerFields:userAgent:transport:)``, with nothing to register.

To mock the client itself, register a `MockRESTService` on
``DependencyInjection/Container/RESTService`` with `register { _ in mock }`. A configuration made
with `session:` or `httpClient:` still resolves its transport factory's maker as it is made, so
register one there too; a mock client sends nothing, so the maker is never called.
<doc:TestingCodeThatUsesTheClient> covers both mocks, and each transport's article covers running
its real transport with no network.
