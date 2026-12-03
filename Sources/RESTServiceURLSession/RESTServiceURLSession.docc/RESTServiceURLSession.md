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

``RESTService/RESTServiceConfiguration/init(baseURL:headerFields:userAgent:session:)`` resolves its
transport from ``DependencyInjection/Container/RESTServiceURLSessionTransport`` for the session,
which is `URLSession.shared` by default, so `RESTServiceConfiguration()` sends over the shared
session. It resolves the transport on its first request, in the container that was current when
the configuration was made, and keeps it for every later request. A service that keeps a
transport of its own resolves it from that factory and passes it as the configuration's
`transport`.

The session's configuration decides what a `URLSession` decides, such as timeouts, cookies and
caching, so each service can set up its own. The configuration's
``/RESTService/RESTServiceConfiguration/userAgent`` replaces the `User-Agent` a session adds to a
request without one; with a `userAgent` of `nil`, the session's own is sent. A `URLError`
reaches the caller as a ``/RESTService/TransportFailure`` inside
``/RESTService/RESTServiceError/transportFailed(_:request:)``.
<doc:SendingOverURLSession> covers caching, redirects and how tests stub the session.

On Apple platforms, `RESTServiceBackgroundSession` uploads and downloads files through a
background session, so the system carries them on while the app is suspended or terminated.
<doc:TransferringInTheBackground> covers making the session, the transfers that finish after a
relaunch, and the events the system wakes the app for.

## Topics

### Essentials

- <doc:SendingOverURLSession>
- <doc:TransferringInTheBackground>

### Registrations

- ``DependencyInjection/Container/RESTServiceURLSessionTransport``
- ``RESTService/RESTServiceConfiguration/init(baseURL:headerFields:userAgent:session:)``

