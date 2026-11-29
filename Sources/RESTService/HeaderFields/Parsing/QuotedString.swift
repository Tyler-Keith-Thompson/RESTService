internal import Parsing

/// Reads a quoted-string (RFC 9110 §5.6.4), starting at its opening quote, as its text with each
/// quoted-pair replaced by the byte after the backslash.
struct QuotedString: Parser {
    var body: some Parser<Substring.UTF8View, String> {
        // quoted-string = DQUOTE *( qdtext / quoted-pair ) DQUOTE (RFC 9110 §5.6.4). Only ASCII
        // backslashes are dropped from bytes that were UTF-8, so the text still is.
        Parse { (text: [UInt8]) in String(decoding: text, as: UTF8.self) } with: {
            "\"".utf8
            Many(into: [UInt8]()) { (text: inout [UInt8], piece: Substring.UTF8View) in
                text.append(contentsOf: piece)
            } element: {
                // The alternatives start with different bytes (qdtext excludes `\`), so at most
                // one of them reads past the first byte.
                OneOf {
                    // A run of qdtext at once, rather than a byte per element.
                    Prefix(1...) { (byte: UInt8) in byte.isQuotedTextCharacter }
                    // quoted-pair = "\" ( HTAB / SP / VCHAR / obs-text ): it escapes exactly the
                    // bytes a quoted-string can carry.
                    Parse {
                        "\\".utf8
                        Prefix(1, while: { (byte: UInt8) in byte.isQuotable })
                    }
                }
            } terminator: {
                "\"".utf8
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
