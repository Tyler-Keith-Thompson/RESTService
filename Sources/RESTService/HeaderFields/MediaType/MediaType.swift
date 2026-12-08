import HTTPTypes
internal import Parsing

/// The value of a `Content-Type` header field (RFC 9110 §8.3): a media type, its type and
/// subtype, and the parameters after them, such as `application/json; charset=utf-8`.
///
/// Read it from a response with `HTTPFields.value(_:)`, and set it on a request with
/// `HTTPFields.setValue(_:)`:
///
/// ```swift
/// let mediaType = try response.headerFields.value(MediaType.self)
/// request.headerFields.setValue(MediaType.applicationJSON)
/// ```
///
/// Equality follows RFC 9110 §8.3.1: the type, the subtype and parameter names compare
/// case-insensitively, a `charset` value does too (§8.3.2), and every other parameter value
/// compares exactly. Parameter order doesn't matter, as RFC 2045 §5.1 and RFC 6838 §4.3 attach no
/// meaning to it, so `text/plain;a=1;b=2` equals `text/plain;b=2;a=1`. ``parameters`` keeps the
/// order they were written in, which is the order ``fieldValue`` sends.
///
/// Read from a field whose bytes aren't all UTF-8, a value holds its text as ISO-8859-1, compares
/// unequal to the same text read from UTF-8, and is sent as the bytes it was read from, as
/// `HTTPFieldValue` describes.
public struct MediaType: HTTPFieldValue {
    /// Whether the value was read as ISO-8859-1 text from a field whose bytes aren't all UTF-8;
    /// only `init(isoLatin1FieldValue:context:)` sets it.
    var isISOLatin1 = false

    /// The top-level type, such as `application`, as it was written.
    public let type: String
    /// The subtype, such as `json`, as it was written.
    public let subtype: String
    /// The parameters, in the order they were written, no two with the same name.
    public let parameters: [Parameter]

    /// A media type of `type`, `subtype` and `parameters`.
    ///
    /// - Parameters:
    ///   - type: The top-level type, a token (RFC 9110 §5.6.2).
    ///   - subtype: The subtype, a token.
    ///   - parameters: The parameters, in the order they are sent; none by default.
    /// - Throws: ``MalformedMediaType`` when `type` or `subtype` is not a token, or two
    ///   parameters have the same name, compared case-insensitively. RFC 6838 §4.3 makes a
    ///   parameter given more than once an error.
    /// - Complexity: O(*n*) on average, where *n* is the length of `type`, `subtype` and the
    ///   parameters' names in UTF-8.
    public init(type: String, subtype: String, parameters: [Parameter] = []) throws(MalformedMediaType) {
        guard type.utf8.isToken, subtype.utf8.isToken, parameters.hasDistinctNames else { throw MalformedMediaType() }
        self.init(uncheckedType: type, subtype: subtype, parameters: parameters)
    }

    /// A media type whose parts the caller has already checked.
    init(uncheckedType type: String, subtype: String, parameters: [Parameter]) {
        self.type = type
        self.subtype = subtype
        self.parameters = parameters
    }

    /// The value of the parameter named `name`, compared case-insensitively, or `nil` when the
    /// media type has none by that name.
    ///
    /// ```swift
    /// let charset = mediaType[parameter: "charset"]
    /// ```
    ///
    /// - Parameter name: The parameter's name.
    /// - Complexity: O(*k*), where *k* is the number of parameters.
    public subscript(parameter name: String) -> String? {
        let name = name.asciiLowercased
        return parameters.first { $0.name.asciiLowercased == name }?.value
    }

    /// Whether the representation is JSON: `application/json`, or any media type whose subtype
    /// has the `+json` structured syntax suffix (RFC 6839 §3.1), such as
    /// `application/problem+json`.
    ///
    /// The type and subtype compare case-insensitively, and the parameters are not read.
    ///
    /// - Complexity: O(*n*), where *n* is the length of the type and subtype.
    public var isJSON: Bool {
        let subtype = subtype.asciiLowercased
        return (type.asciiLowercased == "application" && subtype == "json") || (subtype.count > 5 && subtype.hasSuffix("+json"))
    }

    /// `application/json`, with no parameters.
    ///
    /// RFC 8259 §11 registers it with no parameters, `charset` included, as §8.1 has JSON
    /// exchanged between systems encoded in UTF-8.
    public static let applicationJSON = MediaType(uncheckedType: "application", subtype: "json", parameters: [])

