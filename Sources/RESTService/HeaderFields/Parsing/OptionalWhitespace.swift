internal import Parsing

/// Skips optional whitespace, any number of spaces and horizontal tabs (RFC 9110 §5.6.3).
///
/// It reads BWS too, which §5.6.3 defines as OWS and has a recipient parse and remove.
struct OptionalWhitespace: Parser {
    var body: some Parser<Substring.UTF8View, Void> {
        // OWS = *( SP / HTAB ) (RFC 9110 §5.6.3).
        Skip { Prefix { (byte: UInt8) in byte == 0x20 || byte == 0x09 } }
    }
}
