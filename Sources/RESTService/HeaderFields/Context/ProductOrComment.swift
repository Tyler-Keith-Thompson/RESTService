internal import Parsing

/// One element of a `User-Agent` or `Server` field after its first product: another product, or
/// a comment (RFC 9110 §10.1.5, §10.2.4).
///
/// Both fields have the grammar `product *( RWS ( product / comment ) )`, so each element after
/// the first is one of the two. RFC 9110 §10.1.5 describes the list as "one or more product
/// identifiers, each followed by zero or more comments", so a comment says something about the
/// product before it:
///
/// ```swift
/// let userAgent = try UserAgent(Product(name: "Example", version: "1.0"), [.comment("iOS 18")])
/// // Example/1.0 (iOS 18)
/// ```
public enum ProductOrComment: Hashable, Sendable {
    /// A product identifier, such as `libwww/2.17b3` (§10.1.5).
    case product(Product)
    /// A comment's text (RFC 9110 §5.6.5): what its parentheses enclose, each quoted-pair read as
    /// the character after the backslash, and a nested comment kept with its parentheses. The
    /// comment `(KHTML, like Gecko)` is `.comment("KHTML, like Gecko")`.
    ///
    /// The text may hold any character but a control character other than a horizontal tab,
    /// since a comment can carry tabs, spaces, visible ASCII characters and obs-text (§5.6.5),
    /// and every character beyond ASCII is sent as obs-text, its UTF-8 bytes.
    case comment(String)
}

extension ProductOrComment {
    /// Whether a field can send the element: every comment's text holds only bytes a comment can
    /// carry, a horizontal tab, a space, a visible character or obs-text (RFC 9110 §5.6.5).
    var isWellFormed: Bool {
        switch self {
        case .product: true
        case let .comment(text): text.utf8.allSatisfy(\.isQuotable)
        }
    }

    /// The element as it is sent: a product as `name/version`, a comment in parentheses with
    /// only `(`, `)` and `\` escaped (RFC 9110 §5.6.4).
    var fieldValue: String {
        switch self {
        case let .product(product): product.fieldValue
        case let .comment(text): text.comment
        }
    }

    /// The value of a `User-Agent` or `Server` field of `product` then `rest`, each separated
    /// by a single SP, the form RFC 9110 §5.6.3 has a sender generate RWS in.
    static func fieldValue(_ product: Product, _ rest: [ProductOrComment]) -> String {
        ([product.fieldValue] + rest.map(\.fieldValue)).joined(separator: " ")
    }

    /// Reads a `User-Agent` or `Server` field value, `product *( RWS ( product / comment ) )`
    /// (RFC 9110 §10.1.5, §10.2.4), with OWS around it (§5.5).
    static func fieldParser() -> some Parser<Substring.UTF8View, (Product, [ProductOrComment])> {
        Parse {
            OptionalWhitespace()
            ProductsAndComments()
            OptionalWhitespace()
        }
    }
}

/// Reads `product *( RWS ( product / comment ) )` (RFC 9110 §10.1.5, §10.2.4): the first product,
/// then each product or comment after it, in order.
///
/// Whitespace not followed by a product or a comment is left unread, for the caller's grammar:
/// OWS at the end of the field, or an error.
private struct ProductsAndComments: Parser {
    // Each element after the first starts with RWS, and a product starts with a tchar and a
    // comment with `(`, so this looks past the whitespace at the next byte and runs the one rule
    // it begins, rather than a `Many` of `OneOf` that ends on a thrown failure: that throws and
    // catches a parsing error at the end of every field, and once per element for the
    // alternative tried first, which on Linux costs microseconds a byte test doesn't.
    func parse(_ input: inout Substring.UTF8View) throws -> (Product, [ProductOrComment]) {
        let product = try ProductIdentifier().parse(&input)
        var rest: [ProductOrComment] = []
        while input.first?.isWhitespace == true {
            var remainder = input
            try RequiredWhitespace().parse(&remainder)
            switch remainder.first {
            case UInt8(ascii: "("):
                rest.append(.comment(try Comment().parse(&remainder)))
            case let byte? where byte.isTokenCharacter:
                rest.append(.product(try ProductIdentifier().parse(&remainder)))
            default:
                return (product, rest)
            }
            input = remainder
        }
        return (product, rest)
    }
}
