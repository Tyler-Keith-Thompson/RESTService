/// A range request value RFC 9110 §13.1.5 and §14 do not allow: a `Range`, `Accept-Ranges` or
/// `If-Range` field value that doesn't follow its grammar, or a range unit, range set or validator
/// that can't be sent.
///
/// It is thrown for a position or length greater than `UInt64.max`, an int-range whose last
/// position is less than its first, an other-range in a `bytes` range set, an empty range set or
/// list of units, and a weak entity tag in `If-Range`.
///
/// ``RangeUnit/init(_:)``, ``RangesSpecifier/init(unit:rangeSet:)``, ``AcceptRanges/init(_:)``,
/// ``IfRange/init(entityTag:)``, and the `init(_:context:)` of ``RangesSpecifier``,
/// ``AcceptRanges`` and ``IfRange`` throw it.
public struct MalformedRangeRequestField: Error, Hashable, Sendable {
    /// Creates the error.
    public init() {}
}