    /// `application/octet-stream`, with no parameters: arbitrary binary data (RFC 2046 §4.5.1),
    /// the media type RFC 9110 §8.3 lets a recipient assume for content without a
    /// `Content-Type`.
    public static let applicationOctetStream = MediaType(uncheckedType: "application", subtype: "octet-stream", parameters: [])

    /// `text/event-stream`, with no parameters: a stream of server-sent events (WHATWG HTML
    /// §9.2.5), which is always UTF-8.
    public static let textEventStream = MediaType(uncheckedType: "text", subtype: "event-stream", parameters: [])
}

extension MediaType {
    /// Parses a `Content-Type` field value: `type "/" subtype parameters` (RFC 9110 §8.3.1).
    ///
    /// The grammar is followed exactly:
    ///
    /// - The type and subtype are tokens (§5.6.2), with nothing between them and the `/`.
    /// - Each parameter is preceded by a `;`, with optional spaces and horizontal tabs (OWS,
    ///   §5.6.3) on both sides of it, and is `name=value` with no whitespace around the `=`
    ///   (§5.6.6).
    /// - A value is a token or a quoted-string (§5.6.4), which is read without its quotes, each
    ///   quoted-pair read as the character after the backslash. The two spellings of a token are
    ///   the same value, so `charset=utf-8` equals `charset="utf-8"`.
    /// - A `;` with no parameter after it, as in `text/plain;;charset=utf-8` or a trailing
    ///   `text/plain;`, is skipped: §5.6.6 makes the parameter after each `;` optional.
    /// - Spaces and tabs around the whole value are ignored.
    ///
    /// A value with a parameter given twice throws, its names compared case-insensitively, as RFC
    /// 6838 §4.3 makes that an error. So does a `Content-Type` field sent more than once, which
    /// `HTTPFields.value(_:)` hands in as one value joined with a comma: RFC 9110 §8.3
    /// defines the field as a singleton and warns that guessing which line to use, such as the
    /// last valid one, leads to interoperability and security problems.
    ///
    /// - Parameters:
    ///   - fieldValue: The field's value.
    ///   - context: Nothing; a media type's text is all parsing needs.
    /// - Throws: ``MalformedMediaType`` when `fieldValue` does not follow the grammar: a missing or
    ///   empty type or subtype, a character a token can't hold, a parameter with no `=` or no
    ///   value, an unterminated quoted-string, a backslash at its end or before a control
    ///   character, anything after the last parameter but whitespace, or a parameter given twice.
    /// - Complexity: O(*n*) on average, where *n* is the length of `fieldValue` in UTF-8.
    public init(_ fieldValue: String, context: Void = ()) throws(MalformedMediaType) {
        do {
            self = try Self.parser().parse(fieldValue)
        } catch {
            throw MalformedMediaType()
        }
    }

    /// The media type as it is sent: `type/subtype`, then `;name=value` for each parameter in
    /// order, a value quoted when it is not a token.
    ///
    /// Parameters follow their `;` with no space, the form RFC 9110 §8.3.1 prefers. A quoted
    /// value escapes only `"` and `\`, as §5.6.4 has a sender do.
    ///
    /// - Complexity: O(*n*), where *n* is the length of the result.
    public var fieldValue: String {
        parameters.reduce("\(type)/\(subtype)") { "\($0);\($1.fieldValue)" }
    }

    /// `Content-Type`.
    public static var fieldName: HTTPField.Name { .contentType }
}

extension MediaType {
    /// Whether the two media types were read from the same encoding and have the same type and
    /// subtype, compared case-insensitively, and the same parameters in any order, compared as
    /// ``MediaType/Parameter`` compares two.
    ///
    /// - Complexity: O(*n*) on average, where *n* is the length of both media types in UTF-8.
    public static func == (lhs: Self, rhs: Self) -> Bool {
        // Keyed by name, which is distinct within a media type, so the parameters compare in one
        // pass rather than each one searched for on the other side.
        lhs.isISOLatin1 == rhs.isISOLatin1
            && lhs.type.asciiLowercased == rhs.type.asciiLowercased
            && lhs.subtype.asciiLowercased == rhs.subtype.asciiLowercased
            && lhs.parameters.byName == rhs.parameters.byName
    }

    /// Hashes the media type so that media types equal under `==` hash alike: the encoding, the
    /// type and subtype lowercased, and the parameters by name, in any order.
    ///
    /// - Complexity: O(*n*), where *n* is the length of the media type in UTF-8.
    public func hash(into hasher: inout Hasher) {
        hasher.combine(isISOLatin1)
        hasher.combine(type.asciiLowercased)
        hasher.combine(subtype.asciiLowercased)
        // A dictionary's hash ignores its order, as its equality does.
        hasher.combine(parameters.byName)
    }
}

