internal import Parsing

/// Reads a token, one or more tchar (RFC 9110 §5.6.2), as text.
struct Token: Parser {
    var body: some Parser<Substring.UTF8View, String> {
        // token = 1*tchar (RFC 9110 §5.6.2). Every tchar is ASCII, so the bytes are UTF-8.
        Prefix(1...) { (byte: UInt8) in byte.isTokenCharacter }
            .map { String(decoding: $0, as: UTF8.self) }
    }
}

extension UInt8 {
    /// Whether the byte is a tchar: a letter, a digit, or one of the fifteen symbols RFC 9110
    /// §5.6.2 lists, every visible ASCII character but its delimiters.
    var isTokenCharacter: Bool {
        switch self {
        case 0x30 ... 0x39, 0x41 ... 0x5A, 0x61 ... 0x7A: true
        case 0x21, 0x23, 0x24, 0x25, 0x26, 0x27, 0x2A, 0x2B, 0x2D, 0x2E, 0x5E, 0x5F, 0x60, 0x7C, 0x7E: true
        default: false
        }
    }
}

extension String.UTF8View {
    /// Whether the text is a token: one or more tchar (RFC 9110 §5.6.2).
    var isToken: Bool { !isEmpty && allSatisfy(\.isTokenCharacter) }
}
