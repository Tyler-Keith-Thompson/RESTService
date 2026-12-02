internal import Parsing

/// A quality value, or qvalue (RFC 9110 §12.4.2): the relative weight a content negotiation field
/// gives one of its preferences, from 0 (not acceptable) to 1 (most preferred), in steps of
/// 0.001.
///
/// RFC 9110 §12.4.2 defines it:
///
/// > The weight is normalized to a real number in the range 0 through 1, where 0.001 is the least
/// > preferred and 1 is the most preferred; a value of 0 means "not acceptable". If no "q"
/// > parameter is present, the default weight is 1.
/// >
/// > `weight = OWS ";" OWS "q=" qvalue`
/// >
/// > `qvalue = ( "0" [ "." 0*3DIGIT ] ) / ( "1" [ "." 0*3("0") ] )`
///
/// The value is held as a whole number of thousandths, so `q=0.5` is 500 and no weight is ever
/// rounded. ``Accept``, ``AcceptCharset``, ``AcceptEncoding`` and ``AcceptLanguage`` read a
/// preference with no `q` as 1000, and send a weight of 1000 by leaving `q` out.
public struct QualityValue: Hashable, Sendable {
    /// The weight in thousandths, from 0 through 1000: `q=0.5` is 500, `q=1` is 1000.
    public let thousandths: Int

    /// The weight `thousandths` / 1000.
    ///
    /// - Parameter thousandths: The weight in thousandths, from 0 (not acceptable) through 1000
    ///   (most preferred).
    /// - Throws: ``MalformedContentNegotiation`` when `thousandths` is below 0 or above 1000, a
    ///   weight §12.4.2's qvalue can't write.
    public init(thousandths: Int) throws(MalformedContentNegotiation) {
        guard (0 ... 1000).contains(thousandths) else { throw MalformedContentNegotiation() }
        self.init(uncheckedThousandths: thousandths)
    }

    /// A weight the caller has already checked is in 0...1000.
    init(uncheckedThousandths thousandths: Int) {
        self.thousandths = thousandths
    }

    /// The weight of a preference written with no `q`, 1 (RFC 9110 §12.4.2).
    static let one = QualityValue(uncheckedThousandths: 1000)
}

extension QualityValue {
    /// The weight as a qvalue: `1`, `0`, or `0.` and one to three digits with no trailing zero,
    /// so no more than the three digits RFC 9110 §12.4.2 lets a sender generate.
    var qvalue: String {
        switch thousandths {
        case 1000: return "1"
        case 0: return "0"
        default:
            // Three digits, padded on the left, then the trailing zeros dropped: 500 is "0.5",
            // 1 is "0.001", 120 is "0.12".
            let digits = String(thousandths + 1000).dropFirst()
            return "0." + digits.reversed().drop { $0 == "0" }.reversed()
        }
    }

    /// The weight as it follows a preference: nothing for 1, the weight RFC 9110 §12.4.2 gives a
    /// preference with no `q`, and `;q=` and the qvalue otherwise.
    var weightSuffix: String {
        self == .one ? "" : ";q=\(qvalue)"
    }

    /// Reads a qvalue, `( "0" [ "." 0*3DIGIT ] ) / ( "1" [ "." 0*3("0") ] )` (RFC 9110 §12.4.2).
    ///
    /// The parser stops after at most three decimals; a fourth digit is left for the caller,
    /// whose grammar then fails on it.
    static func parser() -> some Parser<Substring.UTF8View, QualityValue> {
        QValue()
    }
}

/// Reads a qvalue, `( "0" [ "." 0*3DIGIT ] ) / ( "1" [ "." 0*3("0") ] )` (RFC 9110 §12.4.2).
private struct QValue: Parser {
    // The alternatives start with different bytes, `0` and `1`, and the decimals with `.`, so
    // this looks at the next byte to choose, rather than a `OneOf` trying `0` first and an
    // `Optionally` failing on a `.` that isn't there: each of those throws and catches a parsing
    // error, which on Linux costs microseconds a byte test doesn't.
    func parse(_ input: inout Substring.UTF8View) throws -> QualityValue {
        if input.first == UInt8(ascii: "1") {
            try "1".utf8.parse(&input)
            if input.first == UInt8(ascii: ".") {
                try ".".utf8.parse(&input)
                _ = try Prefix<Substring.UTF8View>(0 ... 3) { (byte: UInt8) in byte == 0x30 }.parse(&input)
            }
            return .one
        }
        try "0".utf8.parse(&input)
        guard input.first == UInt8(ascii: ".") else { return QualityValue(uncheckedThousandths: 0) }
        try ".".utf8.parse(&input)
        let decimals = try Prefix<Substring.UTF8View>(0 ... 3) { (byte: UInt8) in (0x30 ... 0x39).contains(byte) }.parse(&input)
        return QualityValue(uncheckedThousandths: decimals.thousandths)
    }
}

extension Substring.UTF8View {
    /// Up to three decimal digits after a qvalue's point, as thousandths: `5` is 500, `05` is 50,
    /// `005` is 5, none is 0.
    fileprivate var thousandths: Int {
        let padded = Array(self) + Array(repeating: 0x30, count: 3 - count)
        return padded.reduce(0) { $0 * 10 + Int($1 - 0x30) }
    }
}
