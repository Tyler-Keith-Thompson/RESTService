# ``RESTService``

An HTTP client for Swift that models the HTTP spec as types.

## Overview

RESTService is built on Apple's HTTP types for its vocabulary, Afluent for its units of work and
DependencyInjection for its default client.

```swift
import RESTService
```

Resolve a client from ``DependencyInjection/Container/RESTService``, passing its
``RESTServiceConfiguration``, and call the method you need: ``RESTService/get(_:requestModifier:)``, ``RESTService/post(_:body:requestModifier:)`` and
the rest of the methods RFC 9110 names. For any other method, extension methods included, call
``RESTService/request(_:method:body:requestModifier:)``. The work a method returns sends nothing
until it is executed. A 1xx, 2xx or 3xx status comes back as the pair
``RESTService/Output``, the body and its `HTTPResponse`, and a 4xx or 5xx throws
``HTTPClientError`` or ``HTTPServerError`` carrying the request sent, the response and its body.
When no response arrives,
a ``RESTServiceError`` says why, and cancelled work throws `CancellationError`.
The configuration holds a base URL that relative URLs resolve against, header fields requests
start with, and the session requests go over. Each client keeps the configuration it was built
with, so clients with different configurations work side by side.

```swift
let client = Container.RESTService(RESTServiceConfiguration(session: session))
let (data, response) = try await client.get(url).execute()
```

### Changing a request

Each method has a form that takes a ``RESTService/RequestModifier``: a closure that gets the
`HTTPRequest` about to be sent and returns the one to send, with its method, target or header
fields changed. The body is the one passed to the method.

```swift
let work = client.post(url, body: payload) {
    var request = $0
    request.headerFields[.contentType] = "application/json"
    request.headerFields[.authorization] = "Bearer \(await tokens.current)"
    return request
}
```

The modifier runs again on every execution and every retry attempt, so a retry sends a request
built afresh. An expired token throws ``HTTPClientError/unauthorized``, so to refresh it and try
again, `retry` on that error with a side effect that refreshes the token. The retry carries the
new token.

```swift
let work = client.get(url) {
    var request = $0
    request.headerFields[.authorization] = "Bearer \(await tokens.current)"
    return request
}
    .retry(1, on: HTTPClientError.unauthorized) { _ in DeferredTask { try await tokens.refresh() } }
```

### Handling error statuses

A 4xx status throws ``HTTPClientError`` and a 5xx ``HTTPServerError``: the client error and
server error classes of RFC 9110 §15.5 and §15.6. Each carries the `HTTPRequest` sent, the
`HTTPResponse` and its body, so the caller still has the header fields and any problem
description. A code HTTPTypes doesn't name, such as 499 or 590, throws
its class's error, as RFC 9110 §15 has a client treat an unrecognized code as its class's x00.
Equality compares the status alone, so a constant such as ``HTTPClientError/notFound`` names a
status to catch, and `any` ``HTTPError`` catches both classes.

```swift
do {
    return try await client.get(url).execute()
} catch HTTPClientError.notFound {
    return nil
} catch let error as any HTTPError {
    throw ServiceFailure(status: error.status, body: error.data)
}
```

A 304 Not Modified is a response, not an error, and so is every other 1xx, 2xx and 3xx status.

### When no response arrives

A ``RESTServiceError`` is the reason a request gave no response.
``RESTServiceError/transportFailed(_:)`` carries the session's `URLError`, whose `code` tells a
timeout (`.timedOut`) from no network (`.notConnectedToInternet`), so a caller can retry the
first and show the second. ``RESTServiceError/notHTTPResponse`` is an answer without a status, and
``RESTServiceError/invalidRequest`` a request that can't be sent. An error the request modifier
throws reaches the caller unchanged. Cancelling the task that runs the work throws
`CancellationError`, which Afluent's `retry` doesn't retry.

```swift
do {
    _ = try await client.get(url).execute()
} catch RESTServiceError.transportFailed(let error) where error.code == .notConnectedToInternet {
    // Offline: show it rather than retrying.
}
```

