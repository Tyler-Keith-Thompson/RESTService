internal import Parsing

/// Skips required whitespace, one or more spaces and horizontal tabs (RFC 9110 §5.6.3).
///
/// RFC 9110 §5.6.3 gives RWS "the same semantics as a single SP", so what it reads is dropped,
/// and a value with RWS in its grammar is sent with a single SP in its place.
struct RequiredWhitespace: Parser {
    var body: some Parser<Substring.UTF8View, Void> {
        // RWS = 1*( SP / HTAB ) (RFC 9110 §5.6.3).
        Skip { Prefix(1...) { (byte: UInt8) in byte.isWhitespace } }
    }
}

extension UInt8 {
    /// Whether the byte is a space or a horizontal tab, which OWS, RWS and BWS are made of
    /// (RFC 9110 §5.6.3).
    var isWhitespace: Bool { self == 0x20 || self == 0x09 }
}
