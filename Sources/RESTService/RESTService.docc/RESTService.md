# ``RESTService``

An HTTP client for Swift that models the HTTP spec as types.

## Overview

RESTService is built on Apple's HTTP types for its vocabulary, Afluent for its units of work and
DependencyInjection for its default client.

```swift
import RESTService
```

Resolve the client from ``DependencyInjection/Container/RESTService`` and call
``RESTService/get(_:requestModifier:)``. The work it returns sends nothing until it is executed,
and every status comes back as a ``Response``. It throws only when no response arrives. The client sends
its requests over the session ``DependencyInjection/Container/urlSession`` resolves to.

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

### Registrations

- ``DependencyInjection/Container/RESTService``
- ``DependencyInjection/Container/urlSession``