### Reading a response's status

An `HTTPResponse`'s `status` is the status the server sent, and its `kind` is the status class RFC 9110
§15 names after the code's first digit: `informational`, `successful`, `redirection`,
`clientError` and `serverError`, or `invalid` for a code outside 100 through 599.
``HTTPTypes/HTTPResponse/Status/isHeuristicallyCacheable`` says whether RFC 9110 §15.1 (or
RFC 7725 §3, for 451) lets a cache reuse a response with that status when its header fields say
nothing about freshness, unless the request's method or the response's cache controls say
otherwise.

```swift
guard response.status.kind == .successful else { throw UnexpectedStatus(response.status) }
```

### Waiting before a retry

``HTTPTypes/HTTPResponse/isRateLimited`` is true for a 429 Too Many Requests, which throws
``HTTPClientError/tooManyRequests``. ``HTTPTypes/HTTPResponse/retryAfter(receivedAt:)`` parses the response's
`Retry-After` field into a ``RetryAfter``, whether it is a number of seconds or a date in any form
RFC 9110 has a recipient accept, and ``RetryAfter/delay(after:)`` turns it into a `Duration`
counted from when the response arrived. It gives `nil` when the response has no such field, and a
value that is neither form throws ``MalformedRetryAfter``. A number of seconds past 2^31
(about 68 years) reads as 2^31, as RFC 9111 §1.2.2 has a recipient read one too large, and no
wait `delay(after:)` gives is longer, so any of them can be slept on a `ContinuousClock`.

```swift
do {
    return try await client.get(url).execute()
} catch let error as HTTPClientError where error == .tooManyRequests {
    let receivedAt = Date()
    if let retryAfter = try error.response?.retryAfter(receivedAt: receivedAt) {
        try await clock.sleep(for: retryAfter.delay(after: receivedAt))
    }
    throw error
}
```

### Responding to rate limiting

A request is never retried and never waits on its own; retrying is an operator you add to the
work. Add
``Afluent/AsynchronousUnitOfWork/respondToRateLimiting(retries:fallback:maximumWait:retryingNonIdempotentMethods:)``,
and a 429 Too Many Requests or a 503 Service Unavailable is sent again, three times by default,
each time after the wait its `Retry-After` asks for. A response with no `Retry-After`, or one that
doesn't parse, waits the next backoff of the strategy `fallback` builds instead, such as Afluent's
`ExponentialBackoffStrategy` with jitter. `fallback` builds a fresh strategy for each
execution, so every request gets the whole backoff. A `Retry-After` that asks for no wait retries
at once the first time, and waits the fallback after that. Once the retries are spent, the
fallback declines, or a `Retry-After` is longer than `maximumWait`, the last error is thrown with
its request, response and body. Other errors pass through unchanged.

```swift
let (data, response) = try await client.get(url)
    .respondToRateLimiting(
        fallback: { ExponentialBackoffStrategy(initialDelay: .milliseconds(800), maxDelay: .seconds(60), jitter: .full()) },
        maximumWait: .seconds(120)
    )
    .execute()
```

Only requests with an idempotent method (GET, HEAD, OPTIONS, TRACE, PUT and DELETE) are sent
again, as RFC 9110 §9.2.2 asks of a client that retries on its own; the method is read from the
error's request. Pass
`retryingNonIdempotentMethods: true` for a POST or PATCH that is safe to repeat, such as one
carrying an idempotency key.

Each retry runs the work again, so the request modifier builds a fresh request. The waits run on
``DependencyInjection/Container/RESTServiceClock``. A `Retry-After` date is measured from the
response's `Date` field, the server's own clock, or from
``DependencyInjection/Container/RESTServiceNow`` when the response has none that parses. A test
registers a `TestClock` and a fixed date, then advances the clock past the wait:

```swift
let clock = TestClock()
Container.RESTServiceClock.register { AnyClock(clock) }
Container.RESTServiceNow.register { Date(timeIntervalSince1970: 1_800_000_000) }
```

