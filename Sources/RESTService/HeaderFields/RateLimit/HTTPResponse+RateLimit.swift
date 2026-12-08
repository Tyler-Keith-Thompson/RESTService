import HTTPTypes
internal import Parsing

extension HTTPResponse {
    /// The response's `RateLimit` field, parsed, or `nil` when it has none.
    ///
    /// draft-ietf-httpapi-ratelimit-headers-12 §7 says "Malformed RateLimit header fields MUST be
    /// ignored", so a caller that acts on the field treats the error as no field: `try?
    /// response.rateLimit()`. §8.4 says the field "SHOULD be ignored on responses that come from
    /// cache", as its values may not be current. This method reads the field whatever the
    /// response's `Age` says, so a caller that acts on it checks `Age` too: a response with an
    /// `Age` greater than 0 came from a cache (RFC 9111 §5.1).
    ///
    /// - Returns: The service limits the server reports, or `nil` without the field.
    /// - Throws: ``MalformedRateLimit`` when the field is present but is not a `RateLimit` value.
    /// - Complexity: O(*n*) in the number of header fields, plus the length of the field's value.
    public func rateLimit() throws(MalformedRateLimit) -> RateLimit? {
        try headerFields.value(RateLimit.self)
    }

    /// The response's `RateLimit-Policy` field, parsed, or `nil` when it has none.
    ///
    /// An item whose parameters break draft-ietf-httpapi-ratelimit-headers-12 §2.1 is left out
    /// and the others kept, as ``RateLimitPolicy/init(_:context:)`` says.
    ///
    /// - Returns: The quota policies the server advertises, or `nil` without the field.
    /// - Throws: ``MalformedRateLimit`` when the field is present but is not a Structured Fields
    ///   List of Tokens and Strings.
    /// - Complexity: O(*n*) in the number of header fields, plus the length of the field's value.
    public func rateLimitPolicy() throws(MalformedRateLimit) -> RateLimitPolicy? {
        try headerFields.value(RateLimitPolicy.self)
    }
}

extension HTTPResponse {
    // Internal, for the operators that wait as a server asks; as with a malformed Retry-After, a field it
    // can't read is absent, as §7 requires of a malformed RateLimit field.
    //
    // Only a policy with no quota left forces a wait: §7 says "A client SHOULD NOT exceed the
    // available quota within the time expressed in the effective window parameter", and only an
    // available quota of 0 is exceeded by the next request. With several such policies, a request
    // before the longest of their windows ends would still exceed that policy's quota, so the
    // longest is the wait. A policy with quota left, or with none and no window, says nothing
    // about how long to wait.
    /// The wait the `RateLimit` field asks for: the longest effective window of a service limit
    /// with no available quota, at most 2^31 seconds, or `nil` when there is none, the field is
    /// absent or malformed, or the response came from a cache.
    var rateLimitDelay: Duration? {
        guard !isServedFromCache, let rateLimit = try? rateLimit() else { return nil }
        return rateLimit.serviceLimits.compactMap(\.spentWindow).max()
    }
}

extension ServiceLimit {
    // Internal, for the operators that wait as a server asks: `respondToRateLimiting` and
    // `pacingToRateLimit` read a spent policy's wait the same way.
    /// How long the policy's quota stays spent: its effective window, at most 2^31 seconds, when
    /// it has no available quota; `nil` when it has some, or has none and no window.
    var spentWindow: Duration? {
        guard availableQuota == 0 else { return nil }
        // The same bound as `RetryAfter.delay(after:)`, RFC 9111 §1.2.2's on delta-seconds, which
        // the effective window is "compatible with" (§3.1.2), so every wait fits the clocks a
        // client sleeps on.
        return effectiveWindow.map { min($0, .seconds(UInt64.maximumDeltaSeconds)) }
    }
}

extension HTTPResponse {
    // draft-ietf-httpapi-ratelimit-headers-12 §8.4: RateLimit fields "SHOULD be ignored on
    // responses that come from cache (i.e., those with a positive current_age; see Section 4.2.3
    // of [HTTP-CACHING])". The client keeps no cache of its own, so the response has no resident
    // time here and its current_age is what the caches before it reported: the Age field, RFC
    // 9111 §4.2.3's age_value, which is 0 when the field is absent.
    //
    // An Age field that doesn't read counts as from a cache. RFC 9111 §5.1 has a cache ignore an
    // invalid Age, but that rule is for computing freshness. For this question §5.1 also says "The
    // presence of an Age header field implies that the response was not generated or validated
    // by the origin server for this request", so the field being there is the evidence, and the
    // fallback's backoff is the cautious wait when its value can't be read.
    /// Whether the response came from a cache: it has an `Age` field (RFC 9111 §5.1) whose first
    /// member is greater than 0 or doesn't read as delta-seconds.
    var isServedFromCache: Bool {
        guard let fieldValue = headerFields[.age] else { return false }
        guard let age = try? AgeFirstMember().parse(fieldValue) else { return true }
        return age > 0
    }
}

/// Reads the first member of an `Age` field value, as RFC 9111 §5.1 has a recipient do with a
/// list-based value, and skips the rest.
private struct AgeFirstMember: Parser {
    var body: some Parser<Substring.UTF8View, UInt64> {
        // Age = delta-seconds (RFC 9111 §5.1). Whitespace around it is skipped, as a field value
        // excludes it (RFC 9110 §5.5) and a list allows it before a comma (§5.6.1). "a cache encountering a message with a list-based Age field value SHOULD use the first
        // member of the field value, discarding subsequent ones", so what follows the first comma
        // is skipped unread.
        OptionalWhitespace()
        DeltaSeconds()
        OptionalWhitespace()
        Skip {
            Optionally {
                ",".utf8
                Prefix { (_: UInt8) in true }
            }
        }
    }
}
