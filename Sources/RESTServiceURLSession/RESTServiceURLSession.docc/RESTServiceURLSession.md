# ``RESTServiceURLSession``

Send a client's requests over a `URLSession`.

## Overview

RESTServiceURLSession is the transport that sends ``/RESTService``'s requests over a `URLSession`,
as a product of its own. It re-exports RESTService, so one import brings the client too.

```swift
import RESTServiceURLSession
```

Build a configuration over a session, and resolve a client with it:

```swift
let configuration = RESTServiceConfiguration(
    baseURL: URL(string: "https://api.example.com/v1/"),
    headerFields: [.accept: "application/json"],
    session: session
)
let client = Container.RESTService(configuration)
```

``RESTService/RESTServiceConfiguration/init(baseURL:headerFields:session:)`` resolves its
transport from ``DependencyInjection/Container/RESTServiceURLSessionTransport`` for the session,
which is `URLSession.shared` by default, so `RESTServiceConfiguration()` sends over the shared
session. A service that keeps a transport of its own resolves it from that factory and passes it
as the configuration's `transport`.

The session's configuration decides what a `URLSession` decides, such as timeouts, cookies and
caching, so each service can set up its own. A `URLError` reaches the caller as a
``/RESTService/TransportFailure`` inside ``/RESTService/RESTServiceError/transportFailed(_:request:)``.
<doc:SendingOverURLSession> covers caching, redirects and how tests stub the session.

## Topics

### Essentials

- <doc:SendingOverURLSession>

### Registrations

- ``DependencyInjection/Container/RESTServiceURLSessionTransport``
- ``RESTService/RESTServiceConfiguration/init(baseURL:headerFields:session:)``
