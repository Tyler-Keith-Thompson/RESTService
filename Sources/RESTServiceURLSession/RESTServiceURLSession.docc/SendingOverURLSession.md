# Sending over a URLSession

Give each service a session of its own, and know what the session does with redirects and its
cache.

## Overview

The URLSession transport hands each request to the session it was built with, and the session
decides what a `URLSession` decides: timeouts, cookies, redirects and caching. A service sets
those up in its session's configuration, and builds its configuration over that session:

```swift
let configuration = RESTServiceConfiguration(baseURL: api, session: Container.forecastSession())
```

### Redirects

The session follows redirects itself, and the response's ``/RESTService/RESTServiceResponse/url``
is the URL the last redirect reached. RFC 9110 §15.4 says a client doing so should remove
"Resource-specific header fields, including (but not limited to) Referer, Origin, Authorization,
and Cookie". A redirect to an origin other than that of the URL that answered with it loses every
field the request was sent with, the defaults and the modifier's alike, and any `Authorization`,
`Proxy-Authorization` or `Cookie`. Only the `User-Agent`, which names the client rather than the
resource, and the fields that describe a resent body, such as `Content-Type`, stay. A redirect that changes the method to GET (a 303, or a 301 or 302 answering
a POST) sends no body and none of the fields that describe one, as RFC 9110 §15.4 says.
``DependencyInjection/Container/RESTServiceURLSessionTransport`` lists exactly what crosses, and
what Linux does differently. The session's own delegate still decides whether a redirect is
followed, and a redirect it refuses is the answer.

### TRACE and stored cookies

A TRACE's response echoes the request, and RFC 9110 §9.3.8 says a client must not send stored
cookies in one. On Apple platforms the session adds none of the cookies its `httpCookieStorage`
holds to a TRACE or to any redirect it follows. A `Cookie` the request modifier sets is still
sent. On Linux, swift-corelibs-foundation adds the stored cookies to every request, so a TRACE to a
URL the storage holds cookies for throws ``/RESTService/RESTServiceError/invalidRequest`` and sends
nothing. To send one there, use a session whose configuration sets `httpShouldSetCookies` to
`false`, or send over RESTServiceAsyncHTTPClient.

### Streamed bodies

On Apple platforms a streamed response's body reaches the consumer of
``/RESTService/RESTService/streamRequest(_:method:body:requestModifier:consumingResponse:)`` a
piece at a time, as the session receives it, and a streamed request body is read as the session
sends it, with a `Content-Length` when its length is known and in chunks when it isn't. The
session doesn't wait for the consumer: bytes that arrive before it reads them are held in memory.
On Linux, swift-corelibs-foundation hands a response's bytes only to the delegate of the session,
which the transport doesn't own, and reads an upload's stream only while bytes are already
waiting in it, so the transport collects the request body before sending it and the response
body before answering. The consumer gets the whole body as one chunk, and a connection lost
partway throws before it runs. The same holds for
``/RESTService/RESTService/upload(_:method:fromFile:requestModifier:)`` and
``/RESTService/RESTService/download(_:method:to:requestModifier:)``: on Linux the whole file passes
through memory, an upload's progress counts the file as it is read into memory, and a download's
progress arrives once, with the whole body. To keep large files out of memory on Linux, send over
RESTServiceAsyncHTTPClient.

A redirect that would send a streamed body again (a 307 or 308, or a 301 or 302 answering
anything but a POST) isn't followed, since the body has been read, and is the answer. A redirect
that changes the method to GET is followed without the body.

### Caching

RESTService leaves HTTP caching (RFC 9111) to the transport. The URLSession transport leaves it
to its session's cache, so each service sets up its own caching in its session's configuration.
The configuration's `urlCache` is the cache. A default configuration's is the shared cache, an
ephemeral one's is a private cache in memory, and `nil` turns caching off. Its
`requestCachePolicy` says when the cache answers a request. The transport builds each request with
the default policy, so the configuration's policy applies to every request the service sends. This
session keeps up to 20 MB of responses in memory, and HTTP's caching rules decide when one answers
a request:

```swift
extension Container {
    /// The session forecast requests go over, keeping their responses in memory.
    static let forecastSession = Factory(scope: .cached) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = URLCache(memoryCapacity: 20_000_000, diskCapacity: 0, diskPath: nil)
        configuration.requestCachePolicy = .useProtocolCachePolicy
        return URLSession(configuration: configuration)
    }
}
```

