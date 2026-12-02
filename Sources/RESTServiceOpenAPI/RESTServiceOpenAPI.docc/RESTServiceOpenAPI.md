# ``RESTServiceOpenAPI``

Call a client that swift-openapi-generator generates as you call RESTService.

## Overview

RESTServiceOpenAPI sends the requests of a client that
[swift-openapi-generator](https://github.com/apple/swift-openapi-generator) generates through a
``/RESTService/RESTServiceConfiguration``, so they go over whichever transport the configuration
holds. It re-exports RESTService, so one import brings the client's vocabulary too.

```swift
import RESTServiceOpenAPI
```

Hand the generated client ``RESTService/RESTServiceConfiguration/openAPITransport``, call an
operation inside ``Afluent/DeferredTask/init(_:operation:)``, and chain RESTService's operators
onto the work as you would onto a request of its own:

```swift
let api = Client(serverURL: try Servers.Server1.url(), transport: configuration.openAPITransport)
let user = try await DeferredTask(api) { try await $0.getUser(path: .init(id: 42)) }
    .retryTransportFailures()
    .tryMap { try $0.ok.body.json }
    .execute()
```

Nothing is sent until the work is executed. A 4xx throws ``/RESTService/HTTPClientError`` and a
5xx ``/RESTService/HTTPServerError``, a request that gets no response throws
``/RESTService/RESTServiceError``, and cancelled work throws `CancellationError`. There is no
middleware: retries, waits and every other behavior compose onto the work.
<doc:UsingAnOpenAPIGeneratedClient> covers generating the client, error statuses, streamed
bodies and testing.

## Topics

### Essentials

- <doc:UsingAnOpenAPIGeneratedClient>

### Calling a generated client

- ``RESTService/RESTServiceConfiguration/openAPITransport``
- ``Afluent/DeferredTask/init(_:operation:)``
