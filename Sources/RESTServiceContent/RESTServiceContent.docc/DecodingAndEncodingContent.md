# Decoding and encoding content

Decode a response's content into your own types once its `Content-Type` says it's a format you
read, encode a request's body, and add formats of your own.

## Overview

A request gives the response's body as `Data`.
``Afluent/AsynchronousUnitOfWork/decode(type:decoder:)`` turns that into a `Decodable` value, and
it checks the response first. It needs content, and the content's `Content-Type` has to be a
media type the decoder reads. The methods that take a body also take an `Encodable` value with an
encoder, and send the encoder's media type as the request's `Content-Type`. JSON ships with the
package: `JSONDecoder` conforms to ``ContentDecoder`` and `JSONEncoder` to ``ContentEncoder``. For
another format, conform a type of your own to them.

### Decoding a response

Apply `decode` to a request's work, with the type to decode and the decoder. `JSONDecoder` reads
`application/json` and any media type with the `+json` suffix (RFC 6839 §3.1), such as
`application/problem+json` or `application/vnd.github+json`. Type and subtype match in any case
(RFC 9110 §8.3.1), and a `charset` parameter changes nothing, as RFC 8259 §8.1 has JSON travel in
UTF-8. A decoder you've configured, with a key or date decoding strategy, say, decodes as
configured.

```swift
/// A user, as the API describes one.
struct User: Codable, Equatable, Sendable {
    let id: Int
    let name: String
}

/// The user at `url`.
func user(at url: URL, from client: any RESTService) async throws -> User {
    try await client.get(url)
        .decode(type: User.self, decoder: JSONDecoder())
        .execute()
}
```

Only an answer reaches the decoder. A 4xx or 5xx throws ``/RESTService/HTTPClientError`` or
``/RESTService/HTTPServerError`` first, and a transport failure throws
``/RESTService/RESTServiceError``, each unchanged.

### When the content isn't decoded

``ContentDecodingError`` says why a response gave no value. The checks run in order, and the
first that fails throws:

- ``ContentDecodingError/noContent``: the status is 1xx, 204 No Content or 304 Not Modified,
  which RFC 9110 §6.4.1 says never include content, or 205 Reset Content, which a server must not
  send content in (§15.3.6), or the content is zero-length, as a HEAD response's is.
- ``ContentDecodingError/malformedContentType``: the `Content-Type` isn't a media type, or it came
  on more than one line.
- ``ContentDecodingError/unsupportedMediaType(_:)``: the decoder doesn't read the media type the
  response is labeled with, which the case carries. A response with no `Content-Type` reads as
  ``/RESTService/MediaType/applicationOctetStream``, as RFC 9110 §8.3 lets a recipient assume. It's never
  sniffed, as §8.3 warns that guessing a type from the bytes can draw the wrong conclusion.
- ``ContentDecodingError/decodingFailed(_:)``: the decoder threw, and the case carries what it
  threw. For `JSONDecoder` that's a `DecodingError`, whose context holds the coding path to the
  member that didn't decode.

```swift
/// Why a user couldn't be read.
struct UnreadableUser: Error {
    let reason: DecodingError
}

/// The user at `url`, or `nil` when the server answers with no content.
func userIfAny(at url: URL, from client: any RESTService) async throws -> User? {
    do {
        return try await client.get(url)
            .decode(type: User.self, decoder: JSONDecoder())
            .execute()
    } catch ContentDecodingError.noContent {
        return nil
    } catch ContentDecodingError.decodingFailed(let error as DecodingError) {
        throw UnreadableUser(reason: error)
    }
}
```

The operator can't set the request's `Accept` field, as it runs after the request is built. A
service that wants to ask for JSON sets `Accept` once, in its configuration's
``/RESTService/RESTServiceConfiguration/headerFields``.

Afluent's `retry` retries every error but cancellation, a ``ContentDecodingError`` included. Put
`retry` before `decode`, or limit it to the errors worth sending again with `retry(_:on:)`, or a
200 labeled `text/html` is fetched again for nothing.

### Decoding outputs in a map

Where outputs arrive one at a time, as ``/RESTService/Pages`` gives one per page,
``ContentDecoder/decode(_:from:)`` decodes each in a `map`. It takes a request's whole output,
runs the same checks as the operator and throws the same ``ContentDecodingError``:

```swift
/// Every user the API lists at `url`, a page at a time.
func users(at url: URL, from client: any RESTService) -> any AsyncSequence<[User], any Error> {
    Pages(startingAt: url) { page in client.get(page) }
        .map { try JSONDecoder().decode([User].self, from: $0) }
}
```

Afluent's own decode, as in `.map(\.data).decode(type:decoder:)`, reads the bytes alone. It skips
the `Content-Type` check, so an HTML error page reaches the decoder, and it throws the decoder's
error unwrapped.

### Encoding a request's body

``RESTService/RESTService/post(_:body:encoder:requestModifier:)``, its `put` and `patch` twins and
``RESTService/RESTService/request(_:method:body:encoder:requestModifier:)`` take an `Encodable` body and the
encoder to encode it with. The encoder's ``ContentEncoder/mediaType`` becomes the request's
`Content-Type`, `application/json` for `JSONEncoder`, and replaces a default field of that
name. It's set before the request modifier runs, so a modifier sees it and can change it. The body is encoded
once, when the work is made, so every execution sends the same bytes. A value that doesn't encode
throws the encoder's error when the work runs, and nothing is sent. A `Data` body passed without
an encoder goes out as it is.

```swift
/// Creates `user` at `url`, giving the user the server stored.
func create(_ user: User, at url: URL, with client: any RESTService) async throws -> User {
    try await client.post(url, body: user, encoder: JSONEncoder())
        .decode(type: User.self, decoder: JSONDecoder())
        .execute()
}
```

### Adding a format

``ContentDecoder`` refines Afluent's `TopLevelDecoder` for `Data`, adding
``ContentDecoder/canDecode(_:)``, which says whether the decoder reads a media type.
``ContentEncoder`` refines Afluent's `TopLevelEncoder` for `Data`, adding the media type it writes.
A format conforms in your own module, with no change to RESTService. One type can be both.
This one reads and writes property lists with Foundation's coders, under `application/x-plist`:

```swift
/// Property lists, labeled `application/x-plist`, read and written by Foundation's coders.
struct PropertyListContent: ContentDecoder, ContentEncoder {
    // A literal that follows the media type grammar, so the force try can't fire.
    let mediaType = try! MediaType(type: "application", subtype: "x-plist")

    func canDecode(_ mediaType: MediaType) -> Bool {
        mediaType.type.lowercased() == "application" && mediaType.subtype.lowercased() == "x-plist"
    }

    func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        try PropertyListDecoder().decode(type, from: data)
    }

    func encode<T: Encodable>(_ value: T) throws -> Data {
        try PropertyListEncoder().encode(value)
    }
}
```

It takes the place of the JSON coders wherever they go:

```swift
/// An app's settings, kept as a property list.
struct Settings: Codable, Equatable, Sendable {
    let theme: String
}

/// Replaces the settings at `url` with `settings`, giving the settings the server stored.
func update(_ settings: Settings, at url: URL, with client: any RESTService) async throws -> Settings {
    try await client.put(url, body: settings, encoder: PropertyListContent())
        .decode(type: Settings.self, decoder: PropertyListContent())
        .execute()
}
```

A decoder is `Sendable`, because the work holds it until it runs. A decoder from another package
that already has `decode(_:from:)` for `Data` conforms with `canDecode(_:)` alone. One whose
`decode` takes other arguments, or isn't `Sendable`, goes inside a small type like the one above.