### Typed header fields

A type that conforms to ``HTTPFieldValue`` names a header field, parses its value and serializes
it back. ``HTTPTypes/HTTPFields/value(_:context:)`` finds the field and parses it, giving `nil`
when the field is absent and throwing the type's error when it is malformed. The context is what
parsing needs besides the text: ``RetryAfter`` takes the date the response arrived, and a type
that needs only the text is read with ``HTTPTypes/HTTPFields/value(_:)``. A field on more than one line is parsed
once, its lines joined with a comma and a space as RFC 9110 §5.3 combines a list, so a field that
takes a single value throws when it is repeated.

```swift
let retryAfter = try response.headerFields.value(RetryAfter.self, context: receivedAt)
```

``HTTPTypes/HTTPFields/setValue(_:)`` goes the other way, setting the field to the value
serialized and replacing any lines of it the fields had, so a request modifier can set a typed
value. ``MediaType`` is the `Content-Type` field of RFC 9110 §8.3: a type, a subtype and
parameters such as `charset`. Its type, subtype and parameter names compare case-insensitively,
and so does a `charset` value, while other values compare exactly and parameter order doesn't
matter. A value that breaks the grammar, gives a parameter twice or arrives on two lines throws
``MalformedMediaType``. ``MediaType/isJSON`` is true for `application/json` and any `+json`
subtype (RFC 6839 §3.1), such as `application/problem+json`.

```swift
let work = client.post(url, body: payload) {
    var request = $0
    request.headerFields.setValue(MediaType.applicationJSON)
    return request
}
let isJSON = try response.headerFields.value(MediaType.self)?.isJSON ?? false
```

``CacheControl`` is the `Cache-Control` field of RFC 9111 §5.2: its ``CacheControl/directives`` in
the order they were written, each a ``CacheControl/Directive``. A request directive of §5.2.1 or a
response directive of §5.2.2 has a case of its own, with its number of seconds or its field names,
and its name is read in any case. Any other directive is kept as a ``CacheControl/Extension`` with
its name and argument, and so is a defined one whose argument its definition doesn't allow, such
as `max-age=soon`, so a value forwarded or sent back loses nothing. An argument is read whether it
is a token or a quoted-string, and a number of seconds past 2^31 reads as 2^31 (§1.2.2). A
directive given twice is kept twice, and ``CacheControl/maxAge`` is the first `max-age`, as
§4.2.1 has a cache use the first. The value only reads and writes the directives; what a cache
does with them is up to the cache. A value that breaks the list grammar throws
``MalformedCacheControl``.

```swift
let maxAge = try response.headerFields.value(CacheControl.self)?.maxAge
let work = client.get(url) {
    var request = $0
    request.headerFields.setValue(CacheControl([.noCache(), .maxStale(30)]))
    return request
}
```

#### Links to other resources

``Location`` is the `Location` field of RFC 9110 §10.2.2: the resource a 201 created, or the one a
3xx redirects to. ``WebLinks`` is the `Link` field of RFC 8288 §3: links from the response's
resource to others, each a ``WebLink`` with a target, its ``WebLink/RelationType``s and its
target attributes. Both hold URI-references that may be relative, so their context is the URL to
resolve them against, as RFC 3986 §5.2 does: pass the request's URL. After a redirect the right
base is the URL the request ended at (RFC 3986 §5.1.3), which the client's output doesn't carry
yet. ``WebLinks/url(for:)`` finds a target by relation type, compared case-insensitively, and
skips links whose `anchor` gives them another context. ``WebLink/RelationType/next``,
``WebLink/RelationType/prev``, ``WebLink/RelationType/first`` and ``WebLink/RelationType/last``
are the pagination types of IANA's Link Relations registry. A link's ``WebLink/title`` decodes
`title*` (RFC 8187) and falls back to `title`. A value that breaks the grammar throws
``MalformedLocation`` or ``MalformedWebLink``, and so does a reference that gives an `http` or
`https` URL a userinfo, which RFC 9110 §4.2.4 has a recipient treat as an error because it can
hide the real host.

