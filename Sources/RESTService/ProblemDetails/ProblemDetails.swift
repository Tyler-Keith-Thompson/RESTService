import Foundation
import HTTPTypes

/// A problem details object (RFC 9457): the JSON body, labeled `application/problem+json`, that an
/// HTTP API sends with an error status to say what went wrong.
///
/// Read one from the error a 4xx or 5xx throws with ``HTTPError/problemDetails(context:)``, or
/// from any response and its body with ``init(data:response:context:)``:
///
/// ```swift
/// do {
///     return try await client.post(url, body: payload).execute()
/// } catch let error as HTTPClientError {
///     guard let problem = try error.problemDetails(context: url) else { throw error }
///     if problem.type == outOfCredit {
///         let credit = try problem.extensions(as: OutOfCredit.self)
///         throw PurchaseFailure.outOfCredit(balance: credit.balance)
///     }
///     throw error
/// }
/// ```
///
/// The members RFC 9457 §3.1 defines are properties. A member whose JSON value isn't of the type
/// §3.1 gives it is ignored, as that section requires, so reading never fails over one. The
/// members a problem type adds (§3.2), such as the `balance` of RFC 9457's out-of-credit example,
/// are decoded into a type of the caller's with ``extensions(as:decoder:)``.
///
/// The JSON format alone is read; the XML format of RFC 9457 Appendix B
/// (`application/problem+xml`) is not.
///
/// Two values are equal when their members are and they were read from the same bytes, so values
/// whose extension members differ are not equal.
public struct ProblemDetails: Hashable, Sendable {
    /// The problem type's primary identifier (RFC 9457 §3.1.1), resolved against the URL the
    /// problem was read with.
    ///
    /// It is `about:blank`, the problem type with no meaning beyond the response's status
    /// (§4.2.1), when the member is absent, is not a string, or holds a string that is not a
    /// URI-reference (RFC 3986 §4.1) resolving to a URL with a scheme. A reference that gives an
    /// `http` or `https` URL a userinfo counts as not one, as RFC 9110 §4.2.4 has a recipient treat
    /// it as an error. RFC 9457 §3.1.1 advises against dereferencing it automatically.
    public let type: URL
    /// A short, human-readable summary of the problem type (RFC 9457 §3.1.3), or `nil` when the
    /// member is absent or not a string.
    public let title: String?
    /// The status code the origin server generated for this occurrence (RFC 9457 §3.1.2), or `nil`
    /// when the member is absent, is not a JSON number with a whole value, or is outside 100
    /// through 599, the status codes RFC 9110 §15 calls valid.
    ///
    /// The member is advisory. It may disagree with the response's status, as when an
    /// intermediary changed the status in transit, and RFC 9457 §5 gives neither precedence, so
    /// generic HTTP handling goes by the response's status.
    public let status: HTTPResponse.Status?
    /// A human-readable explanation of this occurrence of the problem (RFC 9457 §3.1.4), or `nil`
    /// when the member is absent or not a string. §3.1.4 advises against parsing it for
    /// information; extension members carry that.
    public let detail: String?
    /// The URL identifying this occurrence of the problem (RFC 9457 §3.1.5), resolved against the
    /// URL the problem was read with, or `nil` when the member is absent, is not a string, or holds
    /// a string that is not a URI-reference, as for ``type``.
    public let instance: URL?
    /// The JSON text the members were read from, which ``extensions(as:decoder:)`` decodes.
    let document: Data
}

extension ProblemDetails {
    /// Reads the problem details object in `data`, the body of `response`, resolving its
    /// references against `context`.
    ///
    /// The body is read only when `response`'s `Content-Type` is `application/problem+json`
    /// (RFC 9457 §3), its type and subtype compared case-insensitively and any parameters, such as
    /// `charset`, allowed (RFC 9110 §8.3.1). Any other media type, a malformed `Content-Type` and
    /// none at all give `nil`.
    ///
    /// The body is read with Foundation's `JSONDecoder`, with these consequences:
    ///
    /// - A name given more than once, which RFC 8259 §4 says should not happen and leaves
    ///   unpredictable, is read from its first member, ignored if that one has the wrong type.
    /// - As RFC 8259 §9 lets a parser, some texts that aren't JSON are also read, such as one with
    ///   a trailing comma or in UTF-16.
    /// - A member whose string holds a lone surrogate escape (`"\ud800"`) or bytes that aren't
    ///   UTF-8 can't be a Swift string, so it is ignored as a member of the wrong type would be.
    ///   An object with a name like that throws.
    ///
    /// - Parameters:
    ///   - data: The response's body.
    ///   - response: The response, whose `Content-Type` says whether the body is a problem details
    ///     object.
    ///   - context: The URL to resolve ``type`` and ``instance`` against, the document's base URI
    ///     (RFC 9457 §3.1.1, RFC 3986 §5.1): the request's target URL, or the URL a redirected
    ///     request ended at (RFC 3986 §5.1.3). The client's output doesn't carry that URL yet, so
    ///     pass the request's.
    /// - Returns: `nil` when `response` doesn't label its body `application/problem+json`.
    /// - Throws: ``MalformedProblemDetails`` when the body is labeled `application/problem+json`
    ///   but is not JSON, or its top-level value is not an object.
    /// - Complexity: O(*n*), where *n* is the length of `data`.
    public init?(data: Data, response: HTTPResponse, context: URL) throws(MalformedProblemDetails) {
        guard (try? response.headerFields.value(MediaType.self))?.isProblemJSON ?? false else { return nil }
        let members: Members
        do {
            members = try JSONDecoder().decode(Members.self, from: data)
        } catch {
            throw MalformedProblemDetails()
        }
        type = members.type.flatMap { URL(uriReference: $0, resolvedAgainst: context) } ?? .aboutBlank
        title = members.title
        status = members.status.flatMap { (100 ... 599).contains($0) ? HTTPResponse.Status(code: $0) : nil }
        detail = members.detail
        instance = members.instance.flatMap { URL(uriReference: $0, resolvedAgainst: context) }
        document = data
    }

