# ``RESTServiceAsyncHTTPClient``

Send a client's requests over an AsyncHTTPClient `HTTPClient`.

## Overview

RESTServiceAsyncHTTPClient is the transport that sends ``/RESTService``'s requests over
[AsyncHTTPClient](https://github.com/swift-server/async-http-client), SwiftNIO's HTTP client, as a
product of its own. It suits a server, or any code that already runs on SwiftNIO. It re-exports
RESTService, so one import brings the client too.

```swift
import RESTServiceAsyncHTTPClient
```

Build a configuration over an `HTTPClient` that doesn't follow redirects, and resolve a client
with it:

```swift
var httpConfiguration = HTTPClient.Configuration()
httpConfiguration.redirectConfiguration = .disallow
let httpClient = HTTPClient(configuration: httpConfiguration)
let configuration = RESTServiceConfiguration(
    baseURL: URL(string: "https://api.example.com/v1/"),
    headerFields: [.accept: "application/json"],
    httpClient: httpClient
)
let client = Container.RESTService(configuration)
```

``RESTService/RESTServiceConfiguration/init(baseURL:headerFields:userAgent:httpClient:maximumRedirects:)`` gets its
transport from the maker ``DependencyInjection/Container/RESTServiceAsyncHTTPClientTransport``
resolves to, called with the `HTTPClient` and the redirect limit. It resolves the maker as it is
made, in the container current then, makes the transport on its first request, and keeps it for
every later request. A service that keeps a transport of its own makes it with that factory's
maker and passes it as the configuration's `transport`.

The `HTTPClient` belongs to the caller. Its configuration decides timeouts, TLS and proxies, so
each service can set up its own, and the caller shuts it down when its requests are done. The
transport follows redirects itself, by the rules of RFC 9110 §15.4, so the client's
`redirectConfiguration` is `.disallow`. AsyncHTTPClient adds no `User-Agent` of its own, so a request carries the configuration's
``/RESTService/RESTServiceConfiguration/userAgent``, or none when it is `nil`. AsyncHTTPClient's
and SwiftNIO's errors reach the caller as a ``/RESTService/TransportFailure`` inside
``/RESTService/RESTServiceError/transportFailed(_:request:)``.
<doc:SendingOverAsyncHTTPClient> covers the client's lifetime, timeouts, redirects and how tests
reach a server of their own.

## Topics

### Essentials

- <doc:SendingOverAsyncHTTPClient>

### Registrations

- ``DependencyInjection/Container/RESTServiceAsyncHTTPClientTransport``
- ``RESTService/RESTServiceConfiguration/init(baseURL:headerFields:userAgent:httpClient:maximumRedirects:)``