extension [MediaType.Parameter] {
    /// Whether no two parameters have the same name, compared case-insensitively.
    var hasDistinctNames: Bool {
        Set(map(\.name.asciiLowercased)).count == count
    }

    /// The parameters keyed by their names lowercased, as ``MediaType`` and ``MediaRange``
    /// compare and hash them.
    var byName: [String: MediaType.Parameter] {
        // Every initializer refuses a repeated name, so no key repeats; uniquingKeysWith only
        // spares the initializer a trap.
        Dictionary(map { ($0.name.asciiLowercased, $0) }, uniquingKeysWith: { first, _ in first })
    }
}

extension MediaType {
    /// Reads `type "/" subtype parameters`, with OWS around it, and fails when two parameters
    /// have the same name, compared case-insensitively. ``AcceptPatch`` reads a list of these.
    static func parser() -> some Parser<Substring.UTF8View, MediaType> {
        // media-type = type "/" subtype parameters (RFC 9110 §8.3.1), and
        // parameters = *( OWS ";" OWS [ parameter ] ) (§5.6.6).
        Parse { (type: String, subtype: String, parameters: [Parameter]) in
            MediaType(uncheckedType: type, subtype: subtype, parameters: parameters)
        } with: {
            OptionalWhitespace()
            Token()
            "/".utf8
            Token()
            Parameters()
            OptionalWhitespace()
        }
        // RFC 6838 §4.3 makes a parameter given more than once an error.
        .filter { (mediaType: MediaType) in mediaType.parameters.hasDistinctNames }
    }
}

extension MediaType.Parameter {
    /// Reads a parameter, `parameter-name "=" parameter-value`, with no whitespace around the `=`.
    fileprivate static func parser() -> some Parser<Substring.UTF8View, MediaType.Parameter> {
        // parameter = parameter-name "=" parameter-value, and parameter-value = ( token /
        // quoted-string ) (RFC 9110 §5.6.6).
        Parse { (name: String, value: String) in MediaType.Parameter(uncheckedName: name, value: value) } with: {
            Token()
            "=".utf8
            TokenOrQuotedString().map(\.text)
        }
    }
}

/// Reads a media type's parameters, `*( OWS ";" OWS [ parameter ] )` (RFC 9110 §5.6.6), leaving
/// out each `;` with no parameter after it.
private struct Parameters: Parser {
    // Each item starts with OWS and `;`, so this looks past the OWS for the `;` and stops when
    // there is none, rather than a `Many` that ends when an item fails: that would throw and
    // catch a parsing error after every media type, and after every `;` with no parameter, which
    // on Linux costs microseconds a byte test doesn't. For the same reason a parameter is read
    // only when a token character, which every parameter name starts with, follows the `;`. One
    // that doesn't start a parameter, or starts one that fails, fails the media type either way:
    // nothing that may follow a media type (the end of a Content-Type, or OWS and a comma in an
    // Accept-Patch list) starts with a token character.
    func parse(_ input: inout Substring.UTF8View) throws -> [MediaType.Parameter] {
        var parameters: [MediaType.Parameter] = []
        while true {
            var rest = input
            try OptionalWhitespace().parse(&rest)
            guard rest.first == UInt8(ascii: ";") else { return parameters }
            input = rest
            try ";".utf8.parse(&input)
            try OptionalWhitespace().parse(&input)
            if let byte = input.first, byte.isTokenCharacter {
                parameters.append(try MediaType.Parameter.parser().parse(&input))
            }
        }
    }
}

extension String {
    /// The string with ASCII letters lowercased and every other character left as it is, as
    /// HTTP's case-insensitive comparisons read text.
    var asciiLowercased: String {
        String(decoding: utf8.map { (0x41 ... 0x5A).contains($0) ? $0 + 0x20 : $0 }, as: UTF8.self)
    }
}

extension MediaType: ISOLatin1FlaggedFieldValue {
    /// Parses a `Content-Type` field value given as ISO-8859-1 text, read from bytes that aren't all
    /// UTF-8, as ``init(_:context:)`` does, and records that it was.
    ///
    /// - Parameters:
    ///   - fieldValue: The field's value, each byte as the character of the same number.
    ///   - context: Nothing; the field's text is all parsing needs.
    /// - Throws: ``MalformedMediaType`` when `fieldValue` is not a value of the field.
    public init(isoLatin1FieldValue fieldValue: String, context: Void = ()) throws(MalformedMediaType) {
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
