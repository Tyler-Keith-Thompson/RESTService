import Foundation
import RESTService

// Here rather than beside ProblemDetails, as it decodes a caller's `Decodable` type, which is
// body decoding; the core module reads the standard members alone. It reads the problem's
// `document`, a `package` property, as only a module of this package can.
extension ProblemDetails {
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
