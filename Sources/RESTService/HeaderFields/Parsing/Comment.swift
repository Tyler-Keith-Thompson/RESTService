internal import Parsing

/// Reads a comment (RFC 9110 §5.6.5), starting at its opening parenthesis, as its text: what its
/// parentheses enclose, with each quoted-pair replaced by the byte after the backslash and each
/// nested comment kept with its parentheses.
///
/// `(KHTML, like Gecko)` reads as `KHTML, like Gecko`, `(a \(b\) c)` and `(a (b) c)` both read as
/// `a (b) c`, and `()` as the empty text. Comments nest at most ``maximumDepth`` deep, counting
/// the outermost; a deeper one throws.
///
/// - Throws: ``MalformedContextField`` when the input doesn't start with a comment, or holds one
///   nested more than ``maximumDepth`` deep.
/// - Complexity: O(*n* × *d*), where *n* is the length of the comment and *d* its depth, at most
///   ``maximumDepth``: each nested comment's text is copied into the one around it.
struct Comment: Parser {
    // Recursion follows the input's nesting, so a comment of a hundred thousand `(` would
    // overflow the stack; a limit bounds it. 32 is far deeper than any product's comment needs
    // (User-Agent values in use nest at most two deep), and 32 frames of this parser stay far
    // below a secondary thread's 512 KB stack, even in a debug build. §5.6.5's grammar allows any
    // depth, so a deeper comment is a value this client refuses to read rather than one the
    // grammar forbids. §2.3 leaves such limits to the recipient ("A recipient SHOULD parse a
    // received protocol element defensively"), asking only that it read what it would generate,
    // and the comments this client writes never nest: `comment` escapes every parenthesis.
    /// The deepest a comment nests, counting the outermost comment as 1.
    static let maximumDepth = 32

    func parse(_ input: inout Substring.UTF8View) throws -> String {
        var text: [UInt8] = []
        try Self.read(&input, depth: 1, into: &text)
        // Only ASCII backslashes and parentheses are dropped from bytes that were UTF-8, so the
        // text still is; obs-text that wasn't UTF-8 reads as U+FFFD.
        return String(decoding: text, as: UTF8.self)
    }

    /// Reads a comment nested `depth` deep and appends its text to `text`.
    private static func read(_ input: inout Substring.UTF8View, depth: Int, into text: inout [UInt8]) throws {
        guard depth <= maximumDepth else { throw MalformedContextField() }
        // comment = "(" *( ctext / quoted-pair / comment ) ")" (RFC 9110 §5.6.5). The three
        // alternatives and the closing parenthesis start with different bytes (ctext excludes
        // `(`, `)` and `\`), so this looks at the next byte and runs the one rule it begins,
        // rather than a `OneOf` that throws and catches a parsing error at the end of every
        // run, which on Linux costs microseconds a byte test doesn't.
        try "(".utf8.parse(&input)
        while true {
            switch input.first {
            case UInt8(ascii: ")"):
                try ")".utf8.parse(&input)
                return
            case UInt8(ascii: "("):
                text.append(UInt8(ascii: "("))
                try read(&input, depth: depth + 1, into: &text)
                text.append(UInt8(ascii: ")"))
            case UInt8(ascii: "\\"):
                // quoted-pair = "\" ( HTAB / SP / VCHAR / obs-text ) (RFC 9110 §5.6.4), which
                // §5.6.4 has a recipient read as the byte after the backslash.
                try "\\".utf8.parse(&input)
                text.append(contentsOf: try Prefix(1, while: { (byte: UInt8) in byte.isQuotable }).parse(&input))
            case let byte? where byte.isCommentText:
                // A run of ctext at once, rather than a byte per step.
                text.append(contentsOf: try Prefix(1...) { (byte: UInt8) in byte.isCommentText }.parse(&input))
            default:
                // The end of the input before the closing parenthesis, or a byte no comment
                // holds, such as a control character.
                throw MalformedContextField()
            }
        }
    }
}

extension UInt8 {
    /// Whether the byte is ctext: a horizontal tab, a space, a visible character but `(`, `)`
    /// and `\`, or obs-text (RFC 9110 §5.6.5).
    fileprivate var isCommentText: Bool { isQuotable && self != 0x28 && self != 0x29 && self != 0x5C }
}

extension String {
    /// The text as a comment (RFC 9110 §5.6.5): in parentheses, escaping only `(`, `)` and `\`,
    /// as §5.6.4 has a sender do.
    ///
    /// The text must hold only bytes a comment can carry, those `isQuotable` accepts.
    var comment: String {
        var comment = "("
        for character in unicodeScalars {
            if character == "(" || character == ")" || character == "\\" { comment.unicodeScalars.append("\\") }
            comment.unicodeScalars.append(character)
        }
        comment += ")"
        return comment
    }
}
