import HTTPTypes
internal import Parsing

/// The value of a `User-Agent` header field (RFC 9110 §10.1.5): the software that sent a request,
/// as products, most significant first, each followed by comments.
///
/// RFC 9110 §10.1.5 defines it:
///
/// > `User-Agent = product *( RWS ( product / comment ) )`
/// >
/// > The User-Agent field value consists of one or more product identifiers, each followed by
/// > zero or more comments (Section 5.6.5), which together identify the user agent software and
/// > its significant subproducts. By convention, the product identifiers are listed in decreasing
/// > order of their significance for identifying the user agent software.
///
/// So a value holds its first ``Product`` apart from the rest, and can't be made without one:
///
/// ```swift
/// let userAgent = try UserAgent(Product(name: "Example", version: "2.4"), [
///     .comment("iOS 18.1; arm64"),
///     .product(Product(name: "RESTService", version: "1.0")),
/// ])
/// request.headerFields.setValue(userAgent)
/// // User-Agent: Example/2.4 (iOS 18.1; arm64) RESTService/1.0
/// ```
///
/// Equality compares the elements in order, products exactly and comments by their text.
///
/// Read from a field whose bytes aren't all UTF-8, a value holds its text as ISO-8859-1, compares
/// unequal to the same text read from UTF-8, and is sent as the bytes it was read from, as
/// `HTTPFieldValue` describes.
public struct UserAgent: HTTPFieldValue {
    /// Whether the value was read as ISO-8859-1 text from a field whose bytes aren't all UTF-8;
    /// only `init(isoLatin1FieldValue:context:)` sets it.
    var isISOLatin1 = false

    /// The first product, which identifies the user agent.
    public let product: Product
    /// What follows ``product``, in order: the comments on it, then its subproducts, each followed
    /// by its own comments.
    public let rest: [ProductOrComment]

    /// A `User-Agent` value of `product`, then `rest`.
    ///
    /// - Parameters:
    ///   - product: The first product, which identifies the user agent.
    ///   - rest: The products and comments after it, in order.
    /// - Throws: ``MalformedContextField`` when a comment in `rest` holds a control character
    ///   other than a horizontal tab, which no comment can carry (RFC 9110 §5.6.5).
    /// - Complexity: O(*n*), where *n* is the length of the comments' text in UTF-8.
    public init(_ product: Product, _ rest: [ProductOrComment] = []) throws(MalformedContextField) {
        guard rest.allSatisfy(\.isWellFormed) else { throw MalformedContextField() }
        self.product = product
        self.rest = rest
    }

    /// Every element in order: ``product``, then ``rest``.
    public var elements: [ProductOrComment] { [.product(product)] + rest }
}

extension UserAgent {
    /// Parses a `User-Agent` field value, `product *( RWS ( product / comment ) )` (RFC 9110
    /// §10.1.5).
    ///
    /// The value starts with a product, `name` or `name/version`, each a token. Each element after
    /// it is a product or a comment (§5.6.5), with one or more spaces or tabs before it, and
    /// spaces and tabs around the whole value are ignored. A comment reads as its text, with each
    /// quoted-pair read as the character after the backslash (§5.6.4) and a nested comment kept
    /// with its parentheses, so `(a \(b\) c)` and `(a (b) c)` both read as `a (b) c`. Comments
    /// nest at most 32 deep.
    ///
    /// The field takes a single value, so a `User-Agent` field on more than one line, which
    /// `HTTPFields.value(_:context:)` hands in joined with a comma and a space,
    /// throws: a comma is neither a token's character nor a comment.
    ///
    /// - Parameters:
    ///   - fieldValue: The field's value.
    ///   - context: Nothing; the field's text is all parsing needs.
    /// - Throws: ``MalformedContextField`` when `fieldValue` doesn't start with a product, when an
    ///   element isn't a product or a comment, when two elements have no space or tab between
    ///   them, as in `a/1(b)`, or when a comment isn't closed, holds a control character other
    ///   than a horizontal tab, or nests more than 32 deep.
    /// - Complexity: O(*n*), where *n* is the length of `fieldValue` in UTF-8.
    public init(_ fieldValue: String, context: Void = ()) throws(MalformedContextField) {
        do {
            // User-Agent = product *( RWS ( product / comment ) ) (RFC 9110 §10.1.5), with OWS
            // around a field value (§5.5). The string overload of parse appends End().
            let (product, rest) = try ProductOrComment.fieldParser().parse(fieldValue)
            self.product = product
            self.rest = rest
        } catch {
            throw MalformedContextField()
        }
    }

    /// The value as it is sent: the elements in order, separated by a single space, the form
    /// RFC 9110 §5.6.3 has a sender generate RWS in; each comment in parentheses, escaping only
    /// `(`, `)` and `\`, as §5.6.4 has a sender do.
    ///
    /// - Complexity: O(*n*), where *n* is the length of the result.
    public var fieldValue: String {
        ProductOrComment.fieldValue(product, rest)
    }

    /// `User-Agent`.
    public static var fieldName: HTTPField.Name { .userAgent }
}

extension UserAgent: ISOLatin1FlaggedFieldValue {
    /// Parses a `User-Agent` field value given as ISO-8859-1 text, read from bytes that aren't all
    /// UTF-8, as ``init(_:context:)`` does, and records that it was.
    ///
    /// - Parameters:
    ///   - fieldValue: The field's value, each byte as the character of the same number.
    ///   - context: Nothing; the field's text is all parsing needs.
    /// - Throws: ``MalformedContextField`` when `fieldValue` is not a value of the field.
    public init(isoLatin1FieldValue fieldValue: String, context: Void = ()) throws(MalformedContextField) {
        try self.init(flaggingISOLatin1FieldValue: fieldValue, context: context)
    }

    /// The value's serialized text as ISO-8859-1 bytes, for a value read as ISO-8859-1, or `nil`
    /// for any other.
    ///
    /// - Complexity: O(*n*), where *n* is the length of ``fieldValue``.
    public var isoLatin1FieldValueBytes: [UInt8]? {
        flaggedISOLatin1FieldValueBytes
    }
}