    // Untyped, unlike the rest of the library: `Decodable` initializers throw any error, and a
    // caller needs the `DecodingError`'s coding path to know which member didn't decode, which a
    // payload-free error would lose.
    /// Decodes the problem details object into `extensionsType`, a type of the caller's holding
    /// the extension members its problem type defines (RFC 9457 §3.2).
    ///
    /// The whole object is decoded, so the type takes the members it names and leaves the rest,
    /// as §3.2 has a client ignore the extensions it doesn't recognize. It may name the standard
    /// members too, though they are decoded as its own properties say, without §3.1's rule that a
    /// member of the wrong type is ignored.
    ///
    /// RFC 9457's out-of-credit example adds a `balance` and a list of `accounts`:
    ///
    /// ```swift
    /// struct OutOfCredit: Decodable {
    ///     let balance: Int
    ///     let accounts: [String]
    /// }
    ///
    /// let credit = try problem.extensions(as: OutOfCredit.self)
    /// ```
    ///
    /// - Parameters:
    ///   - extensionsType: The type to decode.
    ///   - decoder: The decoder to decode with, configured as the problem type needs (its key and
    ///     date decoding strategies, say); a default `JSONDecoder` unless given.
    /// - Returns: The decoded value.
    /// - Throws: What `decoder` throws, a `DecodingError` when a member `extensionsType` requires
    ///   is missing or doesn't decode, or what `extensionsType`'s initializer throws.
    /// - Complexity: O(*n*), where *n* is the length of the body, plus what `extensionsType`'s
    ///   decoding costs.
    public func extensions<Extensions: Decodable>(as extensionsType: Extensions.Type, decoder: JSONDecoder = JSONDecoder()) throws -> Extensions {
        try decoder.decode(extensionsType, from: document)
    }
}

extension ProblemDetails {
    /// The members RFC 9457 §3.1 defines, each `nil` when it is absent or its JSON value is not of
    /// the type §3.1 gives it.
    private struct Members: Decodable {
        let type: String?
        let title: String?
        let status: Int?
        let detail: String?
        let instance: String?

        private enum CodingKeys: String, CodingKey {
            case type, title, status, detail, instance
        }

        // `try?` per member is RFC 9457 §3.1's rule: a member of the wrong type is ignored, and
        // processing goes on as if it were absent. The container itself is not optional, so a
        // top-level value that isn't an object throws. `Int` takes a JSON number with a whole
        // value however it is written (`404`, `404.0`, `4.04e2`) and refuses `true`, which
        // `JSONSerialization` would hand over as the number 1. `JSONSerialization` was rejected
        // for that, and because it keeps the last member of a repeated name on Linux and the
        // first on Apple platforms, where `JSONDecoder` keeps the first on both.
        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            type = try? container.decodeIfPresent(String.self, forKey: .type)
            title = try? container.decodeIfPresent(String.self, forKey: .title)
            status = try? container.decodeIfPresent(Int.self, forKey: .status)
            detail = try? container.decodeIfPresent(String.self, forKey: .detail)
            instance = try? container.decodeIfPresent(String.self, forKey: .instance)
        }
    }
}

extension MediaType {
    /// Whether the media type is `application/problem+json` (RFC 9457 §3), compared
    /// case-insensitively, whatever its parameters.
    fileprivate var isProblemJSON: Bool {
        type.asciiLowercased == "application" && subtype.asciiLowercased == "problem+json"
    }
}

extension URL {
    // A literal Foundation parses on every platform, so the force unwrap can't fire. The library
    // doesn't depend on swift-url-macro, which the tests use for `#URL`: it caps swift-syntax
    // below 603, and that cap would reach every adopter's graph for this one line.
    /// `about:blank`, the problem type a problem details object without a `type` has
    /// (RFC 9457 §3.1.1, §4.2.1).
    fileprivate static let aboutBlank = URL(string: "about:blank")!
}
