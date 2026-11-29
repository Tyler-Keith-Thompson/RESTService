import HTTPTypes

/// An entity tag (RFC 9110 §8.8.3): an opaque validator a server sends in a response's `ETag`
/// field, strong by default or marked weak with `W/`, such as `"xyzzy"` or `W/"xyzzy"`.
///
/// Read it from a response's `ETag` field, and send it back in ``IfMatch`` to change the resource
/// only if it is still that representation, or in ``IfNoneMatch`` to revalidate a stored copy:
///
/// ```swift
/// if let entityTag = try response.headerFields.value(EntityTag.self) {
///     request.headerFields.setValue(IfNoneMatch.entityTags([entityTag]))
/// }
/// ```
///
/// RFC 9110 §8.8.3.2 compares entity tags in two ways. ``strongly(matches:)`` is the strong
/// comparison, which a server uses for `If-Match`, and ``weakly(matches:)`` the weak comparison,
/// which it uses for `If-None-Match`. Equality is neither: two values are equal when their opaque
/// tags have the same bytes and both are weak or both strong, so `W/"1"` equals `W/"1"` though the
/// strong comparison doesn't match them.
public struct EntityTag: HTTPFieldValue {
    /// The opaque tag's characters, without the double quotes around them: any visible ASCII
    /// character but `"`, and any character beyond ASCII (RFC 9110's etagc). It may be empty.
    public let opaqueTag: String
    /// Whether the tag is weak, sent with the `W/` prefix: a validator that might not change for
    /// every change to the representation's data (RFC 9110 §8.8.1).
    public let isWeak: Bool

    /// An entity tag of `opaqueTag`, weak or strong.
    ///
    /// - Parameters:
    ///   - opaqueTag: The characters between the quotes, which may be empty.
    ///   - isWeak: Whether the tag is weak; strong by default, as in RFC 9110 §8.8.3.
    /// - Throws: ``MalformedEntityTag`` when `opaqueTag` holds a character an opaque-tag can't:
    ///   a double quote, a space, or any other control or whitespace character in ASCII.
    /// - Complexity: O(*n*), where *n* is the length of `opaqueTag` in UTF-8.
    public init(opaqueTag: String, isWeak: Bool = false) throws(MalformedEntityTag) {
        guard opaqueTag.utf8.allSatisfy(\.isEntityTagCharacter) else { throw MalformedEntityTag() }
        self.init(uncheckedOpaqueTag: opaqueTag, isWeak: isWeak)
    }

    /// An entity tag whose opaque tag the caller has already checked.
    init(uncheckedOpaqueTag opaqueTag: String, isWeak: Bool) {
        self.opaqueTag = opaqueTag
        self.isWeak = isWeak
    }

    /// Whether this tag and `other` match under RFC 9110 §8.8.3.2's strong comparison: neither is
    /// weak, and their opaque tags match character by character.
    ///
    /// A server compares an ``IfMatch`` field's tags this way (RFC 9110 §13.1.1), so a weak tag
    /// never satisfies an `If-Match` condition.
    ///
    /// - Parameter other: The tag to compare with.
    /// - Returns: `true` when both are strong and their opaque tags have the same bytes.
    /// - Complexity: O(*n*), where *n* is the length of the shorter opaque tag in UTF-8.
    public func strongly(matches other: EntityTag) -> Bool {
        !isWeak && !other.isWeak && opaqueTag.utf8.elementsEqual(other.opaqueTag.utf8)
    }

    /// Whether this tag and `other` match under RFC 9110 §8.8.3.2's weak comparison: their opaque
    /// tags match character by character, whether either or both are weak.
    ///
    /// A cache or server compares an ``IfNoneMatch`` field's tags this way (RFC 9110 §13.1.2).
    ///
    /// - Parameter other: The tag to compare with.
    /// - Returns: `true` when the opaque tags have the same bytes.
    /// - Complexity: O(*n*), where *n* is the length of the shorter opaque tag in UTF-8.
    public func weakly(matches other: EntityTag) -> Bool {
        opaqueTag.utf8.elementsEqual(other.opaqueTag.utf8)
    }
}

extension EntityTag {
    /// Parses an `ETag` field value: an entity-tag, `[ W/ ] DQUOTE *etagc DQUOTE`
    /// (RFC 9110 §8.8.3).
    ///
    /// The grammar is followed exactly:
    ///
    /// - The weakness indicator is `W/`, case-sensitive, so `w/"a"` throws.
    /// - Between the quotes is any visible ASCII character but `"`, or any character beyond
    ///   ASCII; a space, a tab or another control character throws.
    /// - There is no escaping: a backslash is an ordinary character, so `"a\"b"` is the tag `a\`
    ///   followed by a stray `b`, and throws.
    /// - Spaces and tabs around the whole value are ignored, and anything else after the closing
    ///   quote throws.
    ///
    /// The field takes a single entity tag, so an `ETag` field on more than one line, which
    /// ``HTTPTypes/HTTPFields/value(_:)`` hands in joined with a comma, throws. A tag taken from
    /// elsewhere, such as a JSON body, parses the same way.
    ///
    /// - Parameters:
    ///   - fieldValue: The field's value.
    ///   - context: Nothing; an entity tag's text is all parsing needs.
    /// - Throws: ``MalformedEntityTag`` when `fieldValue` is not one entity tag.
    /// - Complexity: O(*n*), where *n* is the length of `fieldValue` in UTF-8.
    public init(_ fieldValue: String, context: Void = ()) throws(MalformedEntityTag) {
        var scanner = Scanner(Array(fieldValue.utf8))
        scanner.skipOptionalWhitespace()
        let entityTag = try scanner.entityTag()
        scanner.skipOptionalWhitespace()
        guard scanner.isAtEnd else { throw MalformedEntityTag() }
        self = entityTag
    }

