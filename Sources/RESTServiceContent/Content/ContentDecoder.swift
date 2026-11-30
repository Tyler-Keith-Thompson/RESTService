import Afluent
import Foundation
import RESTService

// A refinement of Afluent's `TopLevelDecoder`, so a decoder that already decodes `Data`
// (JSONDecoder, a CBOR or YAML package's) conforms by saying which media types it reads, and its
// own `decode(_:from:)` reads the content. A decoder protocol of RESTService's own, with a decode requirement
// of its own, was rejected: it would repeat TopLevelDecoder. Named after Vapor's `ContentDecoder`,
// which also pairs a decoder with the content of an HTTP message. A predicate rather than a list
// of media types, as JSON's reads any `+json` subtype (RFC 6839 §3.1), which no list can name.
/// A format a response's content decodes from: a decoder of `Data`, and the media types it reads.
///
/// ``Afluent/AsynchronousUnitOfWork/decode(type:decoder:)`` reads a response with one, and so
/// does ``decode(_:from:)`` given a request's whole output: each asks ``canDecode(_:)`` about the
/// response's `Content-Type` before handing the body to the decoder's own `decode(_:from:)`. `JSONDecoder` conforms, reading `application/json` and every `+json` media
/// type. Another format conforms in its own module, with no change to RESTService:
///
/// ```swift
/// struct PropertyListContentDecoder: ContentDecoder {
///     func canDecode(_ mediaType: MediaType) -> Bool {
///         mediaType.type.lowercased() == "application" && mediaType.subtype.lowercased() == "x-plist"
///     }
///
///     func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
///         try PropertyListDecoder().decode(type, from: data)
///     }
/// }
/// ```
public protocol ContentDecoder: TopLevelDecoder, Sendable where Input == Data {
    /// Whether this decoder reads content labeled `mediaType`.
    ///
    /// Type, subtype and parameter names are case-insensitive (RFC 9110 §8.3.1), so compare them
    /// in one case.
    ///
    /// - Parameter mediaType: The response's `Content-Type`, or `application/octet-stream` when
    ///   it has none (RFC 9110 §8.3).
    /// - Returns: `true` when `decode(_:from:)` reads content of this media type.
    func canDecode(_ mediaType: MediaType) -> Bool
}

extension JSONDecoder: ContentDecoder {
    /// Whether `mediaType` is JSON: `application/json`, or any media type whose subtype has the
    /// `+json` suffix (RFC 6839 §3.1), in any case.
    ///
    /// Parameters are ignored, `charset` included: RFC 8259 §11 defines none and says adding one
    /// has no effect on compliant recipients, as JSON exchanged between systems is UTF-8 (§8.1).
    ///
    /// - Parameter mediaType: The response's `Content-Type`.
    /// - Returns: ``/RESTService/MediaType/isJSON``.
    /// - Complexity: O(*n*), where *n* is the length of the type and subtype.
    public func canDecode(_ mediaType: MediaType) -> Bool {
        mediaType.isJSON
    }
}
