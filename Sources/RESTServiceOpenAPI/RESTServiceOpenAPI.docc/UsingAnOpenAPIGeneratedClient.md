# Using an OpenAPI-generated client

Send a generated client's requests through a RESTService configuration, and compose its calls
with RESTService's operators.

## Overview

swift-openapi-generator turns an OpenAPI document into a `Client` with a method for each
operation, typed inputs and outputs, and a transport underneath. RESTServiceOpenAPI supplies that
transport from a ``/RESTService/RESTServiceConfiguration``, and makes each call a unit of work
that throws what RESTService's own requests throw.

### Generating the client

Add the generator's build plugin to the target that holds the OpenAPI document and its
`openapi-generator-config.yaml`, with RESTServiceOpenAPI, the transport you send with and
swift-openapi-runtime, which the generated code imports:

```swift
.target(
    name: "UsersAPI",
    dependencies: [
        .product(name: "RESTServiceOpenAPI", package: "RESTService"),
        .product(name: "RESTServiceURLSession", package: "RESTService"),
        .product(name: "OpenAPIRuntime", package: "swift-openapi-runtime"),
    ],
    plugins: [.plugin(name: "OpenAPIGenerator", package: "swift-openapi-generator")]
),
```

The examples below use a document with three operations: `getUser`, a GET of
`/users/{id}` answered with a JSON `User`; `uploadFile`, a POST of `/files` that streams its body;
and `downloadFile`, a GET of `/files/{name}` whose body streams back.

### Calling an operation

Make the generated client with the configuration's
``RESTService/RESTServiceConfiguration/openAPITransport`` and the server URL it sends to. Then
call an operation inside ``Afluent/DeferredTask/init(_:operation:)``, which hands the closure the
client, and compose the work as you would a request of RESTService's own:

```swift
func user(id: Int, configuration: RESTServiceConfiguration) async throws -> Components.Schemas.User {
    let api = Client(serverURL: try Servers.Server1.url(), transport: configuration.openAPITransport)
    return try await DeferredTask(api) { try await $0.getUser(path: .init(id: id)) }
        .respondToRateLimiting(fallback: {
            ExponentialBackoffStrategy(initialDelay: .milliseconds(800), maxDelay: .seconds(60), jitter: .full())
        })
        .retryTransportFailures()
        .tryMap { try $0.ok.body.json }
        .execute()
}
```

Nothing is sent until `execute()`, and each execution calls the operation again, so a retry sends
a request the generated client builds afresh. Each request goes out as a streamed request of the
``/RESTService/RESTService`` client that `Container.RESTService` resolves for the configuration.
So the configuration's header fields go with it under the client's rules: only to the base URL's
origin, and never with a TRACE. A field the operation sets, such as its `Accept`, replaces a default of
the same name. The operation's path is appended to the server URL, as OpenAPI 3.1 has it, rather
than resolved against it, so `https://api.example.com/v1` and `/users/42` make
`https://api.example.com/v1/users/42`. A relative server URL resolves against the configuration's
base URL.

The generated client's `middlewares` stay empty. RESTServiceOpenAPI has no middleware, because
retries, waits, a fresh token and logging all compose onto the work as operators.

### Handling error statuses

A 4xx throws ``/RESTService/HTTPClientError`` and a 5xx ``/RESTService/HTTPServerError``, each
carrying the request sent, the response and its body's first 1 MiB, as RESTService's own requests
do. That holds for a status the document describes too, so an operation's output only ever holds
a 1xx, 2xx or 3xx response. Catch the status as you would for any request:

```swift
func userIfExists(id: Int, api: Client) async throws -> Components.Schemas.User? {
    do {
        return try await DeferredTask(api) { try await $0.getUser(path: .init(id: id)).ok.body.json }
            .execute()
    } catch HTTPClientError.notFound {
        return nil
    }
}
```

When no response arrives, the work throws ``/RESTService/RESTServiceError``, such as
``/RESTService/RESTServiceError/transportFailed(_:request:)``, and cancelled work throws
`CancellationError`. The generated client wraps every error in its `ClientError`; the unit of work
unwraps these. Any other error stays a `ClientError`: a body that doesn't decode as the
operation's type, a content type the operation doesn't describe, or an error a streamed request
body throws.

### Streaming bodies

A request body the operation takes as an `HTTPBody` is sent as it is read. A response body the
operation returns as an `HTTPBody` arrives as you read it, after the work has returned its output,
and reading it to the end or releasing it ends the transfer:

```swift
func byteCount(ofFile name: String, api: Client) async throws -> Int {
    let body = try await DeferredTask(api) { try await $0.downloadFile(path: .init(name: name)).ok.body.binary }
        .execute()
    var count = 0
    for try await chunk in body {
        count += chunk.count
    }
    return count
}
```

```swift
func upload(_ chunks: AsyncStream<ArraySlice<UInt8>>, api: Client) async throws -> String {
    try await DeferredTask(api) {
        try await $0.uploadFile(body: .binary(HTTPBody(chunks, length: .unknown))).created.headers.location
    }
    .execute()
}
```

A retry, such as one `retryTransportFailures` makes, calls the operation again, and the generated
client builds its request again from what the closure gives it. To retry an upload, build its
body inside the closure from bytes, such as `HTTPBody(data)`, or from a sequence that can be read
again. A one-shot sequence such as an `AsyncStream` is read once: a retry sends what's left of
it, which is nothing, and the transport can't tell. An `HTTPBody` that can be iterated only once,
made outside the closure, fails the retry instead: the generated client throws its `ClientError`
around the error `HTTPBody` throws for a second iteration. [Streaming bodies](https://tyler-keith-thompson.github.io/RESTService/documentation/restservice/streamingbodies) covers
cancellation and what each transport streams.

### Testing

Test code that calls the generated client the way you test code that uses RESTService: inside
`withTestContainer`, put a `MockRESTServiceTransport` in the configuration, resolve the real
client with `useProduction()`, and register the logger and the clock the operators wait on:

```swift
@Test("A user's JSON decodes into a User")
func userDecodes() async throws {
    try await withTestContainer {
        let expected = Components.Schemas.User(id: 42, name: "Ada")
        let transport = MockRESTServiceTransport()
        given(transport)
            .stream(.any, body: .any)
            .willReturn(RESTServiceStreamedResponse(
                response: HTTPResponse(status: .ok, headerFields: [.contentType: "application/json"]),
                body: HTTPBody(#"{"id":42,"name":"Ada"}"#),
                url: #URL("https://api.example.com/v1/users/42")
            ))
        Container.RESTService.useProduction()
        Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
        Container.RESTServiceClock.register { AnyClock(ImmediateClock()) }

        let actual = try await user(id: 42, configuration: RESTServiceConfiguration(transport: transport))

        #expect(actual == expected)
    }
}
```

[Testing code that uses the client](https://tyler-keith-thompson.github.io/RESTService/documentation/restservice/testingcodethatusestheclient) covers the factories a test registers and how to
drive the clock.
