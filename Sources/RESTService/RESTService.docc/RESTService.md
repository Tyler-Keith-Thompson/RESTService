# ``RESTService``

An HTTP client for Swift that models the HTTP spec as types.

## Overview

RESTService is built on Apple's HTTP types for its vocabulary, Afluent for its units of work,
DependencyInjection for its default client, and HTTPErrors for the errors a 4xx or 5xx throws and
the typed header fields beneath its own. `import RESTService` brings all of them.

```swift
import RESTService
```

Resolve a client from ``DependencyInjection/Container/RESTService``, passing its
``RESTServiceConfiguration``, and call the method you need: ``RESTService/get(_:requestModifier:)``, ``RESTService/post(_:body:requestModifier:)`` and
the rest of the methods RFC 9110 names. For any other method, extension methods included, call
``RESTService/request(_:method:body:requestModifier:)``. The work a method returns sends nothing
until it is executed. A 1xx, 2xx or 3xx status comes back as a ``RESTServiceResponse``: the
body, its `HTTPResponse` and the URL it came from, which after a redirect is the URL the redirect
ended at. A 4xx or 5xx throws `HTTPClientError` or `HTTPServerError` carrying the request sent,
the response, its body and that URL, and a code outside 100 through 599 throws
`HTTPServerError` as a 500. When no response arrives, a ``RESTServiceError`` says why, and
cancelled work throws `CancellationError`.
The configuration holds a base URL that relative URLs resolve against, header fields requests
start with, and the ``RESTServiceTransport`` that sends them. Each client keeps the configuration
it was built with, so clients with different configurations work side by side.

```swift
let client = Container.RESTService(RESTServiceConfiguration(transport: transport))
let output = try await client.get(url).execute()
```

### Choosing a transport

