import HTTPTypes

/// The value of a `Content-Type` header field (RFC 9110 §8.3): a media type, its type and
/// subtype, and the parameters after them, such as `application/json; charset=utf-8`.
///
/// Read it from a response with ``HTTPTypes/HTTPFields/value(_:)``, and set it on a request with
/// ``HTTPTypes/HTTPFields/setValue(_:)``:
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
public struct MediaType: HTTPFieldValue {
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
    /// - Complexity: O(*n* + *k*²), where *n* is the length of `type` and `subtype` in UTF-8 and
    ///   *k* the number of parameters.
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
    /// ``HTTPTypes/HTTPFields/value(_:)`` hands in as one value joined with a comma: RFC 9110 §8.3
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
    /// - Complexity: O(*n* + *k*²), where *n* is the length of `fieldValue` in UTF-8 and *k* the
    ///   number of parameters.
    public init(_ fieldValue: String, context: Void = ()) throws(MalformedMediaType) {
        var scanner = Scanner(Array(fieldValue.utf8))
        scanner.skipOptionalWhitespace()
        let type = try scanner.token()
        try scanner.expect(.slash)
        let subtype = try scanner.token()
        var parameters: [Parameter] = []
        while true {
            scanner.skipOptionalWhitespace()
            guard !scanner.isAtEnd else { break }
            try scanner.expect(.semicolon)
            scanner.skipOptionalWhitespace()
            guard let next = scanner.peek, next != .semicolon else { continue }
            let name = try scanner.token()
            try scanner.expect(.equals)
            let value = scanner.peek == .quotationMark ? try scanner.quotedString() : try scanner.token()
            parameters.append(Parameter(uncheckedName: name, value: value))
        }
        guard parameters.hasDistinctNames else { throw MalformedMediaType() }
        self.init(uncheckedType: type, subtype: subtype, parameters: parameters)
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
    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.type.asciiLowercased == rhs.type.asciiLowercased
            && lhs.subtype.asciiLowercased == rhs.subtype.asciiLowercased
            && lhs.parameters.count == rhs.parameters.count
            // Names are distinct, so equal counts and every parameter found on the other side
            // make the two sets equal.
            && lhs.parameters.allSatisfy(rhs.parameters.contains)
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(type.asciiLowercased)
        hasher.combine(subtype.asciiLowercased)
        // Sorted by name, so the hash ignores order as equality does; names are distinct, so the
        // order is total.
        for parameter in parameters.sorted(by: { $0.name.asciiLowercased < $1.name.asciiLowercased }) {
            hasher.combine(parameter)
        }
    }
}

extension [MediaType.Parameter] {
    /// Whether no two parameters have the same name, compared case-insensitively.
    fileprivate var hasDistinctNames: Bool {
        Set(map(\.name.asciiLowercased)).count == count
    }
}

extension MediaType {
    /// Reads a media type's grammar from its bytes, front to back.
    fileprivate struct Scanner {
        let bytes: [UInt8]
        var position = 0

        init(_ bytes: [UInt8]) {
            self.bytes = bytes
        }

        var isAtEnd: Bool { position == bytes.count }

        var peek: UInt8? { isAtEnd ? nil : bytes[position] }

        /// Skips spaces and horizontal tabs (OWS, RFC 9110 §5.6.3).
        mutating func skipOptionalWhitespace() {
            while let byte = peek, byte == .space || byte == .horizontalTab { position += 1 }
        }

        /// Consumes `byte`, or throws when the next byte is anything else.
        mutating func expect(_ byte: UInt8) throws(MalformedMediaType) {
            guard peek == byte else { throw MalformedMediaType() }
            position += 1
        }

        /// Reads one or more tchar (RFC 9110 §5.6.2).
        mutating func token() throws(MalformedMediaType) -> String {
            let start = position
            while let byte = peek, byte.isTokenCharacter { position += 1 }
            guard position > start else { throw MalformedMediaType() }
            return String(decoding: bytes[start ..< position], as: UTF8.self)
        }

        /// Reads a quoted-string (RFC 9110 §5.6.4), starting at its opening quote, and returns
        /// its text with each quoted-pair replaced by the byte after the backslash.
        mutating func quotedString() throws(MalformedMediaType) -> String {
            try expect(.quotationMark)
            var value: [UInt8] = []
            while true {
                guard let byte = peek else { throw MalformedMediaType() }
                position += 1
                switch byte {
                case .quotationMark:
                    // Only ASCII backslashes were dropped from bytes that were UTF-8, so these
                    // still are.
                    return String(decoding: value, as: UTF8.self)
                case .backslash:
                    guard let escaped = peek, escaped.isQuotedPairCharacter else { throw MalformedMediaType() }
                    position += 1
                    value.append(escaped)
                default:
                    guard byte.isQuotedTextCharacter else { throw MalformedMediaType() }
                    value.append(byte)
                }
            }
        }
    }
}

extension UInt8 {
    fileprivate static let horizontalTab: UInt8 = 0x09
    fileprivate static let space: UInt8 = 0x20
    fileprivate static let quotationMark: UInt8 = 0x22
    fileprivate static let slash: UInt8 = 0x2F
    fileprivate static let semicolon: UInt8 = 0x3B
    fileprivate static let equals: UInt8 = 0x3D
    fileprivate static let backslash: UInt8 = 0x5C

    /// Whether the byte is a tchar: a letter, a digit, or one of the fifteen symbols RFC 9110
    /// §5.6.2 lists, every visible ASCII character but its delimiters.
    var isTokenCharacter: Bool {
        switch self {
        case 0x30 ... 0x39, 0x41 ... 0x5A, 0x61 ... 0x7A: true
        case 0x21, 0x23, 0x24, 0x25, 0x26, 0x27, 0x2A, 0x2B, 0x2D, 0x2E, 0x5E, 0x5F, 0x60, 0x7C, 0x7E: true
        default: false
        }
    }

    /// Whether the byte is qdtext: a horizontal tab, a space, a visible character but `"` and
    /// `\`, or obs-text (RFC 9110 §5.6.4).
    fileprivate var isQuotedTextCharacter: Bool {
        self == .horizontalTab || self == .space || self == 0x21 || (0x23 ... 0x5B).contains(self) || (0x5D ... 0x7E).contains(self) || self >= 0x80
    }

    /// Whether the byte may follow a backslash in a quoted-pair: a horizontal tab, a space, a
    /// visible character or obs-text (RFC 9110 §5.6.4).
    fileprivate var isQuotedPairCharacter: Bool {
        self == .horizontalTab || self == .space || (0x21 ... 0x7E).contains(self) || self >= 0x80
    }
}

extension String.UTF8View {
    /// Whether the text is a token: one or more tchar (RFC 9110 §5.6.2).
    var isToken: Bool { !isEmpty && allSatisfy(\.isTokenCharacter) }
}

extension String {
    /// The string with ASCII letters lowercased and every other character left as it is, as
    /// HTTP's case-insensitive comparisons read text.
    var asciiLowercased: String {
        String(decoding: utf8.map { (0x41 ... 0x5A).contains($0) ? $0 + 0x20 : $0 }, as: UTF8.self)
    }
}