```swift
let (data, response) = try await client.get(url).execute()
let nextPage = try response.headerFields.value(WebLinks.self, context: url)?.url(for: .next)
let created = try response.headerFields.value(Location.self, context: url)?.url
```

#### Conditional requests

A response's validators identify the representation it carries. A conditional request sends them
back, so the server applies it only if the current representation is, or isn't, that one
(RFC 9110 §8.8 and §13).
``EntityTag`` is the `ETag` field: an opaque tag, strong or marked weak with `W/`. Its
``EntityTag/strongly(matches:)`` and ``EntityTag/weakly(matches:)`` are the two comparisons of
RFC 9110 §8.8.3.2, so `W/"a"` and `"a"` match under the weak one and not the strong one.
``LastModified`` is the `Last-Modified` field, an HTTP-date read in any of its three forms.

``IfNoneMatch`` revalidates stored copies: a GET with their tags is answered 304 Not Modified when
one is still current, and a 304 comes back as the response, not an error. ``IfMatch`` guards a
change against a lost update: a PUT with the tag the representation was read with fails when
someone else changed it, and the server's 412 Precondition Failed throws
``HTTPClientError/preconditionFailed`` carrying the response and its current `ETag`. Each holds
either ``IfMatch/any``, the `*` that stands for any current representation, or a list of tags.
``IfModifiedSince`` and ``IfUnmodifiedSince`` do the same with a date, for a resource that sends
no entity tags. A tag that breaks the grammar, or a `*` mixed into a list, throws
``MalformedEntityTag``, and a date that isn't one throws ``MalformedHTTPDate``.

```swift
let (data, response) = try await client.get(url) {
    var request = $0
    request.headerFields.setValue(IfNoneMatch.entityTags([storedTag]))
    return request
}.execute()
if response.status == .notModified {
    // The stored copy is still current.
}
```

A server checks the tags of `If-Match` with the strong comparison and those of `If-None-Match`
with the weak one (RFC 9110 §13.1.1 and §13.1.2), and lets an entity tag field win over the date
field beside it (§13.2.2). Evaluating the conditions is the server's job, so the client only
builds and reads them.

#### Authentication

``Authorization`` is the `Authorization` field of RFC 9110 §11.6.2, holding ``Credentials``: an
authentication scheme, then a token68 or a list of ``AuthenticationParameter``s.
``Credentials/bearer(_:)`` sends an OAuth 2.0 access token (RFC 6750 §2.1), and
``Credentials/basic(userID:password:)`` a user-id and password, encoded as RFC 7617 §2 says: in
UTF-8 and base64, with a colon in the user-id an error. ``Credentials/userPass`` decodes them
again. Credentials print as their scheme alone, as in `Bearer <redacted>`, so a value that reaches
a log doesn't leak its token or password, and the client never logs header fields.

``WWWAuthenticate`` is the `WWW-Authenticate` field of §11.6.1: the ``Challenge``s a server
accepts, in order. A 401 Unauthorized throws ``HTTPClientError/unauthorized`` carrying the
response, so read the field from the error. A challenge's parameters are separated by commas, as
the challenges are, and the grammar settles which is which: an element that starts `name=` is a
parameter of the challenge before it, and any other starts a challenge. Schemes and parameter
names are read in any case, values in either the token or the quoted-string form. A parameter
given twice in one challenge, or a value that breaks the grammar, throws
``MalformedAuthentication``. ``ProxyAuthorization`` and ``ProxyAuthenticate`` are the same fields
for a proxy (§11.7), whose 407 throws ``HTTPClientError/proxyAuthenticationRequired``.

Getting new credentials when a server refuses them is up to the caller. The client sends the
credentials it is given and reports the challenges it gets back.