    /// The tag as it is sent: the opaque tag in double quotes, after `W/` when it is weak.
    ///
    /// - Complexity: O(*n*), where *n* is the length of ``opaqueTag``.
    public var fieldValue: String {
        "\(isWeak ? "W/" : "")\"\(opaqueTag)\""
    }

    /// `ETag`.
    public static var fieldName: HTTPField.Name { .eTag }
}

extension EntityTag {
    // Bytes rather than `String`'s `==`, which treats canonically equivalent Unicode as equal: RFC
    // 9110 §8.8.3.2 matches opaque tags character by character, and an entity tag is octets.
    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.isWeak == rhs.isWeak && lhs.opaqueTag.utf8.elementsEqual(rhs.opaqueTag.utf8)
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(isWeak)
        hasher.combine(opaqueTag.utf8.count)
        for byte in opaqueTag.utf8 { hasher.combine(byte) }
    }
}

extension [EntityTag] {
    /// Parses the field value of `If-Match` or `If-None-Match`, `"*" / #entity-tag`
    /// (RFC 9110 §13.1.1, §13.1.2), giving `nil` for `*`.
    ///
    /// The list is read as RFC 9110 §5.6.1.2 has a recipient read one: elements separated by
    /// commas with optional whitespace around each, empty elements skipped. A comma inside an
    /// opaque tag belongs to the tag.
    ///
    /// - Throws: ``MalformedEntityTag`` when an element is not an entity tag, two elements have no
    ///   comma between them, or `*` appears with anything but whitespace.
    static func entityTagsOrAny(_ fieldValue: String) throws(MalformedEntityTag) -> [EntityTag]? {
        var scanner = EntityTag.Scanner([UInt8](fieldValue.utf8))
        scanner.skipOptionalWhitespace()
        if scanner.peek == .asterisk {
            scanner.advance()
            scanner.skipOptionalWhitespace()
            guard scanner.isAtEnd else { throw MalformedEntityTag() }
            return nil
        }
        var entityTags: [EntityTag] = []
        while true {
            scanner.skipOptionalWhitespace()
            guard let next = scanner.peek else { break }
            if next == .comma {
                scanner.advance()
                continue
            }
            try entityTags.append(scanner.entityTag())
            scanner.skipOptionalWhitespace()
            guard !scanner.isAtEnd else { break }
            try scanner.expect(.comma)
        }
        return entityTags
    }

    /// The tags as a list field value, each followed by a comma and a space but the last, the
    /// form RFC 9110 §5.6.1.1 has a sender generate; empty for no tags.
    var listFieldValue: String {
        map(\.fieldValue).joined(separator: ", ")
    }
}

extension EntityTag {
    /// Reads entity tags from a field value's bytes, front to back.
    fileprivate struct Scanner {
        let bytes: [UInt8]
        var position = 0

        init(_ bytes: [UInt8]) {
            self.bytes = bytes
        }

        var isAtEnd: Bool { position == bytes.count }

        var peek: UInt8? { isAtEnd ? nil : bytes[position] }

        mutating func advance() { position += 1 }

        /// Skips spaces and horizontal tabs (OWS, RFC 9110 §5.6.3).
        mutating func skipOptionalWhitespace() {
            while let byte = peek, byte == .space || byte == .horizontalTab { advance() }
        }

        /// Consumes `byte`, or throws when the next byte is anything else.
        mutating func expect(_ byte: UInt8) throws(MalformedEntityTag) {
            guard peek == byte else { throw MalformedEntityTag() }
            advance()
        }

        /// Reads an entity-tag: `W/` or nothing, then a double quote, etagc up to the next double
        /// quote, and that quote.
        mutating func entityTag() throws(MalformedEntityTag) -> EntityTag {
            let isWeak = peek == .capitalW
            if isWeak {
                advance()
                try expect(.slash)
            }
            try expect(.quotationMark)
            let start = position
            while let byte = peek, byte != .quotationMark {
                guard byte.isEntityTagCharacter else { throw MalformedEntityTag() }
                advance()
            }
            let end = position
            try expect(.quotationMark)
            // The bytes came from a String and only whole ASCII bytes delimit them, so they are
            // still UTF-8.
            return EntityTag(uncheckedOpaqueTag: String(decoding: bytes[start ..< end], as: UTF8.self), isWeak: isWeak)
        }
    }
}

extension UInt8 {
    fileprivate static let horizontalTab: UInt8 = 0x09
    fileprivate static let space: UInt8 = 0x20
    fileprivate static let quotationMark: UInt8 = 0x22
    fileprivate static let asterisk: UInt8 = 0x2A
    fileprivate static let comma: UInt8 = 0x2C
    fileprivate static let slash: UInt8 = 0x2F
    fileprivate static let capitalW: UInt8 = 0x57

    /// Whether the byte is etagc: `!`, any visible ASCII character from `#` on, or obs-text
    /// (RFC 9110 §8.8.3).
    fileprivate var isEntityTagCharacter: Bool {
        self == 0x21 || (0x23 ... 0x7E).contains(self) || self >= 0x80
    }
}
