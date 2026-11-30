/// A `RateLimit` or `RateLimit-Policy` value that draft-ietf-httpapi-ratelimit-headers-12 does not
/// allow: a field value that is not a Structured Fields List of Tokens and Strings (RFC 9651
/// §3.1), a `RateLimit` item whose parameters break §3.1, or a part of either that can't be sent.
///
/// ``RateLimit/init(_:context:)``, ``RateLimitPolicy/init(_:context:)``,
/// ``ServiceLimit/init(policy:availableQuota:effectiveWindow:partitionKey:cost:)``,
/// ``QuotaPolicy/init(_:quota:quotaUnit:window:partitionKey:)``,
/// ``QuotaPolicy/Identifier/init(_:)`` and ``QuotaPolicy/QuotaUnit/init(_:)`` throw it.
public struct MalformedRateLimit: Error, Hashable, Sendable {
    /// Creates the error.
    public init() {}
}
