internal import Parsing

/// Reads a quoted-string (RFC 9110 §5.6.4), starting at its opening quote, as its text with each
/// quoted-pair replaced by the byte after the backslash.
struct QuotedString: Parser {
    // quoted-string = DQUOTE *( qdtext / quoted-pair ) DQUOTE (RFC 9110 §5.6.4). Each piece
    // starts with a byte of its own (qdtext excludes `"` and `\`), so this looks at the next byte
    // and reads the one piece it begins, ending at the closing quote, rather than a `Many` whose
    // element fails at that quote before its terminator is tried: that would throw and catch a
    // parsing error for every quoted-string, which on Linux costs microseconds a byte test
    // doesn't. Only ASCII backslashes are dropped from bytes that were UTF-8, so the text still is.
    func parse(_ input: inout Substring.UTF8View) throws -> String {
        try "\"".utf8.parse(&input)
        var text: [UInt8] = []
        while true {
            switch input.first {
            case UInt8(ascii: "\""):
                try "\"".utf8.parse(&input)
                return String(decoding: text, as: UTF8.self)
            case UInt8(ascii: "\\"):
                // quoted-pair = "\" ( HTAB / SP / VCHAR / obs-text ): it escapes exactly the
                // bytes a quoted-string can carry.
                try "\\".utf8.parse(&input)
                text.append(contentsOf: try Prefix(1, while: { (byte: UInt8) in byte.isQuotable }).parse(&input))
            default:
                // A run of qdtext at once, rather than a byte at a time. Any other byte, or the
                // end of the input, leaves the quoted-string unterminated, and this throws.
                text.append(contentsOf: try Prefix(1...) { (byte: UInt8) in byte.isQuotedTextCharacter }.parse(&input))
            }
        }
    }
}

extension UInt8 {
    /// Whether a quoted-string can carry the byte, escaped or not: a horizontal tab, a space, a
    /// visible character or obs-text (RFC 9110 §5.6.4).
    var isQuotable: Bool { self == 0x09 || self == 0x20 || (0x21 ... 0x7E).contains(self) || self >= 0x80 }

    /// Whether the byte is qdtext: a horizontal tab, a space, a visible character but `"` and
    /// `\`, or obs-text (RFC 9110 §5.6.4).
    fileprivate var isQuotedTextCharacter: Bool { isQuotable && self != 0x22 && self != 0x5C }
}

extension String {
    /// The text as a quoted-string (RFC 9110 §5.6.4), escaping only `"` and `\`, as §5.6.4 has a
    /// sender do.
    var quotedString: String {
        var quoted = "\""
        for character in unicodeScalars {
            if character == "\"" || character == "\\" { quoted.unicodeScalars.append("\\") }
            quoted.unicodeScalars.append(character)
        }
        quoted += "\""
        return quoted
    }

    /// The text as a token when it is one, and as a quoted-string otherwise, the form RFC 9110
    /// §5.6.6 gives a parameter value.
    var tokenOrQuotedString: String {
        utf8.isToken ? self : quotedString
    }
}
