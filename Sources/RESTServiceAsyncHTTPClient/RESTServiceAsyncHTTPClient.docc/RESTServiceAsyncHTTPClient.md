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

Build a configuration over an `HTTPClient`, and resolve a client with it:

```swift
let configuration = RESTServiceConfiguration(
    baseURL: URL(string: "https://api.example.com/v1/"),
    headerFields: [.accept: "application/json"],
    httpClient: .shared
)
let client = Container.RESTService(configuration)
```

``RESTService/RESTServiceConfiguration/init(baseURL:headerFields:userAgent:httpClient:)`` resolves its
transport from ``DependencyInjection/Container/RESTServiceAsyncHTTPClientTransport`` for the
`HTTPClient`. It resolves the transport on its first request, in the container that was current
when the configuration was made, and keeps it for every later request. A service that keeps a
transport of its own resolves it from that factory and passes it as the configuration's
`transport`.

The `HTTPClient` belongs to the caller. Its configuration decides timeouts, TLS, proxies and
redirects, so each service can set up its own, and the caller shuts it down when its requests are
done. AsyncHTTPClient adds no `User-Agent` of its own, so a request carries the configuration's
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
- ``RESTService/RESTServiceConfiguration/init(baseURL:headerFields:userAgent:httpClient:)``
