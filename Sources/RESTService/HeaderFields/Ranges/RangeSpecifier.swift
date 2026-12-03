internal import Parsing

/// One range of a `Range` field's range set (RFC 9110 §14.1.1): an int-range, a suffix-range or,
/// for a unit other than `bytes`, an other-range.
///
/// RFC 9110 §14.1.1 defines it:
///
/// > `range-spec = int-range / suffix-range / other-range`
///
/// For ``RangeUnit/bytes`` (§14.1.2), positions are byte offsets from zero, both ends inclusive,
/// so `.intRange(firstPosition: 0, lastPosition: 499)` is the first 500 bytes,
/// `.intRange(firstPosition: 9500, lastPosition: nil)` everything from offset 9500, and
/// `.suffixRange(suffixLength: 500)` the last 500 bytes. Positions and lengths are `UInt64`, so a
/// field naming one past `UInt64.max` throws rather than overflowing, as §14.1.2 has a recipient
/// "prevent parsing errors due to integer conversion overflows".
///
/// ``RangesSpecifier/init(unit:rangeSet:)`` checks each range: an int-range whose last position is
/// less than its first, an other-range in a `bytes` range set, and an other-range whose text an
/// int-range or suffix-range would read throw.
public enum RangeSpecifier: Hashable, Sendable {
    /// `first-pos "-" [ last-pos ]`: from `firstPosition` through `lastPosition`, inclusive, or
    /// through the end of the representation when `lastPosition` is `nil`. RFC 9110 §14.1.1 makes
    /// an int-range invalid when its last position is less than its first.
    case intRange(firstPosition: UInt64, lastPosition: UInt64?)
    /// `"-" suffix-length`: the last `suffixLength` units of the representation.
    case suffixRange(suffixLength: UInt64)
    /// `1*( %x21-2B / %x2D-7E )`: a range written in a form a unit other than `bytes` defines, any
    /// visible ASCII characters but a comma, kept as written. RFC 9110 §14.1.2 has byte ranges
    /// not use it.
    case otherRange(String)
}

extension RangeSpecifier {
    /// The range as it is sent: positions and lengths in decimal without leading zeros, and an
    /// other-range's text as it is.
    ///
    /// - Complexity: O(*n*), where *n* is the length of the result.
    var fieldValue: String {
        switch self {
        case let .intRange(firstPosition, lastPosition?): "\(firstPosition)-\(lastPosition)"
        case let .intRange(firstPosition, nil): "\(firstPosition)-"
        case let .suffixRange(suffixLength): "-\(suffixLength)"
        case let .otherRange(text): text
        }
    }

    /// Whether a range set in `unit` can hold the range: an int-range's last position, when
    /// present, is no less than its first (RFC 9110 §14.1.1), and an other-range is a run of
    /// other-range characters that no int-range or suffix-range reads, in a unit other than `bytes`
    /// (§14.1.2).
    func isValid(in unit: RangeUnit) -> Bool {
        switch self {
        case let .intRange(firstPosition, lastPosition):
            return lastPosition.map { $0 >= firstPosition } ?? true
        case .suffixRange:
            return true
        case let .otherRange(text):
            let bytes = Substring(text).utf8
            return unit != .bytes && !bytes.isEmpty && bytes.allSatisfy(\.isOtherRangeCharacter) && Self(element: bytes) == self
        }
    }