With `.useProtocolCachePolicy`, the default, the cache answers with a stored response that is
still fresh and revalidates one that is stale or must be revalidated. To revalidate, a cache
sends the stored response's `ETag` in `If-None-Match` and its `Last-Modified` in
`If-Modified-Since` (RFC 9111 §4.3.1). A 304 Not Modified tells the cache to use its stored
response as if it were the content of a 200 (RFC 9110 §15.4.5), so the caller gets the stored 200
and its body, not the 304. The response's `Cache-Control` decides whether it is stored and for
how long. A response with `no-store` isn't stored (RFC 9111 §5.2.2.5), and one with `Vary`
answers a later request only when the request header fields it names match (RFC 9111 §4.1).

On Linux, swift-corelibs-foundation's `URLSession` stores no HTTP response in its cache. Every
request goes to the server, nothing is revalidated, and the configuration's policy changes
nothing.

A request modifier can make a request conditional itself, setting ``/RESTService/IfNoneMatch`` to
the entity tags of the copies the service keeps. Only a 4xx or 5xx throws, so RESTService returns
a 304 as the response. Its data is empty, as a 304 has no content (RFC 9110 §15.4.5):

```swift
/// The body at `url`, or `nil` when the copy tagged `storedTag` is still current.
func bodyIfChanged(at url: URL, from client: any RESTService, storedTag: EntityTag) async throws -> Data? {
    let output = try await client.get(url) {
        var request = $0
        request.headerFields.setValue(IfNoneMatch.entityTags([storedTag]))
        return request
    }.execute()
    return output.response.status == .notModified ? nil : output.data
}
```

The 304 reaches the caller only when the session's cache doesn't answer the request first.
Apple's documentation doesn't say how `URLCache` treats conditional fields a request sets itself.
On macOS, a request for a URL the cache holds a response for comes back as that stored 200 in
place of the server's 304. A service that keeps its own copies should turn the session's cache
off, so each 304 comes back as the server sent it:

```swift
extension Container {
    /// The session for requests that carry their own validators, so each 304 reaches the caller.
    static let revalidatingSession = Factory(scope: .cached) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration)
    }
}
```

With `.reloadIgnoringLocalCacheData`, every request is loaded from the server and no stored
response answers it. Setting `urlCache` to `nil` turns caching off as well.

### Field values that aren't UTF-8

A response field value can hold bytes from 0x80 up, which RFC 9110 §5.5 calls obs-text and has a
recipient treat as opaque data. The transport reads each field value from the text
`HTTPURLResponse` gives it, the same way the platform's URLSession made that text from the bytes
on the wire. A check against a server on the same machine found:

- Apple's URLSession reads every field value as ISO-8859-1, and the transport takes each
  character up to U+00FF back as one byte, so the bytes reach the response's fields as the
  server sent them. A value whose bytes aren't all UTF-8 then reads as
  ISO-8859-1 text in the typed values that carry obs-text, and
  `HTTPFields.setValue(_:)` sends it back as the same bytes, as
  ``/RESTService/HTTPFieldValue`` describes. `HTTPField`'s `value` reads each byte that isn't
  part of UTF-8 as U+FFFD; `withUnsafeBytesOfValue(_:)` gives the bytes.
- On Linux, swift-corelibs-foundation reads each field line as UTF-8, and the transport takes
  each value back as its UTF-8, so a UTF-8 value such as `café` reaches the response's fields as
  the bytes the server sent. swift-corelibs-foundation abandons the response when a line isn't
  UTF-8: a response holding a field value that isn't UTF-8 fails with
  ``/RESTService/TransportFailure/other``, and the caller gets none of it.

A stubbed session can't show either: the stub hands `HTTPURLResponse` text, not the bytes a server
sends.

### Testing over a stubbed session

``RESTService/RESTServiceConfiguration/init(baseURL:headerFields:userAgent:session:)`` resolves
the maker ``DependencyInjection/Container/RESTServiceURLSessionTransport`` gives as it is made,
in the container current then, makes the transport with it on its first request, and keeps that
transport for every later request. So inside `withTestContainer`, before making the
configuration, a test either registers a maker that gives a `MockRESTServiceTransport` with
`register { { _ in transport } }`, or opts the factory into production with `useProduction()` and
passes a session whose `URLProtocol` answers from stubs. The second runs the real transport,
redirects and failures included, without a network. Opting it into production with
`URLSession.shared` sends real requests, so give it a stubbed session.

A test that registers a mock on `Container.RESTService` registers a maker too, since making the
configuration resolves one; the mock client never sends, so the maker is never called. A maker
registered after the configuration is made is never used by it.