```swift
do {
    return try await client.get(url) {
        var request = $0
        request.headerFields.setValue(Authorization(try .bearer(await tokens.current)))
        return request
    }.execute()
} catch let error as HTTPClientError where error == .unauthorized {
    let challenges = try error.response?.headerFields.value(WWWAuthenticate.self)?.challenges ?? []
    let realm = challenges.first?.realm
    throw SignInRequired(realm: realm)
}
```

### A service with its own configuration

A service built on the client holds one, built in its initializer from the configuration its
requests share. The injection macros don't take a factory's parameter, so the initializer calls
the factory itself.

```swift
import Foundation
import HTTPTypes
import RESTService

extension Container {
    /// The session the weather service sends its requests over.
    static let weatherSession = Factory(scope: .cached) {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 10
        return URLSession(configuration: configuration)
    }
}

struct WeatherService {
    let restService: any RESTService

    init() {
        restService = Container.RESTService(RESTServiceConfiguration(
            baseURL: URL(string: "https://weather.example.com/v2/"),
            headerFields: [.accept: "application/json"],
            session: Container.weatherSession()
        ))
    }
}
```

The service then asks for `URL(string: "forecast")`, which goes to
`https://weather.example.com/v2/forecast`. A base URL resolves a relative URL as RFC 3986
describes, so a base that doesn't end in a slash loses its last path segment:
`https://weather.example.com/v2` with `forecast` gives `https://weather.example.com/forecast`. The
base's own query is dropped. A URL with a scheme ignores the base.

The default header fields go only to the base URL's origin: its scheme, host and port, with a
missing port read as the scheme's default. A request to any other server, through an absolute URL
or a `//host` reference, starts without them, so a default `Authorization` stays with the service
it belongs to. Without a base URL, every request gets them. A request modifier receives the
default header fields in the `HTTPRequest`, so it can replace one by setting a field with the same
name, or remove one.

A TRACE never gets the default header fields, because its response echoes the request back, and
RFC 9110 §9.3.8 says a client must not send fields with sensitive data, such as stored
credentials, in one. When a request modifier turns another method into TRACE, the defaults it
still returns unchanged are removed, and the fields it set itself are sent. A TRACE can't carry a
body either: a non-empty one throws ``RESTServiceError/invalidRequest`` and sends nothing.

The service's tests either register a mock client for every configuration,
`Container.RESTService.register { _ in mock }`, or call `Container.RESTService.useProduction()`
and register a stubbed session on `Container.weatherSession`. A mock answers with an error status
by throwing one made with ``HTTPClientError/init(request:response:data:)`` or
``HTTPServerError/init(request:response:data:)``, which carries its request, response and body as
a real one does, so `respondToRateLimiting` waits out its `Retry-After`.

### Logging

The client logs to the swift-log `Logger` that
``DependencyInjection/Container/RESTServiceLogger`` resolves, which is
`Logger(label: "RESTService")` unless you register another. With the default, the records go
wherever your app's `LoggingSystem.bootstrap` sends them. Register a logger to send them
somewhere else. Do it once at startup, before you build any client: a client keeps the logger it
was built with, and `respondToRateLimiting` resolves it when you apply the operator.

Each request logs a `debug` record as it is sent and when it is cancelled. An error status gets a
`notice` with the status, and so does a request that got no response, with the error's case and,
for a transport failure, its `URLError` code. None of these is an `error` record, as only the caller
knows whether the request will be retried. `respondToRateLimiting` logs each retry at `info` as it
sends it, with the status it waited out and the wait. Records carry the method, host and status
only, never a path, query, header field or body.

Anything swift-log can send to works, through a `LogHandler`. This one forwards the records to
Apple's unified logging through `os.Logger`:

