internal import Parsing

/// Reads a token68 (RFC 9110 §11.2) as text: one or more letters, digits, `-`, `.`, `_`, `~`,
/// `+` or `/`, then any number of `=`.
///
/// RFC 6750 §2.1's b64token is the same rule.
struct Token68: Parser {
    var body: some Parser<Substring.UTF8View, String> {
        // token68 = 1*( ALPHA / DIGIT / "-" / "." / "_" / "~" / "+" / "/" ) *"=" (RFC 9110
        // §11.2). Every byte is ASCII, so the text is UTF-8.
        Consumed {
            Prefix(1...) { (byte: UInt8) in byte.isToken68Character }
            Prefix { (byte: UInt8) in byte == 0x3D }
        }
        .map { String(decoding: $0, as: UTF8.self) }
    }
}

extension String.UTF8View {
    /// Whether the text is a token68 (RFC 9110 §11.2).
    var isToken68: Bool { (try? Token68().parse(self)) != nil }
}

extension UInt8 {
    /// Whether a token68 can hold the byte before its padding: a letter, a digit, or one of
    /// `-._~+/` (RFC 9110 §11.2).
    fileprivate var isToken68Character: Bool {
        switch self {
        case 0x30 ... 0x39, 0x41 ... 0x5A, 0x61 ... 0x7A: true
        case 0x2B, 0x2D, 0x2E, 0x2F, 0x5F, 0x7E: true
        default: false
        }
    }
}
