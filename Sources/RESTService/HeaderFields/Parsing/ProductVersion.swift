internal import Parsing

/// Reads a product's version, a token (RFC 9110 §10.1.5), as text.
struct ProductVersion: Parser {
    var body: some Parser<Substring.UTF8View, String> {
        // product-version = token (RFC 9110 §10.1.5).
        Token()
    }
}
