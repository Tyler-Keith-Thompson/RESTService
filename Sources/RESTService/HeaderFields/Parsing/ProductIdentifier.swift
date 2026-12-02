internal import Parsing

// Named for RFC 9110 §10.1.5's "product identifier", its prose name for a `product`, since the
// public type in `Context/Product.swift` takes the rule's own name, and a module can't hold two
// files of one name.
/// Reads a product, a name and an optional version (RFC 9110 §10.1.5).
struct ProductIdentifier: Parser {
    // `/` is no tchar, so the name ends at it; this looks at the byte after the name for the
    // `/` rather than trying a version under `Optionally`, which would throw and catch a parsing
    // error after every product that has no version.
    func parse(_ input: inout Substring.UTF8View) throws -> Product {
        // product = token ["/" product-version] (RFC 9110 §10.1.5).
        let name = try Token().parse(&input)
        guard input.first == UInt8(ascii: "/") else { return Product(uncheckedName: name, version: nil) }
        try "/".utf8.parse(&input)
        return Product(uncheckedName: name, version: try ProductVersion().parse(&input))
    }
}
