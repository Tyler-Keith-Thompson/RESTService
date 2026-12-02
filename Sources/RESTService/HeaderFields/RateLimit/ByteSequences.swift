internal import Parsing

/// Reads the base64 of every Byte Sequence (RFC 9651 §3.3.5) in a Structured Fields List, in
/// order, including those in parameters a later value of the same key overrides.
///
/// The input must already be a valid List (RFC 9651 §4.2): the scan tells a Byte Sequence apart
/// from the rest by its first byte alone, which holds only where the grammar puts bare items.
struct ByteSequences: Parser {
    var body: some Parser<Substring.UTF8View, [String]> {
        // In a valid List, `:` begins a Byte Sequence only where a bare item begins. Any other
        // `:` sits inside a String, a Display String or a Token, so each of those is read whole.
        Many(into: [String]()) { (base64s: inout [String], base64: String?) in
            if let base64 { base64s.append(base64) }
        } element: {
            ByteSequenceOrSkipped()
        } terminator: {
            End()
        }
    }
}

/// Reads one piece of a List: a Byte Sequence's base64, or `nil` past a String, a Display
/// String, a Token, or a run of other bytes.
private struct ByteSequenceOrSkipped: Parser {
    // Each piece is told apart by its first byte, so this looks at that byte and runs the one
    // parser it begins, rather than a `OneOf` trying each in turn: a `OneOf` throws for every
    // alternative that doesn't match, and on Linux those throws made a long List take seconds.
    func parse(_ input: inout Substring.UTF8View) throws -> String? {
        switch input.first {
        case UInt8(ascii: "\""):
            try SkippedString().parse(&input)
            return nil
        case UInt8(ascii: "%"):
            try SkippedDisplayString().parse(&input)
            return nil
        case UInt8(ascii: ":"):
            return try ByteSequence().parse(&input)
        case let byte? where byte.isLetter || byte == UInt8(ascii: "*"):
            try SkippedToken().parse(&input)
            return nil
        default:
            _ = try Prefix<Substring.UTF8View>(1...) { (byte: UInt8) in !byte.beginsPiece }.parse(&input)
            return nil
        }
    }
}

/// Reads a Byte Sequence's base64, between its colons.
private struct ByteSequence: Parser {
    var body: some Parser<Substring.UTF8View, String> {
        // sf-binary = ":" base64 ":"; base64 = *( ALPHA / DIGIT / "+" / "/" ) *"=" (RFC 9651
        // §3.3.5). `=` is read among the other characters; whether it sits only at the end is for
        // the decoding to judge. The alphabet must stay the one RawStructuredFieldValues accepts
        // (RFC 9651 §4.2.7 step 6): were it to accept a character this doesn't, a Byte Sequence
        // holding one would fail here, and its closing `:` would be skipped as part of a token,
        // leaving its base64 unchecked.
        Parse { (base64: Substring.UTF8View) in String(decoding: base64, as: UTF8.self) } with: {
            ":".utf8
            Prefix { (byte: UInt8) in byte.isBase64Character }
            ":".utf8
        }
    }
}

/// Reads past a String.
private struct SkippedString: Parser {
    var body: some Parser<Substring.UTF8View, Void> {
        // sf-string = DQUOTE *( unescaped / "%" / bs-escaped ) DQUOTE; bs-escaped = "\" ( DQUOTE
        // / "\" ) (RFC 9651 §3.3.3). An escaped quote doesn't end the String.
        // The run before the first escape, then each escape with the run after it, so nothing is
        // tried and thrown away until the closing quote.
        Skip {
            "\"".utf8
            Prefix { (byte: UInt8) in byte != UInt8(ascii: "\"") && byte != UInt8(ascii: "\\") }
            Many {
                "\\".utf8
                First()
                Prefix { (byte: UInt8) in byte != UInt8(ascii: "\"") && byte != UInt8(ascii: "\\") }
            } terminator: {
                "\"".utf8
            }
        }
    }
}

/// Reads past a Display String.
private struct SkippedDisplayString: Parser {
    var body: some Parser<Substring.UTF8View, Void> {
        // sf-displaystring = "%" DQUOTE *( unescaped / "\" / pct-encoded ) DQUOTE (RFC 9651
        // §3.3.8). It has no escapes, so the first quote after the opening one ends it.
        Skip {
            "%\"".utf8
            Prefix { (byte: UInt8) in byte != UInt8(ascii: "\"") }
            "\"".utf8
        }
    }
}

/// Reads past a Token, or a parameter's key, which a Token's characters cover.
private struct SkippedToken: Parser {
    var body: some Parser<Substring.UTF8View, Void> {
        // sf-token = ( ALPHA / "*" ) *( tchar / ":" / "/" ) (RFC 9651 §3.3.4).
        Skip {
            Prefix(1, while: { (byte: UInt8) in byte.isLetter || byte == UInt8(ascii: "*") })
            Prefix { (byte: UInt8) in byte.isTokenCharacter || byte == UInt8(ascii: ":") || byte == UInt8(ascii: "/") }
        }
    }
}

extension UInt8 {
    /// Whether the byte is ALPHA, an ASCII letter (RFC 5234 Appendix B.1).
    fileprivate var isLetter: Bool { (0x41 ... 0x5A).contains(self) || (0x61 ... 0x7A).contains(self) }

    /// Whether the byte begins a String, a Display String, a Byte Sequence or a Token.
    fileprivate var beginsPiece: Bool {
        self == UInt8(ascii: "\"") || self == UInt8(ascii: "%") || self == UInt8(ascii: ":") || isLetter || self == UInt8(ascii: "*")
    }

    /// Whether the byte is in base64's alphabet or is its padding: ALPHA, DIGIT, `+`, `/` or `=`
    /// (RFC 9651 §3.3.5).
    fileprivate var isBase64Character: Bool {
        isLetter || (0x30 ... 0x39).contains(self) || self == UInt8(ascii: "+") || self == UInt8(ascii: "/") || self == UInt8(ascii: "=")
    }
}
