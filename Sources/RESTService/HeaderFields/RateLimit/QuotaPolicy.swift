import Foundation
internal import RawStructuredFieldValues

/// A quota policy a server advertises in its `RateLimit-Policy` field
/// (draft-ietf-httpapi-ratelimit-headers-12 §2.1): how much a client may consume, in what unit,
/// over what window.
///
/// `burst;q=100;w=60` is the policy `burst`, a quota of 100 requests every 60 seconds. The draft's
/// parameters each have a property:
///
/// - `q`, the quota, is required: ``quota``.
/// - `qu`, the quota unit, defaults to `requests`: ``quotaUnit``.
/// - `w`, the time window in seconds: ``window``.
/// - `pk`, the partition key the quota is allocated for: ``partitionKey``.
public struct QuotaPolicy: Hashable, Sendable {
    /// The policy's name, which a ``ServiceLimit`` names to report on it.
    public let identifier: Identifier
    /// The quota allocated by the policy, in ``quotaUnit``s.
    public let quota: UInt64
    /// What ``quota`` counts.
    public let quotaUnit: QuotaUnit
    /// The time window the quota applies to, a whole number of seconds, or `nil` when the server
    /// didn't say.
    public let window: Duration?
    /// The partition key the quota is allocated for, opaque unless a `RateLimit-Partition` field
    /// says how it is built (§4.2), or `nil` when the server sent none.
    public let partitionKey: Data?

    /// A policy as a server sends it.
    ///
    /// - Parameters:
    ///   - identifier: The policy's name.
    ///   - quota: The quota allocated by the policy, at most 999,999,999,999,999, the largest
    ///     Structured Fields Integer (RFC 9651 §3.3.1).
    ///   - quotaUnit: What `quota` counts; ``QuotaUnit/requests`` by default.
    ///   - window: The time window the quota applies to, if any: a whole number of seconds, at
    ///     least 1, as §2.1.3 has it be "a non-negative, non-zero, Integer value expressing an
    ///     interval in seconds", and at most 999,999,999,999,999 seconds.
    ///   - partitionKey: The partition key the quota is allocated for, if any.
    /// - Throws: ``MalformedRateLimit`` when `quota` or `window` is out of its range, or `window`
    ///   has a fraction of a second.
    public init(_ identifier: Identifier, quota: UInt64, quotaUnit: QuotaUnit = .requests, window: Duration? = nil, partitionKey: Data? = nil) throws(MalformedRateLimit) {
        guard quota <= .maximumStructuredFieldInteger,
              window.map({ ($0.structuredFieldSeconds ?? 0) > 0 }) ?? true else { throw MalformedRateLimit() }
        self.identifier = identifier
        self.quota = quota
        self.quotaUnit = quotaUnit
        self.window = window
        self.partitionKey = partitionKey
    }
}

extension QuotaPolicy {
    /// The policy `item` describes, or `nil` when a parameter breaks §2.1: no `q`, a `q` that
    /// isn't a non-negative Integer, a `qu` that isn't a String, a `w` that isn't a positive
    /// Integer, or a `pk` that isn't a Byte Sequence. Other parameters are ignored.
    init?(_ item: Item) {
        guard let identifier = item.policyIdentifier,
              let quota = item[parameter: "q"]?.nonNegativeInteger else { return nil }
        var quotaUnit = QuotaUnit.requests
        if let unit = item[parameter: "qu"] {
            guard case .string(let name) = unit else { return nil }
            // A String holds printable ASCII alone (RFC 9651 §3.3.3).
            quotaUnit = QuotaUnit(uncheckedName: name)
        }
        var window: Duration?
        if let seconds = item[parameter: "w"] {
            guard let seconds = seconds.nonNegativeInteger, seconds > 0 else { return nil }
            window = .seconds(seconds)
        }
        var partitionKey: Data?
        if let key = item[parameter: "pk"] {
            guard let bytes = key.byteSequence else { return nil }
            partitionKey = bytes
        }
        self.identifier = identifier
        self.quota = quota
        self.quotaUnit = quotaUnit
        self.window = window
        self.partitionKey = partitionKey
    }

    /// The policy as a List member: its identifier, then `q`, `qu` unless the unit is
    /// ``QuotaUnit/requests``, `w` and `pk`, each only when the policy has it.
    var item: Item {
        Item(policyIdentifier: identifier, parameters: [
            "q": RFC9651BareItem(checkedInteger: quota),
            "qu": quotaUnit == .requests ? nil : .string(quotaUnit.name),
            // The initializers allow only whole seconds within the Integer range.
            "w": window?.structuredFieldSeconds.map(RFC9651BareItem.init(checkedInteger:)),
            "pk": partitionKey.map(RFC9651BareItem.init(byteSequence:)),
        ])
    }
}
