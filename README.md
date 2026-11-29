# RESTService

RESTService is an HTTP client for Swift that supports every HTTP method and models the HTTP spec as types: methods, status codes, headers and their typed values, such as the `Retry-After` header that comes with a rate-limited response. Requests are Afluent units of work, so retries, timeouts and other operators compose onto them. The client is a protocol that is trivial to mock, registered with DependencyInjection, and takes a supplied `URLSession`, so each service you build on it can carry its own configuration.

[Documentation](https://tyler-keith-thompson.github.io/RESTService/documentation/)

## Installation

RESTService requires Swift 6.4 and supports macOS 15, iOS 18, tvOS 18, watchOS 11 and visionOS 2
or later.

```swift
dependencies: [
    .package(url: "https://github.com/Tyler-Keith-Thompson/RESTService", from: "0.0.1"),
],
```

Then add the product to your target:

```swift
.target(name: "MyApp", dependencies: [
    .product(name: "RESTService", package: "RESTService"),
]),
```

## Usage

Every example here is a test in `Tests/RESTServiceTests`, so it cannot drift from the code.

Resolve the client from its factory, change the request if you need to, and execute the work:

```swift
import Foundation
import RESTService

func profile(at url: URL, token: String) async throws -> Response {
    try await Container.RESTService()
        .get(url) { $0.addingValue("Bearer \(token)", forHTTPHeaderField: .authorization) }
        .execute()
}
```

Nothing is sent until `execute()`, and every status, 404 and 500 included, comes back as a
`Response`. The work throws only when no response arrives: a `RESTServiceError` when the
request failed, the answer wasn't HTTP or the URL was unusable, `CancellationError` when it was
cancelled, or whatever your modifier threw. To send requests over a configured `URLSession`, build it
once and register it: `let session = URLSession(configuration: configuration)`, then
`Container.urlSession.register { session }`.

## Modules

| Module | Holds |
|---|---|
| `RESTService` | The HTTP client |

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
