internal import Parsing

/// A range unit (RFC 9110 §14.1): what a range's positions count, such as `bytes`.
///
/// RFC 9110 §14.1 defines it:
///
/// > `range-unit = token`
/// >
/// > All range unit names are case-insensitive and ought to be registered within the "HTTP Range
/// > Unit Registry"
///
/// So equality ignores ASCII case: `BYTES` equals ``bytes``. The name keeps the spelling it was
/// written in, which is the one sent. A unit needn't be registered: any token is a range unit.
/// RFC 9110 §14.3 reserves the unit `none` for an ``AcceptRanges`` that advises against range
/// requests.
public struct RangeUnit: Hashable, Sendable {
    /// The unit's name as it was written, such as `bytes`.
    public let name: String

    /// The range unit `name`.
    ///
    /// - Parameter name: A token (RFC 9110 §5.6.2): one or more letters, digits and the fifteen
    ///   symbols §5.6.2 lists, such as `-`, `.` and `_`.
    /// - Throws: ``MalformedRangeRequestField`` when `name` is not a token.
    /// - Complexity: O(*n*), where *n* is the length of `name` in UTF-8.
    public init(_ name: String) throws(MalformedRangeRequestField) {
        // range-unit = token (RFC 9110 §14.1).
        guard name.utf8.isToken else { throw MalformedRangeRequestField() }
        self.init(uncheckedName: name)
    }

    /// A range unit whose name the caller has already checked.
    init(uncheckedName name: String) {
        self.name = name
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.name.asciiLowercased == rhs.name.asciiLowercased
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(name.asciiLowercased)
    }

    /// `bytes`: ranges of a representation's octets, counted from zero (RFC 9110 §14.1.2).
    public static let bytes = RangeUnit(uncheckedName: "bytes")
}

extension RangeUnit {
    /// Reads a range unit, `token` (RFC 9110 §14.1).
    static func parser() -> some Parser<Substring.UTF8View, RangeUnit> {
        Token().map(RangeUnit.init(uncheckedName:))
    }
}
