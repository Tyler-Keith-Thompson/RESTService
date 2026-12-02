internal import Parsing

/// Reads `( token / quoted-string )` (RFC 9110 §5.6.6's parameter-value) as text: a quoted-string
/// without its quotes and with each quoted-pair replaced by the byte it escapes, or a token as
/// written.
struct TokenOrQuotedString: Parser {
    // A quoted-string starts with `"`, which no token holds, so this looks at the first byte and
    // runs the one rule it begins, rather than a `OneOf` that throws and catches a parsing error
    // for every token-valued parameter when it tries the quoted-string first: on Linux each throw
    // costs microseconds a byte test doesn't.
    func parse(_ input: inout Substring.UTF8View) throws -> String {
        if input.first == UInt8(ascii: "\"") {
            try QuotedString().parse(&input)
        } else {
            try Token().parse(&input)
        }
    }
}
