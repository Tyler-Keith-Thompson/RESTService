import Afluent
import Foundation
import RESTService

// A refinement of Afluent's `TopLevelEncoder`, for the reasons `ContentDecoder` refines
// `TopLevelDecoder`; named after Vapor's `ContentEncoder`. Not `Sendable`, unlike the decoder:
// a body is encoded as its work is made, so no work holds the encoder.
/// A format a request's content encodes to: an encoder to `Data`, and the media type it writes.
///
/// The methods that take an `Encodable` body, such as
/// ``RESTService/RESTService/post(_:body:encoder:requestModifier:)``, encode it with one and send
/// ``mediaType`` as the request's `Content-Type`. `JSONEncoder` conforms, writing
/// `application/json`. Another format conforms in its own module, as ``ContentDecoder`` shows.
public protocol ContentEncoder: TopLevelEncoder where Output == Data {
    /// The media type of the content `encode(_:)` writes, sent as the request's `Content-Type`.
    var mediaType: MediaType { get }
}

extension JSONEncoder: ContentEncoder {
    /// `application/json`, with no parameters, as RFC 8259 §11 registers it.
    public var mediaType: MediaType {
        .applicationJSON
    }
}
