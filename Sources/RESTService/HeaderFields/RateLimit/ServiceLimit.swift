import Foundation
internal import RawStructuredFieldValues

/// The current service limit under one quota policy, as a server reports it in its `RateLimit`
/// field (draft-ietf-httpapi-ratelimit-headers-12 §3.1): how much quota is left, and for how long
/// the client can use no more than that.
///
/// `"default";a=50;w=30` reports 50 units left under the policy `default` for the next 30
/// seconds. The draft's parameters each have a property:
///
/// - `a`, the available quota, is required: ``availableQuota``.
/// - `w`, the effective window in seconds: ``effectiveWindow``.
/// - `pk`, the partition key of the request: ``partitionKey``.
/// - `c`, what the request cost: ``cost``.
///
/// The values are hints, not promises. §3.1.1 says "Clients MUST NOT assume that a positive
/// available quota is a guarantee that further requests will be served", and §3.1.2 that "The
/// client MUST NOT assume that all its service limit will be fully restored after the time
/// indicated by the effective window parameter."
public struct ServiceLimit: Hashable, Sendable {
    /// The quota policy reported on, which a ``QuotaPolicy`` of `RateLimit-Policy` may describe.
    public let policy: QuotaPolicy.Identifier
    /// The quota left under the policy, in its quota units.
    public let availableQuota: UInt64
    /// The time within which the client can use no more than ``availableQuota``, a whole number
    /// of seconds counted from when the response was generated, or `nil` when the server didn't
    /// say.
    public let effectiveWindow: Duration?
    /// The partition key of the request, opaque unless a `RateLimit-Partition` field says how it
    /// is built (§4.2), or `nil` when the server sent none.
    public let partitionKey: Data?
    /// What the request cost, in the policy's quota units, or `nil` when the server didn't say.
    public let cost: UInt64?

    /// A service limit as a server sends it.
    ///
    /// - Parameters:
    ///   - policy: The quota policy reported on.
    ///   - availableQuota: The quota left, at most 999,999,999,999,999, the largest Structured
    ///     Fields Integer (RFC 9651 §3.3.1).
    ///   - effectiveWindow: The time within which the client can use no more than
    ///     `availableQuota`, if any: a whole number of seconds from zero through
    ///     999,999,999,999,999, as §3.1.2 has it be "a non-negative Integer compatible with the
    ///     delay-seconds rule".
    ///   - partitionKey: The partition key of the request, if any.
    ///   - cost: What the request cost, if known, at most 999,999,999,999,999.
    /// - Throws: ``MalformedRateLimit`` when `availableQuota`, `effectiveWindow` or `cost` is out
    ///   of its range, or `effectiveWindow` has a fraction of a second.
    public init(policy: QuotaPolicy.Identifier, availableQuota: UInt64, effectiveWindow: Duration? = nil, partitionKey: Data? = nil, cost: UInt64? = nil) throws(MalformedRateLimit) {
        guard availableQuota <= .maximumStructuredFieldInteger,
              effectiveWindow.map({ $0.structuredFieldSeconds != nil }) ?? true,
              (cost ?? 0) <= .maximumStructuredFieldInteger else { throw MalformedRateLimit() }
        self.policy = policy
        self.availableQuota = availableQuota
        self.effectiveWindow = effectiveWindow
        self.partitionKey = partitionKey
        self.cost = cost
    }
}

extension ServiceLimit {
    /// The service limit `item` reports.
    ///
    /// - Throws: ``MalformedRateLimit`` when a parameter breaks §3.1: no `a`, an `a`, `w` or `c`
    ///   that isn't a non-negative Integer, or a `pk` that isn't a Byte Sequence that decodes.
    ///   Other parameters are ignored, as §3.1 has recipients do.
    init(_ item: Item) throws(MalformedRateLimit) {
        guard let policy = item.policyIdentifier,
              let availableQuota = item[parameter: "a"]?.nonNegativeInteger else { throw MalformedRateLimit() }
        var effectiveWindow: Duration?
        if let seconds = item[parameter: "w"] {
            guard let seconds = seconds.nonNegativeInteger else { throw MalformedRateLimit() }
            effectiveWindow = .seconds(seconds)
        }
        var partitionKey: Data?
        if let key = item[parameter: "pk"] {
            guard let bytes = key.byteSequence else { throw MalformedRateLimit() }
            partitionKey = bytes
        }
        var cost: UInt64?
        if let units = item[parameter: "c"] {
            guard let units = units.nonNegativeInteger else { throw MalformedRateLimit() }
            cost = units
        }
        self.policy = policy
        self.availableQuota = availableQuota
        self.effectiveWindow = effectiveWindow
        self.partitionKey = partitionKey
        self.cost = cost
    }

    /// The service limit as a List member: its policy, then `a`, `w`, `pk` and `c`, each only when
    /// the limit has it.
    var item: Item {
        Item(policyIdentifier: policy, parameters: [
            "a": RFC9651BareItem(checkedInteger: availableQuota),
            // The initializers allow only whole seconds within the Integer range.
            "w": effectiveWindow?.structuredFieldSeconds.map(RFC9651BareItem.init(checkedInteger:)),
            "pk": partitionKey.map(RFC9651BareItem.init(byteSequence:)),
            "c": cost.map(RFC9651BareItem.init(checkedInteger:)),
        ])
    }
}
