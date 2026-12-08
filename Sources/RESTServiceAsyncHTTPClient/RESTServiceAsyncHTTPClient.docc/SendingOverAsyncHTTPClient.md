# Sending over AsyncHTTPClient

Give each service an `HTTPClient` of its own and shut it down when the service is done with it.

## Overview

The AsyncHTTPClient transport hands each request to the `HTTPClient` it was built with. The client
decides what AsyncHTTPClient decides: timeouts, TLS, proxies and the HTTP version. A service sets
those up in the client's configuration, with redirects disallowed, and builds its configuration
over that client. The transport follows redirects itself.

### The client's lifetime

An `HTTPClient` holds connections and must be shut down before it is released. The transport
never shuts one down, because the caller made it and may share it among services.
`HTTPClient.shared` needs no shutdown, but it follows redirects by AsyncHTTPClient's own rules,
so a service makes its own client, and the code that made the client shuts it down.
`withHTTPClient` does both, and shuts the client down when the work returns or throws:

```swift
/// Runs `body` with a client for the forecast service at `baseURL`, over an HTTP client of its
/// own that gives up on a connection after 5 seconds, and on a response after 30 seconds without
/// a byte, leaves redirects to the transport, and is shut down when `body` returns or throws.
func withForecastClient<Result>(baseURL: URL, _ body: (any RESTService) async throws -> Result) async throws -> Result {
    var configuration = HTTPClient.Configuration()
    configuration.timeout = HTTPClient.Configuration.Timeout(connect: .seconds(5), read: .seconds(30))
    configuration.redirectConfiguration = .disallow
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

The transport follows redirects itself, so the client's `redirectConfiguration` must be
`.disallow`. A client that follows redirects follows them first, by AsyncHTTPClient's own rules,
and the transport sees only the answer at the end.

The transport follows a 301, 302, 303, 307 or 308 whose `Location` it can read. The `Location`
resolves against the URL that answered, and keeps that URL's fragment when it has none of its own
(RFC 9110 §10.2.2). The response's ``/RESTService/RESTServiceResponse/url`` is the URL of the last
request sent: the one the last redirect reached, fragment included, or the request's own URL.
Each redirect sends what RFC 9110 §15.4 says it should:

- A 301 or 302 answering a POST, and a 303 answering anything but GET or HEAD, make a GET with no body
  and none of the content-specific fields: `Content-Encoding`, `Content-Language`,
  `Content-Location`, `Content-Type`, `Content-Length`, `Digest` and `Last-Modified`.
- A 307 or 308 keeps the method, the body and those fields, as does a 301 or 302 answering
  anything but a POST.
- A redirect that leaves the origin of the URL that answered it removes every field the request
  was sent with, the configuration's and the request modifier's alike, and any `Authorization`,
  `Proxy-Authorization` or `Cookie`, but keeps the `User-Agent` and the content-specific fields.
  A removed field stays removed for the rest of the redirects, even back within the first origin.

A 300, 304 or 305 isn't followed, nor is a redirect with no `Location`, one that can't be read, or
one from an `http` or `https` URL to a Unix domain socket: each is the answer. The transport reads
and drops each redirect's body before the next request.

The configuration's `maximumRedirects` caps how many redirects a request follows, 20 unless given.
One more throws ``/RESTService/RESTServiceError/transportFailed(_:request:)`` with
``/RESTService/TransportFailure/other``, which is also how a redirect cycle ends. With
`maximumRedirects: 0`, every redirect is the answer.

### Streamed bodies

A streamed response's body reaches the consumer of
``/RESTService/RESTService/streamRequest(_:method:body:requestModifier:consumingResponse:)`` a
piece at a time, and the client reads from the connection only as fast as the consumer reads the
body. A streamed request body is sent as it is read, with a `Content-Length` when its length is
known and in chunks when it isn't. A redirect that would send it again (a 307 or 308, or a 301 or
302 answering anything but a POST) isn't followed and is the answer, since the body has been read;
one that makes a GET is followed. Cancelling the work, or a consumer returning before the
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
ISO-8859-1, as `HTTPFieldValue` describes for transports that keep the bytes.
Values that are UTF-8 arrive intact.

### Folded field lines

A field line continued onto the next line by CR LF and then a space or tab is obs-fold, which
RFC 9112 §5.2 has a user agent read as spaces. SwiftNIO's HTTP/1.1 parser refuses it, and
AsyncHTTPClient makes that parser itself with no way to relax it. So a response with a folded field
fails with ``/RESTService/TransportFailure/other``, as does one whose field value holds a bare CR,
a bare LF or NUL. A server that folds fields can be reached over RESTServiceURLSession, which reads
each fold as spaces.

### Two errors named HTTPClientError

AsyncHTTPClient's errors are `HTTPClientError`, and RESTService's 4xx error is
`HTTPClientError` too, from the HTTPErrors package, which RESTService re-exports. A file that
imports both modules names RESTService's error through the `HTTPErrors` module. It needs no
import of its own for that, since the re-export already makes the module visible.
`RESTService.HTTPClientError` won't do, because it names a member of the `RESTService` protocol:

```swift
import AsyncHTTPClient
import RESTServiceAsyncHTTPClient

/// The forecast for `city`, or `nil` when the service has none for it.
func forecast(for city: URL, from client: any RESTService) async throws -> Data? {
    do {
        return try await client.get(city).execute().data
    } catch HTTPErrors.HTTPClientError.notFound {
        return nil
    }
}
```

Code that only sends through RESTService needn't import AsyncHTTPClient beyond the file that
makes the `HTTPClient`.

### Testing over a server of your own

``RESTService/RESTServiceConfiguration/init(baseURL:headerFields:userAgent:httpClient:maximumRedirects:)`` resolves
the maker ``DependencyInjection/Container/RESTServiceAsyncHTTPClientTransport`` gives as it is
made, in the container current then, makes the transport with it on its first request, and keeps
that transport for every later request. So inside `withTestContainer`, before making the
configuration, a test either registers a maker that gives a `MockRESTServiceTransport` with
`register { { _, _ in transport } }`, or opts the factory into production with `useProduction()`
and passes an `HTTPClient` that reaches a server the test runs. A SwiftNIO server in the test's own
process, listening on a Unix domain socket, needs no port and is out of reach of anything else.
AsyncHTTPClient reaches it through an `http+unix` URL, which `URL(httpURLWithSocketPath:uri:)`
writes with the socket's path as the authority, and the transport sends those as it sends
`http` and `https`. A socket's path must fit in 104 bytes on Apple platforms and 108 on Linux, so
put it in a short directory under `/tmp`.

A test that registers a mock on `Container.RESTService` registers a maker too, since making the
configuration resolves one; the mock client never sends, so the maker is never called. A maker
registered after the configuration is made is never used by it.
