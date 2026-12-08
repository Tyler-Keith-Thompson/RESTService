import HTTPTypes
internal import Parsing

/// The value of a `Cache-Control` header field (RFC 9111 §5.2): a list of directives for the caches
/// along a request's or a response's path, such as `max-age=60, must-revalidate`.
///
/// Read it from a response with `HTTPFields.value(_:)`, and set it on a request with
/// `HTTPFields.setValue(_:)`:
///
/// ```swift
/// let maxAge = try response.headerFields.value(CacheControl.self)?.maxAge
/// request.headerFields.setValue(CacheControl([.noCache()]))
/// ```
///
/// The value only reads and writes the directives; deciding what a cache does with them is left to
/// the cache. ``directives`` keeps them in the order they were written, a directive given more than
/// once included, so a cache can use the first occurrence or treat the response as stale, the two
/// choices RFC 9111 §4.2.1 offers, and a value forwarded unchanged loses nothing. Equality compares
/// the directives in order.
///
/// Read from a field whose bytes aren't all UTF-8, a value holds its text as ISO-8859-1, compares
/// unequal to the same text read from UTF-8, and is sent as the bytes it was read from, as
/// `HTTPFieldValue` describes.
public struct CacheControl: HTTPFieldValue {
    /// Whether the value was read as ISO-8859-1 text from a field whose bytes aren't all UTF-8;
    /// only `init(isoLatin1FieldValue:context:)` sets it.
    var isISOLatin1 = false

    /// The directives, in the order they were written.
    public let directives: [Directive]

    /// A `Cache-Control` value of `directives`, sent in order.
    ///
    /// - Parameter directives: The directives. An empty list sends an empty field value, which the
    ///   list grammar allows.
    public init(_ directives: [Directive]) {
        self.directives = directives
    }

    /// The first `max-age` directive's number of seconds, or `nil` when there is none.
    ///
    /// The first, as RFC 9111 §4.2.1 has a cache use the first occurrence of a directive given more
    /// than once. A `max-age` whose argument is not delta-seconds is an ``Directive/extension(_:)``
    /// and isn't read here; §4.2.1 encourages a cache to treat such a response as stale.
    ///
    /// - Complexity: O(*k*), where *k* is the number of directives.
    public var maxAge: UInt64? {
        for case .maxAge(let seconds) in directives { return seconds }
        return nil
    }
}

extension CacheControl {
    /// Parses a `Cache-Control` field value, `#cache-directive` (RFC 9111 §5.2).
    ///
    /// The list is read as RFC 9110 §5.6.1.2 has a recipient read one: directives separated by
    /// commas, with optional spaces and tabs around each, and empty elements such as
    /// `no-store, ,max-age=5,` skipped. A field on more than one line, joined with a comma, reads
    /// as one list, and a value with no directives, such as an empty one, is the empty list. Each
    /// directive is `token [ "=" ( token / quoted-string ) ]`, with no whitespace around the `=`:
    ///
    /// - A directive's name is compared case-insensitively (§5.2), so `Max-Age=5` is
    ///   ``Directive/maxAge(_:)``.
    /// - An argument is read in either form, as §5.2 has a recipient accept both, so
    ///   `max-age="5"` is `max-age=5`. A quoted-string is read without its quotes, each
    ///   quoted-pair read as the character after the backslash (RFC 9110 §5.6.4).
    /// - Delta-seconds greater than 2147483648 (2^31) reads as 2^31, as RFC 9111 §1.2.2 has a
    ///   recipient read a value too large to represent.
    /// - A directive RFC 9111 doesn't define, or one it defines with an argument its definition
    ///   doesn't allow, is kept as an ``Directive/extension(_:)`` (see ``Directive``).
    ///
    /// - Parameters:
    ///   - fieldValue: The field's value.
    ///   - context: Nothing; the field's text is all parsing needs.
    /// - Throws: ``MalformedCacheControl`` when `fieldValue` breaks the list grammar: a name or
    ///   an argument that is not a token or a quoted-string, an `=` with nothing after it,
    ///   whitespace around an `=`, an unterminated quoted-string, a backslash at its end or before
    ///   a control character, or two directives with no comma between them.
    /// - Complexity: O(*n*), where *n* is the length of `fieldValue` in UTF-8.
    public init(_ fieldValue: String, context: Void = ()) throws(MalformedCacheControl) {
        do {
            self.init(try Self.parser().parse(fieldValue))
        } catch {
            throw MalformedCacheControl()
        }
    }

    /// The value as it is sent: the directives in order, separated by a comma and a space, the
    /// form RFC 9110 §5.6.1.1 has a sender generate.
    ///
    /// Each directive is sent as ``Directive`` describes: its name in lowercase, delta-seconds in
    /// the token form, and field names in a quoted-string.
    ///
    /// - Complexity: O(*n*), where *n* is the length of the result.
    public var fieldValue: String {
        directives.map(\.fieldValue).joined(separator: ", ")
    }

    /// `Cache-Control`.
    public static var fieldName: HTTPField.Name { .cacheControl }
}

extension CacheControl {
    /// Reads `#cache-directive` in the recipient's list form (RFC 9110 §5.6.1.2), with OWS around
    /// it.
    fileprivate static func parser() -> some Parser<Substring.UTF8View, [Directive]> {
        // Cache-Control = #cache-directive, and
        // cache-directive = token [ "=" ( token / quoted-string ) ] (RFC 9111 §5.2).
        CommaSeparatedList {
            Parse { (name: String, argument: Directive.Argument?) in Directive(name: name, argument: argument) } with: {
                Token()
                DirectiveArgument()
            }
        }
    }
}

/// Reads a cache-directive's `[ "=" ( token / quoted-string ) ]` (RFC 9111 §5.2): the argument
/// and whether it was a quoted-string, or `nil` when no `=` follows the name.
private struct DirectiveArgument: Parser {
    // This looks for the `=` rather than an `Optionally` that throws and catches a parsing error
    // for every directive without an argument, which on Linux costs microseconds a byte test
    // doesn't. An `=` with no token or quoted-string after it fails the directive at once: an
    // `Optionally` would end the directive before the `=`, which no list separator starts with,
    // so the field failed either way.
    func parse(_ input: inout Substring.UTF8View) throws -> CacheControl.Directive.Argument? {
        guard input.first == UInt8(ascii: "=") else { return nil }
        try "=".utf8.parse(&input)
        let (value, isQuoted) = try TokenOrQuotedString().parse(&input)
        return CacheControl.Directive.Argument(value: value, isQuoted: isQuoted)
    }
}

extension CacheControl: ISOLatin1FlaggedFieldValue {
    /// Parses a `Cache-Control` field value given as ISO-8859-1 text, read from bytes that aren't all
    /// UTF-8, as ``init(_:context:)`` does, and records that it was.
    ///
    /// - Parameters:
    ///   - fieldValue: The field's value, each byte as the character of the same number.
    ///   - context: Nothing; the field's text is all parsing needs.
    /// - Throws: ``MalformedCacheControl`` when `fieldValue` is not a value of the field.
    public init(isoLatin1FieldValue fieldValue: String, context: Void = ()) throws(MalformedCacheControl) {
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
