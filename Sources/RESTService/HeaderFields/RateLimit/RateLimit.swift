import HTTPTypes
internal import RawStructuredFieldValues

/// The value of a `RateLimit` response header field (draft-ietf-httpapi-ratelimit-headers-12 §3):
/// the quota a client has left under each of the server's quota policies, at the time the
/// response was generated.
///
/// Read it from a response with ``HTTPTypes/HTTPResponse/rateLimit()``:
///
/// ```swift
/// let serviceLimits = try response.rateLimit()?.serviceLimits ?? []
/// let exhausted = serviceLimits.filter { $0.availableQuota == 0 }
/// ```
///
/// The field is defined by an Internet-Draft, revision 12, not yet an RFC; a later revision may
/// change it.
///
/// Equality compares the service limits in order.
public struct RateLimit: HTTPFieldValue {
    /// The service limits, in the order they were written.
    public let serviceLimits: [ServiceLimit]

    /// A `RateLimit` value of `serviceLimits`, sent in order.
    ///
    /// - Parameter serviceLimits: The service limits. An empty list sends an empty field value,
    ///   which RFC 9651 §3.1 treats as no field at all.
    public init(_ serviceLimits: [ServiceLimit]) {
        self.serviceLimits = serviceLimits
    }
}

extension RateLimit {
    /// Parses a `RateLimit` field value: a Structured Fields List (RFC 9651 §3.1) whose members
    /// are Tokens or Strings naming a policy, each with parameters (§3.1).
    ///
    /// The List is read with RFC 9651 §4.2's algorithm, so spaces may lead and trail the value,
    /// spaces and tabs may surround each comma, and a field on more than one line, joined with a
    /// comma, reads as one list. An empty value is the empty list. Each item's parameters are read
    /// as §3.1 defines them:
    ///
    /// - `a`, the available quota, is required, and must be a non-negative Integer.
    /// - `w`, the effective window, and `c`, the cost, must be non-negative Integers when present.
    /// - `pk`, the partition key, must be a Byte Sequence when present. Its base64 may leave out
    ///   its `=` padding, as RFC 9651 §4.2.7 has a parser accept, but base64 that doesn't decode,
    ///   in any parameter, fails the whole value, as §4.2.7 fails the parse.
    /// - A parameter given twice reads as its last value (RFC 9651 §4.2.3.2).
    /// - Any other parameter is ignored: "Unknown parameters MUST be ignored by recipients."
    ///
    /// One malformed item makes the whole value malformed, as §7 says "Malformed RateLimit header
    /// fields MUST be ignored", so a caller ignores the field by ignoring the error (`try?`).
    ///
    /// - Parameters:
    ///   - fieldValue: The field's value.
    ///   - context: Nothing; the field's text is all parsing needs.
    /// - Throws: ``MalformedRateLimit`` when `fieldValue` is not a Structured Fields List, a member
    ///   is an Inner List or an Item that is neither a Token nor a String, or an item's parameters
    ///   break §3.1.
    /// - Complexity: O(*n*), where *n* is the length of `fieldValue` in UTF-8.
    public init(_ fieldValue: String, context: Void = ()) throws(MalformedRateLimit) {
        self.init(try [Item](rateLimitList: fieldValue).map { item throws(MalformedRateLimit) in try ServiceLimit(item) })
    }

    /// The value as it is sent: the service limits in order, separated by a comma and a space,
    /// each its policy as a Token when it is one and a String otherwise, then `;a=`, and `;w=`,
    /// `;pk=` and `;c=` when the limit has them.
    ///
    /// - Complexity: O(*n*), where *n* is the length of the result.
    public var fieldValue: String {
        serviceLimits.map(\.item).listFieldValue
    }

    /// `RateLimit`.
    public static var fieldName: HTTPField.Name {
        // "RateLimit" is a token, the only thing `init?(_:)` checks, so the force unwrap can't fire.
        HTTPField.Name("RateLimit")!
    }
}
