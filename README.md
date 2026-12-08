# RESTService

RESTService is an HTTP client for Swift that supports every HTTP method and models the HTTP spec as types: methods, status codes, headers and their typed values, such as the `Retry-After` header that comes with a rate-limited response. Requests are Afluent units of work, so retries, timeouts and other operators compose onto them. The client is a protocol that is trivial to mock, registered with DependencyInjection, and sends through a transport you supply, such as a `URLSession` of your own, so each service you build on it can carry its own configuration.

[Documentation](https://tyler-keith-thompson.github.io/RESTService/documentation/)

Guides: [Choosing a transport](https://tyler-keith-thompson.github.io/RESTService/documentation/restservice/choosingatransport),
[Building a service with its own configuration](https://tyler-keith-thompson.github.io/RESTService/documentation/restservice/buildingaservice),
[Sending over a URLSession](https://tyler-keith-thompson.github.io/RESTService/documentation/restserviceurlsession/sendingoverurlsession),
[Sending over AsyncHTTPClient](https://tyler-keith-thompson.github.io/RESTService/documentation/restserviceasynchttpclient/sendingoverasynchttpclient),
[Decoding and encoding content](https://tyler-keith-thompson.github.io/RESTService/documentation/restservicecontent/decodingandencodingcontent),
[Testing code that uses the client](https://tyler-keith-thompson.github.io/RESTService/documentation/restservice/testingcodethatusestheclient),
[Streaming bodies](https://tyler-keith-thompson.github.io/RESTService/documentation/restservice/streamingbodies),
[Receiving server-sent events](https://tyler-keith-thompson.github.io/RESTService/documentation/restservice/serversentevents),
[Uploading and downloading files](https://tyler-keith-thompson.github.io/RESTService/documentation/restservice/transferringfiles),
[Transferring files in the background](https://tyler-keith-thompson.github.io/RESTService/documentation/restserviceurlsession/transferringinthebackground),
[Using an OpenAPI-generated client](https://tyler-keith-thompson.github.io/RESTService/documentation/restserviceopenapi/usinganopenapigeneratedclient),
[Handling rate limits](https://tyler-keith-thompson.github.io/RESTService/documentation/restservice/handlingratelimits)
and [Retrying transport failures](https://tyler-keith-thompson.github.io/RESTService/documentation/restservice/retryingtransportfailures).

## Installation

RESTService requires Swift 6.4 and supports macOS 15, iOS 18, tvOS 18, watchOS 11 and visionOS 2
or later, and Linux. The `RESTService` and `RESTServiceContent` products also build for Android
and Windows. WASI isn't supported: swift-http-structured-headers, which parses the structured
fields, doesn't compile for it.

```swift
dependencies: [
    .package(url: "https://github.com/Tyler-Keith-Thompson/RESTService", from: "0.0.1"),
],
```

Then add the transport you send with to your target. Each brings the client with it. In an app,
`RESTServiceURLSession` sends over a `URLSession`:

```swift
.target(name: "MyApp", dependencies: [
    .product(name: "RESTServiceURLSession", package: "RESTService"),
]),
```

On a server, or in other code on SwiftNIO, `RESTServiceAsyncHTTPClient` sends over an
AsyncHTTPClient `HTTPClient`:

```swift
.target(name: "MyServer", dependencies: [
    .product(name: "RESTServiceAsyncHTTPClient", package: "RESTService"),
]),
```

[Choosing a transport](https://tyler-keith-thompson.github.io/RESTService/documentation/restservice/choosingatransport)
says which suits your code and how to configure and mock each.

## Usage

Every example here is a test in `Tests/RESTServiceTests`, so it cannot drift from the code.

Resolve a client from its factory with the configuration it sends its requests with, change the
request if you need to, and execute the work:

```swift
import Foundation
import RESTServiceURLSession

func profile(at url: URL, token: String, configuration: RESTServiceConfiguration) async throws -> Data {
    let output = try await Container.RESTService(configuration)
        .get(url) {
            var request = $0
            request.headerFields.setValue(Authorization(try .bearer(token)))
            return request
        }
        .execute()
    return output.data
}
```

Nothing is sent until `execute()`. A 1xx, 2xx or 3xx status comes back as the body, its
`HTTPResponse` and the URL it came from after any redirects; a 4xx throws `HTTPClientError` and a
5xx `HTTPServerError`, each carrying the request, the response, its body and that URL, so
`catch HTTPClientError.notFound` handles a 404. These errors, and the typed values a caller reads
from them (`RetryAfter`, `WWWAuthenticate`, `Allow`, `ContentRange`), come from
[HTTPErrors](https://github.com/Tyler-Keith-Thompson/HTTPErrors), which `RESTService` re-exports.
The work also throws a `RESTServiceError` when the
request failed, the answer wasn't HTTP or the URL was unusable, `CancellationError` when it was
cancelled, or whatever your modifier threw. A `RESTServiceConfiguration` holds a base URL for
relative URLs, default header fields and the transport that sends requests.
`RESTServiceURLSession` re-exports the client and adds `RESTServiceConfiguration(session:)`, so
`RESTServiceConfiguration()` has none of the first two and sends over `URLSession.shared`. Each
client keeps the configuration it was built with.

## Modules

| Module | Holds |
|---|---|
| `RESTService` | The HTTP client and the transport protocol it sends through |
| `RESTServiceURLSession` | The transport that sends over a `URLSession`, and background uploads and downloads, re-exporting `RESTService` (its own product) |
| `RESTServiceAsyncHTTPClient` | The transport that sends over an AsyncHTTPClient `HTTPClient`, re-exporting `RESTService` (its own product, so only code that imports it builds SwiftNIO) |
| `RESTServiceOpenAPI` | A transport for a client swift-openapi-generator generates, sending through a configuration, and calls to it as units of work that throw the client's errors, re-exporting `RESTService` (its own product) |
| `RESTServiceContent` | Response content decoded into `Decodable` values and `Encodable` request bodies, by media type (its own product) |
| `URLMacro` | `#URL("…")`, a URL literal checked when the code compiles (its own product, so only code that imports it builds swift-syntax) |

## Development

Bazel is the development build; SwiftPM is the published package. Both are generated from
`scripts/modules.py`.

| Command | Does |
|---|---|
| `just test` | Build and run every test |
| `just verify` | The tests under Bazel and under SwiftPM |
| `just modules` | Regenerate `Package.swift` and every `BUILD.bazel` |
| `just docs` | The DocC site into `.build/docs` |
| `just generate` | An Xcode project from the Bazel graph, in `xcode/` |

`AGENTS.md` describes the layout, the workflow and the house rules; `docs/agents/` holds its
step-by-step how-tos.

## License

Apache 2.0. See `LICENSE`.
