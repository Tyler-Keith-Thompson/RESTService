import HTTPTypes
internal import Parsing

/// The value of an `Age` header field (RFC 9111 §5.1): the sender's estimate of how long ago, in
/// seconds, the response was generated or last validated at the origin server.
///
/// RFC 9111 §5.1: "The "Age" response header field conveys the sender's estimate of the time since
/// the response was generated or successfully validated at the origin server." Its grammar is
/// `Age = delta-seconds`, and "The Age field value is a non-negative integer, representing time in
/// seconds (see Section 1.2.2)."
///
/// A cache on the way to the client adds the field when it answers from storage. "The presence of
/// an Age header field implies that the response was not generated or validated by the origin
/// server for this request. However, lack of an Age header field does not imply the origin was
/// contacted."
///
/// ```swift
/// let age = try response.headerFields.value(Age.self)?.seconds ?? 0
/// ```
public struct Age: HTTPFieldValue {
    /// The age in seconds, from 0 through 2147483648 (2^31).
    public let seconds: UInt64

    // In the type's body rather than the extension, so it replaces the memberwise initializer,
    // which wouldn't clamp.
    /// An age of `seconds`, at most 2147483648 (2^31).
    ///
    /// RFC 9111 §1.2.2 has a cache read any greater delta-seconds as 2^31, so a greater `seconds`
    /// becomes 2^31. That makes ``seconds`` the number the field sends and parses back to.
    ///
    /// - Parameter seconds: The age in seconds.
    /// - Complexity: O(1).
    public init(seconds: UInt64) {
        self.seconds = min(seconds, .maximumDeltaSeconds)
    }
}

extension Age {
    /// Parses an `Age` field value: its first member, which must be delta-seconds.
    ///
    /// Delta-seconds is one or more ASCII digits, leading zeros allowed, with no sign, decimal
    /// point or other base (RFC 9111 §1.2.2, `delta-seconds = 1*DIGIT`). A value greater than
    /// 2147483648 (2^31) reads as 2^31, as §1.2.2 has a cache do: "If a cache receives a
    /// delta-seconds value greater than the greatest integer it can represent, or if any of its
    /// subsequent calculations overflows, the cache MUST consider the value to be 2147483648 (2^31)
    /// or the greatest positive integer it can conveniently represent."
    ///
    /// The field takes one value, but §5.1 has a recipient read a list too: "Although it is
    /// defined as a singleton header field, a cache encountering a message with a list-based Age
    /// field value SHOULD use the first member of the field value, discarding subsequent ones." So
    /// `60, 120` reads as 60, whatever follows the first comma, and an `Age` on more than one line,
    /// which ``HTTPTypes/HTTPFields/value(_:)`` hands in joined with a comma, reads as its first
    /// line. Empty members before the first, as in `, 60`, are skipped, as RFC 9110 §5.6.1.2 has a
    /// recipient skip empty list elements. Spaces and tabs around the first member are ignored.
    ///
    /// - Parameters:
    ///   - fieldValue: The field's value.
    ///   - context: Nothing; the field's text is all parsing needs.
    /// - Throws: ``MalformedAge`` when the first member is not delta-seconds, such as `-1`, `1.5`
    ///   or `1 2`, or when the value has no member, such as an empty one. §5.1 has a cache ignore
    ///   such a field: "If the field value (after discarding additional members, as per above) is
    ///   invalid (e.g., it contains something other than a non-negative integer), a cache SHOULD
    ///   ignore the field."
    /// - Complexity: O(*n*), where *n* is the length of `fieldValue` in UTF-8.
    public init(_ fieldValue: String, context: Void = ()) throws(MalformedAge) {
        do {
            self.init(seconds: try FirstMember().parse(fieldValue))
        } catch {
            throw MalformedAge()
        }
    }

    /// The value as it is sent: ``seconds`` in decimal, without leading zeros.
    ///
    /// - Complexity: O(1).
    public var fieldValue: String {
        String(seconds)
    }

    /// `Age`.
    public static var fieldName: HTTPField.Name { .age }
}

/// Reads an `Age` field value's first member as delta-seconds, and skips the members after it
/// (RFC 9111 §5.1).
private struct FirstMember: Parser {
    var body: some Parser<Substring.UTF8View, UInt64> {
        Parse {
            // Empty list elements before the first member, with the OWS around it (RFC 9110
            // §5.6.1.2), read as one run of commas, spaces and tabs.
            Skip {
                Prefix { (byte: UInt8) in
                    byte == UInt8(ascii: ",") || byte == UInt8(ascii: " ") || byte == UInt8(ascii: "\t")
                }
            }
            // Age = delta-seconds (RFC 9111 §5.1).
            DeltaSeconds()
            OptionalWhitespace()
            // §5.1 discards the members after the first, so whatever follows the comma is
            // skipped unread.
            Skip {
                Optionally {
                    ",".utf8
                    Skip { Prefix { (_: UInt8) in true } }
                }
            }
        }
    }
}
