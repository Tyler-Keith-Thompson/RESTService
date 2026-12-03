# Sending over AsyncHTTPClient

Give each service an `HTTPClient` of its own and shut it down when the service is done with it.

## Overview

The AsyncHTTPClient transport hands each request to the `HTTPClient` it was built with. The client
decides what AsyncHTTPClient decides: timeouts, TLS, proxies, the HTTP version and redirects. A
service sets those up in the client's configuration and builds its configuration over that client.

### The client's lifetime

An `HTTPClient` holds connections and must be shut down before it is released. The transport
never shuts one down, because the caller made it and may share it among services.
`HTTPClient.shared` needs no shutdown and suits most code. A service that needs its own settings
makes its own client, and the code that made the client shuts it down. `withHTTPClient` does both,
and shuts the client down when the work returns or throws:

```swift
/// Runs `body` with a client for the forecast service at `baseURL`, over an HTTP client of its
/// own that gives up on a connection after 5 seconds, and on a response after 30 seconds without
/// a byte, and is shut down when `body` returns or throws.
func withForecastClient<Result>(baseURL: URL, _ body: (any RESTService) async throws -> Result) async throws -> Result {
    var configuration = HTTPClient.Configuration()
    configuration.timeout = HTTPClient.Configuration.Timeout(connect: .seconds(5), read: .seconds(30))
    return try await HTTPClient.withHTTPClient(configuration: configuration) { httpClient in
        try await body(Container.RESTService(RESTServiceConfiguration(baseURL: baseURL, httpClient: httpClient)))
    }
}
```

The initializer takes no default client, so `RESTServiceConfiguration()` stays unambiguous in
code that imports the URLSession transport too.

### Timeouts

The transport sets no deadline of its own. The client's `timeout` configuration bounds each phase:
`connect` the connection (10 seconds when unset), `read` the wait between bytes of the response,
and `write` the wait between bytes of the request. A request with no `read` timeout waits as long
as the server takes. To bound the whole exchange, put a timeout on the work, which cancels the
request when it fires.

### Redirects

The client's `redirectConfiguration` decides whether redirects are followed, and how many. The
response's ``/RESTService/RESTServiceResponse/url`` is the URL of the last request sent: the one
the last redirect reached, or the request's own URL. A redirect the client doesn't follow is the
answer. AsyncHTTPClient keeps every field the request was sent with across a redirect, except
that a redirect to another origin loses `Origin`, `Cookie`, `Authorization` and
`Proxy-Authorization`, the fields RFC 9110 §15.4 names. A redirect that turns the request into a
GET drops the body, `Content-Length` and `Content-Type`.

### Streamed bodies

A streamed response's body reaches the consumer of
``/RESTService/RESTService/streamRequest(_:method:body:requestModifier:consumingResponse:)`` a
piece at a time, and the client reads from the connection only as fast as the consumer reads the
body. A streamed request body is sent as it is read, with a `Content-Length` when its length is
known and in chunks when it isn't. A redirect that would send it again isn't followed and is the
answer, since the body has been read. Cancelling the work, or a consumer returning before the
body's end, closes the connection. So
``/RESTService/RESTService/upload(_:method:fromFile:requestModifier:)`` and
``/RESTService/RESTService/download(_:method:to:requestModifier:)`` hold a chunk of the file in
memory at a time on every platform, Linux included, and their progress arrives as each chunk is
sent or received.

### Failures

Each failure becomes a ``/RESTService/TransportFailure`` by whether the request may have reached
the server. ``/RESTService/TransportFailure/notSent`` means no connection was made, so no byte of
the request left: a host that didn't resolve or refused, a missing socket file, a connect or
handshake timeout, or a client already shut down. A lost connection, a reset or a response cut
short is ``/RESTService/TransportFailure/connectionLost``, and a read or write timeout
``/RESTService/TransportFailure/timedOut``. ``DependencyInjection/Container/RESTServiceAsyncHTTPClientTransport``
lists every error and its category.

### Field values that aren't UTF-8

A response field value can hold bytes from 0x80 up, which RFC 9110 §5.5 calls obs-text and has a
recipient treat as opaque data. SwiftNIO's HTTP/1.1 parser reads each field value as UTF-8 text
and replaces every byte that isn't part of UTF-8 with U+FFFD. So a value holding a byte such as
0xE9 alone reaches the response's fields as U+FFFD, and the byte the server sent is lost before
the transport sees it. A typed value reads that U+FFFD as text, so it never reads the field as
ISO-8859-1, as ``/RESTService/HTTPFieldValue`` describes for transports that keep the bytes.
Values that are UTF-8 arrive intact.

### Two errors named HTTPClientError

AsyncHTTPClient's errors are `HTTPClientError`, and RESTService's 4xx error is
``/RESTService/HTTPClientError`` too. A file that imports both modules names RESTService's with a
scoped import, since `RESTService.HTTPClientError` reads as a member of the `RESTService` protocol:

```swift
import AsyncHTTPClient
import RESTServiceAsyncHTTPClient
import struct RESTService.HTTPClientError
```

Code that only sends through RESTService needn't import AsyncHTTPClient beyond the file that
makes the `HTTPClient`.

### Testing over a server of your own

``RESTService/RESTServiceConfiguration/init(baseURL:headerFields:userAgent:httpClient:)`` resolves
``DependencyInjection/Container/RESTServiceAsyncHTTPClientTransport`` on its first request, in
the container that was current when the configuration was made, and keeps that transport for
every later request. So inside `withTestContainer` a test that sends either registers a
`MockRESTServiceTransport` on that factory with `register { _ in transport }`, or opts it into
production with `useProduction()` and passes an `HTTPClient` that reaches a server the test runs. A SwiftNIO server in the test's own
process, listening on a Unix domain socket, needs no port and is out of reach of anything else.
AsyncHTTPClient reaches it through an `http+unix` URL, which `URL(httpURLWithSocketPath:uri:)`
writes with the socket's path as the authority, and the transport sends those as it sends
`http` and `https`. A socket's path must fit in 104 bytes on Apple platforms and 108 on Linux, so
put it in a short directory under `/tmp`.

Making the configuration resolves nothing, so a test that registers a mock on
`Container.RESTService` registers no transport: the mock client never sends through one. A
registration made after the configuration, in the container it was made in and before its first
request, is the one its requests go through.
