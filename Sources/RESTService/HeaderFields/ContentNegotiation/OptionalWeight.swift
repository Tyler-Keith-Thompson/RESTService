internal import Parsing

/// Reads an optional weight, `[ weight ]` with `weight = OWS ";" OWS "q=" qvalue` (RFC 9110
/// §12.4.2), giving 1 when there is none, as §12.4.2 has a preference with no `q` weigh 1.
///
/// The `q` is read in either case, as §12.4.2 names the parameter case-insensitively and RFC 5234
/// §2.3 makes a quoted ABNF string so.
struct OptionalWeight: Parser {
    func parse(_ input: inout Substring.UTF8View) throws -> QualityValue {
        // A weight starts with OWS and `;`, so this looks past the OWS for the `;` rather than
        // trying a weight under `Optionally`: that would throw and catch a parsing error after
        // every element that has no weight, which on Linux costs microseconds a byte test
        // doesn't. A `;` with no `q=` after it fails the parse, since no other rule in these
        // fields' elements continues with one.
        var rest = input
        try OptionalWhitespace().parse(&rest)
        guard rest.first == UInt8(ascii: ";") else { return .one }
        input = rest
        return try weight.parse(&input)
    }

    /// Reads the rest of a weight after its leading OWS: `";" OWS "q=" qvalue`.
    private var weight: some Parser<Substring.UTF8View, QualityValue> {
        Parse {
            ";".utf8
            OptionalWhitespace()
            Skip { Prefix(1, while: { (byte: UInt8) in byte == UInt8(ascii: "q") || byte == UInt8(ascii: "Q") }) }
            "=".utf8
            QualityValue.parser()
        }
    }
}