A transport is a product of its own, so an app builds only the HTTP stack it sends with.
[RESTServiceURLSession](https://tyler-keith-thompson.github.io/RESTService/documentation/restserviceurlsession)
sends over a `URLSession`, for apps on Apple platforms and tools on Linux.
[RESTServiceAsyncHTTPClient](https://tyler-keith-thompson.github.io/RESTService/documentation/restserviceasynchttpclient)
sends over an AsyncHTTPClient `HTTPClient`, for a server or other code on SwiftNIO. Each re-exports
RESTService, so its import is the only one a service needs, and adds a configuration initializer
that takes a session or an `HTTPClient` in place of the transport. <doc:ChoosingATransport> says
which to pick, how to configure each, what each caches and how tests replace it.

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
built afresh. An expired token throws `HTTPClientError.unauthorized`, so to refresh it and try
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

### Decoding and encoding content

[RESTServiceContent](https://tyler-keith-thompson.github.io/RESTService/documentation/restservicecontent), a product of its own, encodes and decodes bodies.
Its `decode(type:decoder:)` decodes a response's content into a
`Decodable` value, once its `Content-Type` is a media type the decoder reads, and throws
`ContentDecodingError` when there is no content, the media type is another or the content
doesn't decode. The methods that take a body also take an `Encodable` one with an encoder, such as
`post(_:body:encoder:requestModifier:)`, and send the encoder's media type as the
`Content-Type`. JSON comes built in. `ContentDecoder` and `ContentEncoder` let you add any
other format in your own module. [Decoding and encoding content](https://tyler-keith-thompson.github.io/RESTService/documentation/restservicecontent/decodingandencodingcontent) covers all three.

### Calling an OpenAPI-generated client

[RESTServiceOpenAPI](https://tyler-keith-thompson.github.io/RESTService/documentation/restserviceopenapi),
a product of its own, sends the requests of a client that swift-openapi-generator generates
through a configuration's transport. Its call to an operation is a unit of work that throws
`HTTPClientError`, `HTTPServerError` and ``RESTServiceError`` as the client's requests do, so
the operators below chain onto it unchanged.
[Using an OpenAPI-generated client](https://tyler-keith-thompson.github.io/RESTService/documentation/restserviceopenapi/usinganopenapigeneratedclient)
covers generating the client, error statuses, streamed bodies and testing.

### Streaming bodies

``RESTService/streamRequest(_:method:body:requestModifier:consumingResponse:)`` hands a closure
of yours the response's head and its body as an `HTTPBody` to read a chunk at a time, before the
whole body has arrived, and takes a request body the same way. <doc:StreamingBodies> covers
reading, sending, error statuses, cancellation and what each transport streams.

### Receiving server-sent events

``RESTService/serverSentEvents(_:method:body:lastEventID:requestModifier:consumingEvents:)``
reads a `text/event-stream` response as a ``ServerSentEventSequence`` of events, each given as
soon as it arrives. Nothing reconnects on its own: the sequence's iterator holds the last event ID
and reconnection time to resume with, sent back as a ``LastEventID``.
<doc:ServerSentEvents> covers reading events, resuming a dropped stream and what each transport
streams.

### Uploading and downloading files

``RESTService/upload(_:method:fromFile:requestModifier:)`` sends a file as a request's body and
``RESTService/download(_:method:to:requestModifier:)`` writes a response's body to a file, each a
chunk at a time. ``Afluent/AsynchronousUnitOfWork/transferEvents()`` turns any unit of work into a
sequence of its progress, as ``TransferProgress`` values, and then its output.
<doc:TransferringFiles> covers both, what a failed download leaves and showing progress.

### Handling error statuses

A 4xx status throws `HTTPClientError` and a 5xx `HTTPServerError`: the client error and
server error classes of RFC 9110 §15.5 and §15.6. Each carries the `HTTPRequest` sent, the
`HTTPResponse` and its body, so the caller still has the header fields and any problem
description. A code HTTPTypes doesn't name, such as 499 or 590, throws
its class's error, as RFC 9110 §15 has a client treat an unrecognized code as its class's x00.
A code outside 100 through 599, such as 600 or 999, is invalid, and RFC 9110 §15 says to handle it
as a 5xx: it throws `HTTPServerError` with status 500, whose `response` keeps the code sent.
Equality compares the status alone, so a constant such as `HTTPClientError.notFound` names a
status to catch, and `any` `HTTPError` catches both classes. These types come from the
[HTTPErrors](https://github.com/Tyler-Keith-Thompson/HTTPErrors) package, which RESTService
re-exports, so a file that imports RESTService catches them without importing it.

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

#### Problem details

An API may explain an error status in a problem details object (RFC 9457), a JSON body labeled
`application/problem+json`. ``HTTPErrorModule/HTTPError/problemDetails()`` reads it from the error as a
``ProblemDetails``: its ``ProblemDetails/type`` identifying the problem, a
``ProblemDetails/title``, a ``ProblemDetails/detail`` about this occurrence, an
``ProblemDetails/instance`` identifying it, and the ``ProblemDetails/status`` the server
generated, which is only advisory and may disagree with the response's. Its `type` and
`instance` resolve against the error's `HTTPError.url`, the URL the response came from after any
redirects, as a `Location` does. A problem without a `type` has `about:blank`, the type that means
nothing beyond the status. A member whose JSON value has the wrong type is ignored, as RFC 9457
§3.1 requires. The members a problem type adds, such as a balance, decode into a type of yours with
`extensions(as:decoder:)`, from [RESTServiceContent](https://tyler-keith-thompson.github.io/RESTService/documentation/restservicecontent). A body under any other media type gives `nil`, and one
labeled `application/problem+json` that isn't a JSON object throws ``MalformedProblemDetails``.
Only the JSON format is read, not RFC 9457's XML one.

```swift
do {
    return try await client.post(url, body: payload).execute()
} catch let error as HTTPClientError {
    guard let problem = try error.problemDetails() else { throw error }
    if problem.type == outOfCredit {
        let credit = try problem.extensions(as: OutOfCredit.self)
        throw PurchaseFailure.outOfCredit(balance: credit.balance)
    }
    throw error
}
```

### When no response arrives

A ``RESTServiceError`` is the reason a request gave no response.
``RESTServiceError/transportFailed(_:request:)`` carries a ``TransportFailure``, which tells a
request that was never sent (``TransportFailure/notSent``, such as no network) from one that timed
out (``TransportFailure/timedOut``) or lost its connection
(``TransportFailure/connectionLost``), so a caller can show the first and retry the others. ``RESTServiceError/notHTTPResponse`` is an answer without a status, and
``RESTServiceError/invalidRequest`` a request that can't be sent. An error the request modifier
throws reaches the caller unchanged. Cancelling the task that runs the work throws
`CancellationError`, which Afluent's `retry` doesn't retry. To send a request again after a
transport failure, as far as RFC 9110 lets a client repeat it, apply
``Afluent/AsynchronousUnitOfWork/retryTransportFailures(retries:backoff:retryingNonIdempotentMethods:)``;
<doc:RetryingTransportFailures> says which failures it retries.

```swift
do {
    _ = try await client.get(url).execute()
} catch RESTServiceError.transportFailed(.notSent, _) {
    // Never sent, as when offline: show it rather than retrying.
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

A 429 Too Many Requests or a 503 Service Unavailable may say in its `Retry-After` field how long
to wait, or in its `RateLimit` field how much quota is left and for how long. ``RateLimit`` and
``RateLimitPolicy`` are the `RateLimit` and `RateLimit-Policy` fields of
draft-ietf-httpapi-ratelimit-headers-12. <doc:HandlingRateLimits> reads those fields, waits them
out with
``Afluent/AsynchronousUnitOfWork/respondToRateLimiting(retries:fallback:maximumWait:retryingNonIdempotentMethods:)``,
`Retry-After` first, and tests the waits on a test clock.
``Afluent/AsynchronousUnitOfWork/pacingToRateLimit()`` waits before a request is sent instead:
once a response from an origin reports a policy with no quota left, the next paced request to that
origin waits for the policy's effective window.

### Typed header fields

A type that conforms to `HTTPFieldValue` names a header field, parses its value and serializes
it back. `HTTPFields.value(_:context:)` finds the field and parses it, giving `nil`
when the field is absent and throwing the type's error when it is malformed. The context is what
parsing needs besides the text: `RetryAfter` takes the date the response arrived, and a type
that needs only the text is read with `HTTPFields.value(_:)`. A field on more than one line is parsed
once, its lines joined with a comma and a space as RFC 9110 §5.3 combines a list, so a field that
takes a single value throws when it is repeated. `HTTPFieldValue`, these two methods and the
fields an error status carries (`RetryAfter`, `WWWAuthenticate`, `ProxyAuthenticate`,
`Allow` and `ContentRange`) come from HTTPErrors; every other field type here is RESTService's.

A field value can hold bytes from 0x80 up, obs-text, which RFC 9110 §5.5 has a recipient treat as
opaque data. When a field's bytes aren't all UTF-8, a type whose grammar carries obs-text reads
the field as ISO-8859-1 text, each byte the character of the same number, and
`HTTPFields.setValue(_:)` sends it back as those bytes; such a value compares unequal to the
same text read from UTF-8. Those types conform to HTTPErrors' `ISOLatin1FieldValue`: here,
MediaType, AcceptPatch, Accept, Authorization, ProxyAuthorization,
AuthenticationInfo, ProxyAuthenticationInfo, CacheControl, WebLinks,
UserAgent, Server, EntityTag, IfMatch, IfNoneMatch, IfRange and
LastEventID, beside HTTPErrors' `WWWAuthenticate` and `ProxyAuthenticate`. Other types get
each byte that isn't UTF-8 as U+FFFD. Whether such bytes arrive at all is the transport's: each
transport's documentation says.

```swift
let retryAfter = try response.headerFields.value(RetryAfter.self, context: receivedAt)
```

`HTTPFields.setValue(_:)` goes the other way, setting the field to the value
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

``Age`` is the `Age` field of RFC 9111 §5.1: how many seconds ago a cache on the way says the
response was generated or validated at the origin server. A list reads as its first member, as
§5.1 has a cache read one, and a first member that isn't a number of seconds throws
``MalformedAge``, which a caller treats as no `Age` at all. ``Expires`` is the `Expires` field of
§5.3, an HTTP-date read in any of its three forms. One that isn't a date, such as `0`, throws
``MalformedHTTPDate``, and §5.3 has a cache read that as already expired.

#### Links to other resources

``Location`` is the `Location` field of RFC 9110 §10.2.2: the resource a 201 created, or the one a
3xx redirects to. ``WebLinks`` is the `Link` field of RFC 8288 §3: links from the response's
resource to others, each a ``WebLink`` with a target, its ``WebLink/RelationType``s and its
target attributes. Both hold URI-references that may be relative, so their context is the URL to
resolve them against, as RFC 3986 §5.2 does: pass the response's ``RESTServiceResponse/url``, the
URL the response came from. After a redirect that is the URL the request ended at, which RFC 3986
§5.1.3 makes the base. ``WebLinks/url(for:)`` finds a target by relation type, compared
case-insensitively, and skips links whose `anchor` gives them another context.
``WebLink/RelationType/next``,
``WebLink/RelationType/prev``, ``WebLink/RelationType/first`` and ``WebLink/RelationType/last``
are the pagination types of IANA's Link Relations registry. A link's ``WebLink/title`` decodes
`title*` (RFC 8187) when it was sent as a token, the only form RFC 8187 allows, and otherwise
falls back to `title`. Its ``WebLink/type`` is the `type` hint as a ``MediaType``, and its
``WebLink/hreflangs`` the `hreflang` hints that are well-formed ``LanguageTag``s; a value outside
its grammar gives `nil` or is left out, and the rest of the link still reads. A value that breaks the grammar throws
``MalformedLocation`` or ``MalformedWebLink``, and so does a reference that gives an `http` or
`https` URL a userinfo, which RFC 9110 §4.2.4 has a recipient treat as an error because it can
hide the real host.

```swift
let output = try await client.get(collection).execute()
let nextPage = try output.response.headerFields.value(WebLinks.self, context: output.url)?.url(for: .next)
let created = try output.response.headerFields.value(Location.self, context: output.url)?.url
```

``Pages`` follows those `next` links: an asynchronous sequence of a collection's pages that sends
each page's request only when the page is asked for, with the operators each page's work needs,
such as `respondToRateLimiting`, applied by the closure that makes it. It ends after the last
page, and throws ``PageCycle`` when a `next` link leads back to a page already read.
<doc:BuildingAService> pages through a list with it.

```swift
let pages = Pages(startingAt: url) { page in client.get(page) }
for try await page in pages {
    // One page at a time.
}
```

#### Allowed methods

`Allow` is the `Allow` field of RFC 9110 §10.2.1: the methods the target resource supports, in
the order the server listed them. A server must send it with a 405 Method Not Allowed, which the
client throws as `HTTPClientError.methodNotAllowed` with the response attached, so read the field
from the error. Each
method is an `HTTPRequest.Method`, a token compared case-sensitively (§9.1), so `get` is not
`GET` and an extension method such as `PROPFIND` is kept as written. An empty value means the
resource allows no methods. A method that isn't a token throws `MalformedAllow`.

```swift
let methods = try error.response?.headerFields.value(Allow.self)?.methods ?? []
```

``AcceptPatch`` is the `Accept-Patch` field of RFC 5789 §3.1: the patch document formats the
server takes for the resource, as media types in the order it listed them. A server should send it
with a 415 Unsupported Media Type answering a PATCH, which the client throws as
`HTTPClientError.unsupportedMediaType`, so read it from that error's response. Each element is
read as a ``MediaType`` is, parameters included. The field must name at least one media type, so
an empty value, or one with only commas, throws ``MalformedMediaType``, and so does an element
that isn't a media type.

```swift
let formats = try error.response?.headerFields.value(AcceptPatch.self)?.mediaTypes ?? []
```

#### Content negotiation

``Accept``, ``AcceptCharset``, ``AcceptEncoding`` and ``AcceptLanguage`` are the preference
fields of RFC 9110 §12.5. Each holds its preferences in the order they were listed, and each
preference pairs what it is for with a ``QualityValue``, its weight from 0 (not acceptable) to 1,
held in thousandths so no weight rounds. An `Accept` preference is for a ``MediaRange``, such as
`text/*` or `*/*` with its parameters. An `Accept-Language` preference is for a
``LanguageRange`` such as `en-GB` (RFC 4647 §2.1). An `Accept-Charset` preference is for a
charset, and `*` stands for any other one. An `Accept-Encoding` preference is for an
``AcceptEncoding/Coding``: a ``ContentCoding``, `identity` for no encoding, or `*` for any other
content coding. A preference with no `q` weighs 1, and its `q` is left
out when it is sent. An empty `Accept-Encoding` asks for no content coding at all (§12.5.3).
A value that breaks the grammar, such as `q=1.5` or `q=.5`, throws
``MalformedContentNegotiation``. Choosing a representation from the preferences is up to the
caller.

```swift
let json = try MediaRange(type: "application", subtype: "json")
let anything = try MediaRange(type: "*", subtype: "*")
request.headerFields.setValue(try Accept([
    Accept.Preference(mediaRange: json, quality: QualityValue(thousandths: 1000)),
    Accept.Preference(mediaRange: anything, quality: QualityValue(thousandths: 100)),
]))
let codings = try error.response?.headerFields.value(AcceptEncoding.self)?.preferences ?? []
```

#### Representation metadata

``ContentEncoding``, ``ContentLanguage`` and ``ContentLocation`` are the representation metadata
fields of RFC 9110 §8. A `Content-Encoding` lists the ``ContentCoding``s applied to the content,
in the order they were applied. Codings compare ignoring case, and `x-gzip` and `x-compress` equal
``ContentCoding/gzip`` and ``ContentCoding/compress``, as §8.4.1.1 and §8.4.1.3 ask. A
`Content-Language` lists the audience's languages, each a well-formed ``LanguageTag``
(RFC 5646 §2.1), checked against the grammar but not the registry. A `Content-Location` is a URI
for the content's own resource, without a fragment. A relative one resolves against the URL the
response came from, so pass ``RESTServiceResponse/url`` as its context. A value that breaks its
grammar throws ``MalformedRepresentationMetadata``.

```swift
let output = try await client.put(document, body: payload).execute()
let codings = try output.response.headerFields.value(ContentEncoding.self)?.codings ?? []
let languages = try output.response.headerFields.value(ContentLanguage.self)?.tags
let isCurrent = try output.response.headerFields.value(ContentLocation.self, context: output.url)?.url == output.url
```

#### Message context

``UserAgent``, ``Server``, ``From`` and ``Referer`` are the message context fields of RFC 9110
§10. `User-Agent` and `Server` name software as a ``Product``, a name and an optional version,
followed by more products and comments, each a ``ProductOrComment``. A value always starts with a
product, and is sent with one space between elements. A comment is read as its text and sent with
only `(`, `)` and `\` escaped. `From` is an email address, a mailbox (RFC 5322 §3.4), with an
optional display name. `Referer` is a URI without a fragment or a userinfo, and a relative one
resolves against the request's target URL. Of these, the client sends only a `User-Agent` itself,
the configuration's ``RESTServiceConfiguration/userAgent``, ``UserAgent/restService`` by default. A value
that breaks its grammar throws ``MalformedContextField``.

```swift
let userAgent = try UserAgent(Product(name: "Example", version: "2.4"), [.comment("iOS 18.1")])
request.headerFields.setValue(userAgent)
let server = try error.response?.headerFields.value(Server.self)?.product.name
```

#### Conditional requests

A response's validators identify the representation it carries. A conditional request sends them
back, so the server applies it only if the current representation is, or isn't, that one
(RFC 9110 §8.8 and §13).
``EntityTag`` is the `ETag` field: an opaque tag, strong or marked weak with `W/`. Its
``EntityTag/strongly(matches:)`` and ``EntityTag/weakly(matches:)`` are the two comparisons of
RFC 9110 §8.8.3.2, so `W/"a"` and `"a"` match under the weak one and not the strong one.
``LastModified`` is the `Last-Modified` field, an HTTP-date read in any of its three forms.
``OriginationDate`` reads the `Date` field the same way: when the server generated the response,
by its own clock.

``IfNoneMatch`` revalidates stored copies: a GET with their tags is answered 304 Not Modified when
one is still current, and a 304 comes back as the response, not an error. ``IfMatch`` guards a
change against a lost update: a PUT with the tag the representation was read with fails when
someone else changed it, and the server's 412 Precondition Failed throws
`HTTPClientError.preconditionFailed` carrying the response and its current `ETag`. Each holds
either ``IfMatch/any``, the `*` that stands for any current representation, or a list of tags.
``IfModifiedSince`` and ``IfUnmodifiedSince`` do the same with a date, for a resource that sends
no entity tags. A tag that breaks the grammar, or a `*` mixed into a list, throws
``MalformedEntityTag``, and a date that isn't one throws ``MalformedHTTPDate``.

```swift
let output = try await client.get(url) {
    var request = $0
    request.headerFields.setValue(IfNoneMatch.entityTags([storedTag]))
    return request
}.execute()
if output.response.status == .notModified {
    // The stored copy is still current.
}
```

A server checks the tags of `If-Match` with the strong comparison and those of `If-None-Match`
with the weak one (RFC 9110 §13.1.1 and §13.1.2), and lets an entity tag field win over the date
field beside it (§13.2.2). Evaluating the conditions is the server's job, so the client only
builds and reads them.

#### Range requests

``RangesSpecifier`` is the `Range` field of RFC 9110 §14.2: a ``RangeUnit`` and the ranges of the
representation a GET asks for. Each ``RangeSpecifier`` is an int-range, from a first position
through an optional last one, a suffix-range, the last so many units, or, for a unit other than
``RangeUnit/bytes``, an other-range kept as text. Positions are `UInt64`, so a number past
`UInt64.max` throws instead of overflowing, as §14.1.2 asks. ``AcceptRanges`` lists the units a
server supports range requests in (§14.3). Units compare ignoring case. ``IfRange`` makes a range
request conditional on a strong ``EntityTag`` or a date (§13.1.5): if the representation has
changed, the server sends all of it rather than the ranges. It can't hold a weak tag, since §13.1.5
has a client never send one. A value that breaks its grammar, a last position before its first,
or a weak tag throws ``MalformedRangeRequestField``. A server that honors the ranges answers 206
Partial Content and one that doesn't answers 200, so check the status before reading the content.

```swift
let output = try await client.get(url) {
    var request = $0
    request.headerFields.setValue(try RangesSpecifier(unit: .bytes, rangeSet: [.intRange(firstPosition: received, lastPosition: nil)]))
    request.headerFields.setValue(try IfRange(entityTag: entityTag))
    return request
}.execute()
let isRemainder = output.response.status == .partialContent
```

#### Authentication

``Authorization`` is the `Authorization` field of RFC 9110 §11.6.2, holding ``Credentials``: an
authentication scheme, then a token68 or a list of `AuthenticationParameter`s.
``Credentials/bearer(_:)`` sends an OAuth 2.0 access token (RFC 6750 §2.1), and
``Credentials/basic(userID:password:)`` a user-id and password, encoded as RFC 7617 §2 says: in
UTF-8 and base64, with a colon in the user-id an error. ``Credentials/userPass`` decodes them
again. Credentials print as their scheme alone, as in `Bearer <redacted>`, so a value that reaches
a log doesn't leak its token or password, and the client never logs header fields.
A request carrying `Bearer` credentials in either authorization field goes only to an `https` URL,
a loopback host or a Unix domain socket, as RFC 6750 §5.3 has a client use transport security;
to any other `http` URL it throws ``RESTServiceError/invalidRequest`` and sends nothing.

`WWWAuthenticate` is the `WWW-Authenticate` field of §11.6.1: the `Challenge`s a server
accepts, in order. A 401 Unauthorized throws `HTTPClientError.unauthorized` carrying the
response, so read the field from the error. A challenge's parameters are separated by commas, as
the challenges are, and the grammar settles which is which: an element that starts `name=` is a
parameter of the challenge before it, and any other starts a challenge. Schemes and parameter
names are read in any case, values in either the token or the quoted-string form. A parameter
given twice in one challenge, or a value that breaks the grammar, throws
`MalformedAuthentication`. ``ProxyAuthorization`` and `ProxyAuthenticate` are the same fields
for a proxy (§11.7), whose 407 throws `HTTPClientError.proxyAuthenticationRequired`.

``AuthenticationInfo`` is the `Authentication-Info` field of §11.6.3: the parameters a scheme
sends once it has accepted the credentials, such as Digest's `nextnonce`, read by name with
``AuthenticationInfo/subscript(parameter:)``. ``ProxyAuthenticationInfo`` is the same field for a
proxy (§11.7.3). Both read a list of `AuthenticationParameter`s and throw
`MalformedAuthentication` for a parameter given twice or a value that breaks the grammar.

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

A service built on the client holds one, built from the configuration its requests share, and is
registered as a factory of its own. It injects the client with `@ConstructorInjected`,
`@LazyInjected` or `@Injected`, passing the configuration after the factory. This one sends over
the shared session, through RESTServiceURLSession's initializer:

```swift
/// The forecasts of a weather API.
struct ForecastService {
    static let api = #URL("https://api.weather.example/v1/")

    @ConstructorInjected(Container.RESTService, RESTServiceConfiguration(baseURL: Self.api))
    var restService: any RESTService
}
```

`#URL` turns a string literal into a `URL`, checked when the code compiles. It comes from
[URLMacro](https://tyler-keith-thompson.github.io/RESTService/documentation/urlmacro), a product
of its own that RESTService doesn't depend on, so only code that imports it builds swift-syntax.

The configuration is evaluated as a stored property's initial value is, when the service is made,
so it can be a literal or read static properties and other factories, but not the service's own
properties. A configuration made with RESTServiceURLSession's initializer resolves its transport's
maker then, in the container current when the service is made, and makes the transport on its
first request. So a test that mocks the client still registers a maker on the transport factory,
which is never called.
<doc:BuildingAService> builds one, and <doc:TestingCodeThatUsesTheClient> tests it with a mock
client or over a mock transport.

### Logging

The client logs to the swift-log `Logger` that
``DependencyInjection/Container/RESTServiceLogger`` resolves, which is
`Logger(label: "RESTService")` unless you register another. With the default, the records go
wherever your app's `LoggingSystem.bootstrap` sends them. Register a logger to send them
somewhere else. Do it once at startup, before you build any client: a client keeps the logger it
was built with, and `respondToRateLimiting` and `retryTransportFailures` resolve it when you apply
them.

Each request logs a `debug` record as it is sent and when it is cancelled. An error status gets a
`notice` with the status, and so does a request that got no response, with the error's case and,
for a transport failure, its ``TransportFailure``. None of these is an `error` record, as only the caller
knows whether the request will be retried. `respondToRateLimiting` logs each retry at `info` as it
sends it, with the status it waited out and the wait, and `retryTransportFailures` with the
failure's cause. Records carry the method, host and status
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

### Essentials

- <doc:ChoosingATransport>
- <doc:BuildingAService>
- <doc:TestingCodeThatUsesTheClient>
- <doc:HandlingRateLimits>
- <doc:RetryingTransportFailures>
- <doc:StreamingBodies>
- <doc:ServerSentEvents>
- <doc:TransferringFiles>

### Standards

- <doc:StandardsConformance>

### The client

- ``RESTService/RESTService``
- ``RESTServiceResponse``
- ``RESTServiceError``

### Transport

- ``RESTServiceTransport``
- ``TransportFailure``

### Error statuses

- ``HTTPErrorModule/HTTPError/problemDetails()``
- ``ProblemDetails``
- ``MalformedProblemDetails``

### Changing a request

- ``RESTService/RequestModifier``

### Any method

- ``RESTService/request(_:method:body:requestModifier:)``
- ``RESTService/request(_:method:body:)``

### Streamed bodies

- ``RESTService/streamRequest(_:method:body:requestModifier:consumingResponse:)``
- ``RESTService/streamRequest(_:method:body:consumingResponse:)``
- ``RESTServiceStreamedResponse``
- ``RESTServiceTransport/stream(_:body:)``

### Server-sent events

- ``RESTService/serverSentEvents(_:method:body:lastEventID:requestModifier:consumingEvents:)``
- ``RESTServiceStreamedResponse/serverSentEvents(lastEventID:)``
- ``ServerSentEventSequence``
- ``NotEventStream``
- ``LastEventID``
- ``MalformedLastEventID``
- ``MediaType/textEventStream``

### Files and progress

- ``RESTService/upload(_:method:fromFile:requestModifier:)``
- ``RESTService/upload(_:method:fromFile:)``
- ``RESTService/download(_:method:to:requestModifier:)``
- ``RESTService/download(_:method:to:)``
- ``RESTServiceDownloadResponse``
- ``FileTransferError``
- ``Afluent/AsynchronousUnitOfWork/transferEvents()``
- ``TransferEventSequence``
- ``TransferEvent``
- ``TransferProgress``

### Methods without a body

- ``RESTService/get(_:requestModifier:)``
- ``RESTService/head(_:requestModifier:)``
- ``RESTService/delete(_:requestModifier:)``
- ``RESTService/options(_:requestModifier:)``
- ``RESTService/trace(_:requestModifier:)``

### Methods with a body

- ``RESTService/post(_:body:requestModifier:)``
- ``RESTService/put(_:body:requestModifier:)``
- ``RESTService/patch(_:body:requestModifier:)``

### Status

- ``HTTPTypes/HTTPResponse/Status/isHeuristicallyCacheable``

### Operators

- ``Afluent/AsynchronousUnitOfWork/respondToRateLimiting(retries:fallback:maximumWait:retryingNonIdempotentMethods:)``
- ``Afluent/AsynchronousUnitOfWork/pacingToRateLimit()``
- ``Afluent/AsynchronousUnitOfWork/retryTransportFailures(retries:backoff:retryingNonIdempotentMethods:)``

### Pagination

- ``Pages``
- ``PageCycle``

### Header values

- ``HTTPTypes/HTTPResponse/retryAfterDelay(receivedAt:)``
- ``MediaType``
- ``MediaType/Parameter``
- ``MalformedMediaType``
- ``AcceptPatch``
- ``Accept``
- ``Accept/Preference``
- ``MediaRange``
- ``AcceptCharset``
- ``AcceptCharset/Preference``
- ``AcceptEncoding``
- ``AcceptEncoding/Preference``
- ``AcceptEncoding/Coding``
- ``AcceptLanguage``
- ``AcceptLanguage/Preference``
- ``LanguageRange``
- ``QualityValue``
- ``MalformedContentNegotiation``
- ``ContentEncoding``
- ``ContentCoding``
- ``ContentLanguage``
- ``LanguageTag``
- ``ContentLocation``
- ``MalformedRepresentationMetadata``
- ``UserAgent``
- ``Server``
- ``Product``
- ``ProductOrComment``
- ``From``
- ``Referer``
- ``MalformedContextField``
- ``CacheControl``
- ``CacheControl/Directive``
- ``CacheControl/Extension``
- ``MalformedCacheControl``
- ``Age``
- ``MalformedAge``
- ``Expires``
- ``Location``
- ``MalformedLocation``
- ``WebLinks``
- ``WebLink``
- ``WebLink/RelationType``
- ``WebLink/TargetAttribute``
- ``MalformedWebLink``

### Rate limits

- ``HTTPTypes/HTTPResponse/rateLimit()``
- ``RateLimit``
- ``ServiceLimit``
- ``HTTPTypes/HTTPResponse/rateLimitPolicy()``
- ``RateLimitPolicy``
- ``QuotaPolicy``
- ``QuotaPolicy/Identifier``
- ``QuotaPolicy/QuotaUnit``
- ``MalformedRateLimit``
- ``RateLimitPacer``

### Conditional requests

- ``EntityTag``
- ``IfMatch``
- ``IfNoneMatch``
- ``MalformedEntityTag``
- ``LastModified``
- ``OriginationDate``
- ``IfModifiedSince``
- ``IfUnmodifiedSince``
- ``MalformedHTTPDate``

### Range requests

- ``RangesSpecifier``
- ``RangeSpecifier``
- ``RangeUnit``
- ``AcceptRanges``
- ``IfRange``
- ``IfRange/Validator``
- ``MalformedRangeRequestField``

### Authentication

- ``Authorization``
- ``ProxyAuthorization``
- ``Credentials``
- ``Credentials/UserPass``
- ``AuthenticationInfo``
- ``ProxyAuthenticationInfo``

### Registrations

- ``DependencyInjection/Container/RESTService``
- ``RESTServiceConfiguration``
- ``DependencyInjection/Container/RESTServiceClock``
- ``DependencyInjection/Container/RESTServiceLogger``
- ``DependencyInjection/Container/RESTServiceRateLimitPacer``