```swift
import Logging
import os
import RESTService

struct UnifiedLogHandler: LogHandler {
    let logger: os.Logger
    var metadata: Logging.Logger.Metadata = [:]
    var logLevel: Logging.Logger.Level = .debug

    init(label: String) {
        logger = os.Logger(subsystem: "com.example.app", category: label)
    }

    subscript(metadataKey key: String) -> Logging.Logger.Metadata.Value? {
        get { metadata[key] }
        set { metadata[key] = newValue }
    }

    func log(event: LogEvent) {
        let type: OSLogType = switch event.level {
        case .trace, .debug: .debug
        case .info, .notice: .info
        case .warning: .default
        case .error: .error
        case .critical: .fault
        }
        let metadata = metadata.merging(event.metadata ?? [:]) { $1 }
        logger.log(level: type, "\(event.message.description) \(metadata.description)")
    }
}

Container.RESTServiceLogger.register {
    Logging.Logger(label: "network", factory: UnifiedLogHandler.init)
}
```

## Topics

### The client

- ``RESTService/RESTService``
- ``RESTService/Output``
- ``RESTServiceError``

### Error statuses

- ``HTTPError``
- ``HTTPClientError``
- ``HTTPServerError``
- ``NotClientErrorStatus``
- ``NotServerErrorStatus``

### Changing a request

- ``RESTService/RequestModifier``

### Any method

- ``RESTService/request(_:method:body:requestModifier:)``
- ``RESTService/request(_:method:body:)``

### Methods without a body

- ``RESTService/get(_:requestModifier:)``
- ``RESTService/get(_:)``
- ``RESTService/head(_:requestModifier:)``
- ``RESTService/head(_:)``
- ``RESTService/delete(_:requestModifier:)``
- ``RESTService/delete(_:)``
- ``RESTService/options(_:requestModifier:)``
- ``RESTService/options(_:)``
- ``RESTService/trace(_:requestModifier:)``
- ``RESTService/trace(_:)``
- ``RESTService/connect(_:requestModifier:)``
- ``RESTService/connect(_:)``

### Methods with a body

- ``RESTService/post(_:body:requestModifier:)``
- ``RESTService/post(_:body:)``
- ``RESTService/put(_:body:requestModifier:)``
- ``RESTService/put(_:body:)``
- ``RESTService/patch(_:body:requestModifier:)``
- ``RESTService/patch(_:body:)``

### Status

- ``HTTPTypes/HTTPResponse/isRateLimited``
- ``HTTPTypes/HTTPResponse/Status/isHeuristicallyCacheable``

### Operators

- ``Afluent/AsynchronousUnitOfWork/respondToRateLimiting(retries:fallback:maximumWait:retryingNonIdempotentMethods:)``

### Header values

- ``HTTPFieldValue``
- ``HTTPTypes/HTTPFields/value(_:context:)``
- ``HTTPTypes/HTTPFields/value(_:)``
- ``HTTPTypes/HTTPFields/setValue(_:)``
- ``HTTPTypes/HTTPResponse/retryAfter(receivedAt:)``
- ``RetryAfter``
- ``MalformedRetryAfter``
- ``MediaType``
- ``MediaType/Parameter``
- ``MalformedMediaType``
- ``CacheControl``
- ``CacheControl/Directive``
- ``CacheControl/Extension``
- ``MalformedCacheControl``
- ``Location``
- ``MalformedLocation``
- ``WebLinks``
- ``WebLink``
- ``WebLink/RelationType``
- ``WebLink/TargetAttribute``
- ``MalformedWebLink``

### Conditional requests

- ``EntityTag``
- ``IfMatch``
- ``IfNoneMatch``
- ``MalformedEntityTag``
- ``LastModified``
- ``IfModifiedSince``
- ``IfUnmodifiedSince``
- ``MalformedHTTPDate``

### Authentication

- ``Authorization``
- ``ProxyAuthorization``
- ``Credentials``
- ``Credentials/UserPass``
- ``WWWAuthenticate``
- ``ProxyAuthenticate``
- ``Challenge``
- ``AuthenticationParameter``
- ``MalformedAuthentication``

### Registrations

- ``DependencyInjection/Container/RESTService``
- ``RESTServiceConfiguration``
- ``DependencyInjection/Container/RESTServiceClock``
- ``DependencyInjection/Container/RESTServiceNow``
- ``DependencyInjection/Container/RESTServiceLogger``