    // ABNF alternation is unordered, and other-range's characters include the digits and `-`, so
    // `0-499` matches both int-range and other-range. The element is read as an int-range or a
    // suffix-range whenever one of them matches it whole, for any unit, so a number is always read
    // as a number: `0-499` is never an other-range, and a position past UInt64.max fails rather
    // than becoming one. The element has already been read as a run of other-range characters, so
    // this splits it with the standard library rather than parsing it again, and never throws for
    // an other-range, which a parser that tried int-range first would do for every one.
    /// Reads an element of a range set, a run of other-range characters, as the range it is: an
    /// int-range or suffix-range when it has that form, else an other-range.
    ///
    /// - Returns: The range, or `nil` when the element has an int-range's or suffix-range's form
    ///   but names a number greater than `UInt64.max` or a last position less than the first.
    /// - Complexity: O(*n*), where *n* is the length of `element`.
    init?(element: Substring.UTF8View) {
        let firstDigits = element.prefix(while: \.isDecimalDigit)
        let afterFirstDigits = element[firstDigits.endIndex...]
        let lastDigits = afterFirstDigits.dropFirst()
        guard afterFirstDigits.first == UInt8(ascii: "-"), lastDigits.allSatisfy(\.isDecimalDigit), !(firstDigits.isEmpty && lastDigits.isEmpty) else {
            // other-range: an element no int-range or suffix-range reads, such as `-` alone.
            // Every other-range character is ASCII, so the bytes are UTF-8.
            self = .otherRange(String(decoding: element, as: UTF8.self))
            return
        }
        if firstDigits.isEmpty {
            // suffix-range = "-" suffix-length, suffix-length = 1*DIGIT.
            guard let suffixLength = lastDigits.decimalValue else { return nil }
            self = .suffixRange(suffixLength: suffixLength)
            return
        }
        // int-range = first-pos "-" [ last-pos ], first-pos = 1*DIGIT, last-pos = 1*DIGIT;
        // invalid when the last position is less than the first (§14.1.1).
        guard let firstPosition = firstDigits.decimalValue else { return nil }
        guard !lastDigits.isEmpty else {
            self = .intRange(firstPosition: firstPosition, lastPosition: nil)
            return
        }
        guard let lastPosition = lastDigits.decimalValue, lastPosition >= firstPosition else { return nil }
        self = .intRange(firstPosition: firstPosition, lastPosition: lastPosition)
    }
}

/// Reads a range-spec (RFC 9110 §14.1.1): a run of other-range characters, read as an int-range or
/// suffix-range when it has that form.
///
/// - Throws: When the input doesn't start with an other-range character, or the run has an
///   int-range's or suffix-range's form but names a number greater than `UInt64.max` or a last
///   position less than the first.
struct RangeSpec: Parser {
    // Every range-spec is a run of other-range characters, `1*( %x21-2B / %x2D-7E )`, and none
    // holds a comma, a space or a tab, so the run ends at the list's next separator. The run is read
    // once and then classified, so no alternative is tried and failed per element.
    func parse(_ input: inout Substring.UTF8View) throws -> RangeSpecifier {
        let element = try Prefix(1...) { (byte: UInt8) in byte.isOtherRangeCharacter }.parse(&input)
        guard let rangeSpecifier = RangeSpecifier(element: element) else { throw MalformedRangeRequestField() }
        return rangeSpecifier
    }
}

extension Substring.UTF8View {
    // The digits are already split from the element, so they are folded here rather than parsed
    // again, with overflow reported, which RFC 9110 §14.1.2 has a recipient anticipate. A
    // position past UInt64.max fails rather than clamping, as delta-seconds does: it names no
    // octet any representation has, so the field is refused rather than read as another range.
    /// The ASCII digits as a number, or `nil` when it is greater than `UInt64.max`.
    ///
    /// - Complexity: O(*n*), where *n* is the number of digits.
    fileprivate var decimalValue: UInt64? {
        var value: UInt64 = 0
        for digit in self {
            let (shifted, shiftOverflow) = value.multipliedReportingOverflow(by: 10)
            let (sum, sumOverflow) = shifted.addingReportingOverflow(UInt64(digit - 0x30))
            guard !shiftOverflow, !sumOverflow else { return nil }
            value = sum
        }
        return value
    }
}

extension UInt8 {
    /// Whether the byte is an other-range character: any visible ASCII character but a comma
    /// (RFC 9110 §14.1.1).
    fileprivate var isOtherRangeCharacter: Bool { (0x21 ... 0x2B).contains(self) || (0x2D ... 0x7E).contains(self) }

    /// Whether the byte is an ASCII digit, DIGIT (RFC 5234 Appendix B.1).
    fileprivate var isDecimalDigit: Bool { (0x30 ... 0x39).contains(self) }
}
