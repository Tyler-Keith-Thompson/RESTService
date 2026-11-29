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
until it is executed, and every status comes back as a ``Response``. It throws only when no
response arrives: a ``RESTServiceError`` says why, and cancelled work throws `CancellationError`.
The configuration holds a base URL that relative URLs resolve against, header fields requests
start with, and the session requests go over. Each client keeps the configuration it was built
with, so clients with different configurations work side by side.

```swift
let client = Container.RESTService(RESTServiceConfiguration(session: session))
```

### Changing a request

Each method has a form that takes a ``RESTService/RequestModifier``: a closure that gets the
``Request`` about to be sent and returns the one to send.
``Request/addingValue(_:forHTTPHeaderField:)`` sets a header field and ``Request/addingData(_:)``
sets the body. Each returns a changed copy, so they chain:

```swift
let work = client.post(url, body: nil) {
    $0.addingValue("application/json", forHTTPHeaderField: .contentType)
        .addingValue("Bearer \(await tokens.current)", forHTTPHeaderField: .authorization)
        .addingData(payload)
}
```

The modifier runs again on every execution and every retry attempt, so a retry sends a request
built afresh. An expired token comes back as a 401 ``Response`` rather than an error, so to
refresh it and try again, throw an error of your own from a `tryMap` when the status is
`.unauthorized`, refresh the token in a `tryCatch`, and `retry` on that error alone. The retry
carries the new token.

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

``Response/status`` is the status the server sent, and its `kind` is the status class RFC 9110
§15 names after the code's first digit: `informational`, `successful`, `redirection`,
`clientError` and `serverError`, or `invalid` for a code outside 100 through 599.
``HTTPTypes/HTTPResponse/Status/isHeuristicallyCacheable`` says whether RFC 9110 §15.1 lets a cache reuse a response with that
status when its header fields say nothing about freshness.

```swift
guard response.status.kind == .successful else { throw UnexpectedStatus(response.status) }
```

### Waiting before a retry

``Response/isRateLimited`` is true for a 429 Too Many Requests and for a 503 Service Unavailable
that carries a `Retry-After` field. ``Response/retryAfter(receivedAt:)`` parses that field into a
``RetryAfter``, whether it is a number of seconds or a date in any form RFC 9110 has a recipient
accept, and ``RetryAfter/delay(after:)`` turns it into a `Duration` counted from when the response
arrived. It gives `nil` when the response has no such field, and a value that is neither form throws
``MalformedRetryAfter``.

```swift
let response = try await client.get(url).execute()
let receivedAt = Date()
if response.isRateLimited, let retryAfter = try response.retryAfter(receivedAt: receivedAt) {
    try await clock.sleep(for: retryAfter.delay(after: receivedAt))
}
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
let retryAfter = try response.httpResponse.headerFields.value(RetryAfter.self, context: receivedAt)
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
default header fields in the ``Request``, so it can replace one by setting a field with the same
name, or remove one.

The service's tests either register a mock client for every configuration,
`Container.RESTService.register { _ in mock }`, or call `Container.RESTService.useProduction()`
and register a stubbed session on `Container.weatherSession`.

## Topics

### The client

- ``RESTService/RESTService``
- ``Response``
- ``RESTServiceError``

### Changing a request

- ``RESTService/RequestModifier``
- ``Request``
- ``Request/addingValue(_:forHTTPHeaderField:)``
- ``Request/addingData(_:)``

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

- ``Response/status``
- ``Response/isRateLimited``
- ``HTTPTypes/HTTPResponse/Status/isHeuristicallyCacheable``

### Header values

- ``HTTPFieldValue``
- ``HTTPTypes/HTTPFields/value(_:context:)``
- ``HTTPTypes/HTTPFields/value(_:)``
- ``Response/retryAfter(receivedAt:)``
- ``RetryAfter``
- ``MalformedRetryAfter``

### Registrations

- ``DependencyInjection/Container/RESTService``
- ``RESTServiceConfiguration``
