/// Reads the pieces RFC 9110 §5.6 defines for field values (tokens, quoted strings and optional
/// whitespace) from a value's bytes, front to back.
///
/// Each field value type reads its own grammar with it, and turns a ``Mismatch`` into its own
/// malformed-value error.
struct FieldValueScanner {
    /// The bytes don't hold the piece asked for.
    struct Mismatch: Error {}

    let bytes: [UInt8]
    var position = 0

    init(_ bytes: [UInt8]) {
        self.bytes = bytes
    }

    var isAtEnd: Bool { position == bytes.count }

    var peek: UInt8? { isAtEnd ? nil : bytes[position] }

    mutating func advance() { position += 1 }

    /// Skips spaces and horizontal tabs (OWS, RFC 9110 §5.6.3).
    mutating func skipOptionalWhitespace() {
        while let byte = peek, byte == .space || byte == .horizontalTab { advance() }
    }

    /// Consumes `byte`, or throws when the next byte is anything else.
    mutating func expect(_ byte: UInt8) throws(Mismatch) {
        guard peek == byte else { throw Mismatch() }
        advance()
    }

    /// Reads one or more tchar (RFC 9110 §5.6.2).
    mutating func token() throws(Mismatch) -> String {
        let start = position
        while let byte = peek, byte.isTokenCharacter { advance() }
        guard position > start else { throw Mismatch() }
        return String(decoding: bytes[start ..< position], as: UTF8.self)
    }

    /// Reads a quoted-string (RFC 9110 §5.6.4), starting at its opening quote, and returns its
    /// text with each quoted-pair replaced by the byte after the backslash.
    mutating func quotedString() throws(Mismatch) -> String {
        try expect(.quotationMark)
        var value: [UInt8] = []
        while true {
            guard let byte = peek else { throw Mismatch() }
            advance()
            switch byte {
            case .quotationMark:
                // Only ASCII backslashes were dropped from bytes that were UTF-8, so these still
                // are.
                return String(decoding: value, as: UTF8.self)
            case .backslash:
                // A quoted-pair escapes exactly the bytes a quoted-string can carry.
                guard let escaped = peek, escaped.isQuotable else { throw Mismatch() }
                advance()
                value.append(escaped)
            default:
                guard byte.isQuotedTextCharacter else { throw Mismatch() }
                value.append(byte)
            }
        }
    }
}

extension UInt8 {
    fileprivate static let horizontalTab: UInt8 = 0x09
    fileprivate static let space: UInt8 = 0x20
    fileprivate static let quotationMark: UInt8 = 0x22
    fileprivate static let backslash: UInt8 = 0x5C

    /// Whether the byte is a tchar: a letter, a digit, or one of the fifteen symbols RFC 9110
    /// §5.6.2 lists, every visible ASCII character but its delimiters.
    var isTokenCharacter: Bool {
        switch self {
        case 0x30 ... 0x39, 0x41 ... 0x5A, 0x61 ... 0x7A: true
        case 0x21, 0x23, 0x24, 0x25, 0x26, 0x27, 0x2A, 0x2B, 0x2D, 0x2E, 0x5E, 0x5F, 0x60, 0x7C, 0x7E: true
        default: false
        }
    }

    /// Whether a quoted-string can carry the byte, escaped or not: a horizontal tab, a space, a
    /// visible character or obs-text (RFC 9110 §5.6.4).
    var isQuotable: Bool { self == .horizontalTab || self == .space || (0x21 ... 0x7E).contains(self) || self >= 0x80 }

    /// Whether the byte is qdtext: a horizontal tab, a space, a visible character but `"` and
    /// `\`, or obs-text (RFC 9110 §5.6.4).
    fileprivate var isQuotedTextCharacter: Bool { isQuotable && self != .quotationMark && self != .backslash }
}

extension String.UTF8View {
    /// Whether the text is a token: one or more tchar (RFC 9110 §5.6.2).
    var isToken: Bool { !isEmpty && allSatisfy(\.isTokenCharacter) }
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
