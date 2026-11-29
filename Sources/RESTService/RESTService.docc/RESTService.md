# ``RESTService``

An HTTP client for Swift that models the HTTP spec as types.

## Overview

RESTService is built on Apple's HTTP types for its vocabulary, Afluent for its units of work and
DependencyInjection for its default client.

```swift
import RESTService
```

Resolve the client from ``DependencyInjection/Container/RESTService`` and call the method you
need: ``RESTService/get(_:requestModifier:)``, ``RESTService/post(_:body:requestModifier:)`` and
the rest of the methods RFC 9110 names. For any other method, extension methods included, call
``RESTService/request(_:method:body:requestModifier:)``. The work a method returns sends nothing
until it is executed, and every status comes back as a ``Response``. It throws only when no
response arrives: a ``RESTServiceError`` says why, and cancelled work throws `CancellationError`.
The client sends its requests over the session
``DependencyInjection/Container/urlSession`` resolves to.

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

### Sessions for one service

A service whose requests need a configuration of their own declares a session factory of its own,
then resolves its client in a nested container where ``DependencyInjection/Container/urlSession``
returns that session. The client keeps that session; clients resolved elsewhere keep theirs.

```swift
import Foundation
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
        // Resolved here, outside the closure, so every client shares one session.
        let session = Container.weatherSession()
        restService = withNestedContainer {
            Container.urlSession.register { session }
            return Container.RESTService()
        }
    }
}
```

The service's tests register a stubbed session on `Container.weatherSession`.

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

### Registrations

- ``DependencyInjection/Container/RESTService``
- ``DependencyInjection/Container/urlSession``
