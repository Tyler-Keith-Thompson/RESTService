import HTTPTypes
internal import RawStructuredFieldValues

/// The value of a `RateLimit-Policy` response header field
/// (draft-ietf-httpapi-ratelimit-headers-12 §2): the quota policies a server enforces, so a
/// client can pace its requests.
///
/// Read it from a response with ``HTTPTypes/HTTPResponse/rateLimitPolicy()``:
///
/// ```swift
/// let daily = try QuotaPolicy.Identifier("daily")
/// let policies = try response.rateLimitPolicy()?.policies ?? []
/// let dailyQuota = policies.first { $0.identifier == daily }?.quota
/// ```
///
/// The draft calls the field informative: "The details provided in the RateLimit-Policy header
/// field are informative and MAY be ignored" (§7). It is defined by an Internet-Draft, revision
/// 12, not yet an RFC; a later revision may change it.
///
/// Equality compares the policies in order.
public struct RateLimitPolicy: HTTPFieldValue {
    /// The quota policies, in the order they were written.
    public let policies: [QuotaPolicy]

    /// A `RateLimit-Policy` value of `policies`, sent in order.
    ///
    /// - Parameter policies: The policies. §2.1 says "Servers MUST NOT generate multiple items in
    ///   the same field whose policy identifiers are equivalent", which is up to the caller. An
    ///   empty list sends an empty field value, which RFC 9651 §3.1 treats as no field at all.
    public init(_ policies: [QuotaPolicy]) {
        self.policies = policies
    }
}

extension RateLimitPolicy {
    /// Parses a `RateLimit-Policy` field value: a Structured Fields List (RFC 9651 §3.1) whose
    /// members are Tokens or Strings naming a policy, each with parameters (§2.1).
    ///
    /// The List is read with RFC 9651 §4.2's algorithm, so spaces may lead and trail the value,
    /// spaces and tabs may surround each comma, and a field on more than one line, joined with a
    /// comma, reads as one list. An empty value is the empty list. Each item's parameters are read
    /// as §2.1 defines them:
    ///
    /// - `q`, the quota, is required, and must be a non-negative Integer.
    /// - `qu`, the quota unit, must be a String when present; without it the unit is
    ///   ``QuotaPolicy/QuotaUnit/requests``.
    /// - `w`, the window, must be a positive Integer when present.
    /// - `pk`, the partition key, must be a Byte Sequence when present. Its base64 may leave out
    ///   its `=` padding, as RFC 9651 §4.2.7 has a parser accept, but base64 that doesn't decode,
    ///   in any parameter, fails the whole value, as §4.2.7 fails the parse.
    /// - A parameter given twice reads as its last value (RFC 9651 §4.2.3.2).
    /// - Any other parameter is ignored: "Unknown parameters MUST be ignored by recipients."
    ///
    /// An item whose parameters break those rules is left out and the others kept, as §2.1 has a
    /// recipient "ignore the malformed list item". A value that isn't such a List at all throws.
    ///
    /// - Parameters:
    ///   - fieldValue: The field's value.
    ///   - context: Nothing; the field's text is all parsing needs.
    /// - Throws: ``MalformedRateLimit`` when `fieldValue` is not a Structured Fields List, a Byte
    ///   Sequence's base64 doesn't decode, or a member is an Inner List or an Item that is neither
    ///   a Token nor a String.
    /// - Complexity: O(*n*), where *n* is the length of `fieldValue` in UTF-8.
    public init(_ fieldValue: String, context: Void = ()) throws(MalformedRateLimit) {
        self.init(try [Item](rateLimitList: fieldValue).compactMap(QuotaPolicy.init))
    }

    /// The value as it is sent: the policies in order, separated by a comma and a space, each its
    /// identifier as a Token when it is one and a String otherwise, then `;q=`, and `;qu=`, `;w=`
    /// and `;pk=` when the policy has them, `qu` only for a unit other than `requests`.
    ///
    /// - Complexity: O(*n*), where *n* is the length of the result.
    public var fieldValue: String {
        policies.map(\.item).listFieldValue
    }

    /// `RateLimit-Policy`.
    public static var fieldName: HTTPField.Name {
        // "RateLimit-Policy" is a token, the only thing `init?(_:)` checks, so the force unwrap
        // can't fire.
        HTTPField.Name("RateLimit-Policy")!
    }
}
