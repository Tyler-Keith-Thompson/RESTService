import HTTPTypes
internal import Parsing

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
///
/// Read from a field whose bytes aren't all UTF-8, a tag holds its opaque tag as ISO-8859-1 text,
/// as `HTTPFieldValue` describes, and keeps the bytes it was read from: it is sent as those
/// bytes, in an `ETag` field, in an ``IfMatch`` or ``IfNoneMatch`` list a caller makes of it, or in
/// an ``IfRange``, and
/// both comparisons and equality compare those bytes. So the byte 0xE9 read as `é` compares
/// unequal to `é` read from UTF-8, which came as C3 A9.
public struct EntityTag: HTTPFieldValue {
    /// Whether the tag was read as ISO-8859-1 text from a field whose bytes aren't all UTF-8;
    /// only `init(isoLatin1FieldValue:context:)` and the lists' reading set it.
    var isISOLatin1 = false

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
        !isWeak && !other.isWeak && opaqueTagBytes.elementsEqual(other.opaqueTagBytes)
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
        opaqueTagBytes.elementsEqual(other.opaqueTagBytes)
    }

    // An opaque tag is octets (RFC 9110 §8.8.3), so comparisons use the bytes the tag came as, or
    // is sent as: a tag read as ISO-8859-1 and one read as UTF-8 match exactly when the server
    // sent the same bytes, whatever text each reads as.
    /// The opaque tag's bytes: its ISO-8859-1 bytes when it was read as ISO-8859-1, else its UTF-8.
    var opaqueTagBytes: [UInt8] {
        isISOLatin1 ? opaqueTag.isoLatin1Bytes : Array(opaqueTag.utf8)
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
    /// `HTTPFields.value(_:)` hands in joined with a comma, throws. A tag taken from
    /// elsewhere, such as a JSON body, parses the same way.
    ///
    /// - Parameters:
    ///   - fieldValue: The field's value.
    ///   - context: Nothing; an entity tag's text is all parsing needs.
    /// - Throws: ``MalformedEntityTag`` when `fieldValue` is not one entity tag.
    /// - Complexity: O(*n*), where *n* is the length of `fieldValue` in UTF-8.
    public init(_ fieldValue: String, context: Void = ()) throws(MalformedEntityTag) {
        do {
            self = try Parse {
                OptionalWhitespace()
                Self.parser()
                OptionalWhitespace()
            }
            .parse(fieldValue)
        } catch {
            throw MalformedEntityTag()
        }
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
        lhs.isWeak == rhs.isWeak && lhs.opaqueTagBytes == rhs.opaqueTagBytes
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(isWeak)
        hasher.combine(opaqueTagBytes)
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
        do {
            return try Parse {
                OptionalWhitespace()
                // `*` is no entity-tag's first byte, so at most one alternative reads past it.
                OneOf {
                    Parse(input: Substring.UTF8View.self, [EntityTag]?.none) { "*".utf8 }
                    CommaSeparatedList { EntityTag.parser() }.map(Optional.some)
                }
                OptionalWhitespace()
            }
            .parse(fieldValue)
        } catch {
            throw MalformedEntityTag()
        }
    }

    /// The tags as a list field value, each followed by a comma and a space but the last, the
    /// form RFC 9110 §5.6.1.1 has a sender generate; empty for no tags.
    var listFieldValue: String {
        map(\.fieldValue).joined(separator: ", ")
    }

    /// The bytes of ``listFieldValue``, each tag as the bytes it was read from, or `nil` when no
    /// tag was read as ISO-8859-1, so the list is sent as its UTF-8.
    var isoLatin1ListFieldValueBytes: [UInt8]? {
        guard contains(where: \.isISOLatin1) else { return nil }
        var bytes: [UInt8] = []
        for (index, entityTag) in enumerated() {
            if index > 0 { bytes.append(contentsOf: ", ".utf8) }
            if entityTag.isWeak { bytes.append(contentsOf: "W/".utf8) }
            bytes.append(UInt8(ascii: "\""))
            bytes.append(contentsOf: entityTag.opaqueTagBytes)
            bytes.append(UInt8(ascii: "\""))
        }
        return bytes
    }

    /// The tags read as ISO-8859-1 text, each marked so.
    var readAsISOLatin1: [EntityTag] {
        map { entityTag in
            var entityTag = entityTag
            entityTag.isISOLatin1 = true
            return entityTag
        }
    }
}

extension EntityTag {
    /// Reads an entity-tag: `W/` or nothing, then a double quote, etagc up to the next double
    /// quote, and that quote.
    fileprivate static func parser() -> some Parser<Substring.UTF8View, EntityTag> {
        // entity-tag = [ weak ] opaque-tag, weak = %s"W/", opaque-tag = DQUOTE *etagc DQUOTE
        // (RFC 9110 §8.8.3). There is no quoted-pair: a backslash is an etagc like any other.
        Parse { (isWeak: Bool, opaqueTag: Substring.UTF8View) in
            // The bytes came from a String and only whole ASCII bytes delimit them, so they are
            // still UTF-8.
            EntityTag(uncheckedOpaqueTag: String(decoding: opaqueTag, as: UTF8.self), isWeak: isWeak)
        } with: {
            Optionally { "W/".utf8 }.map { $0 != nil }
            "\"".utf8
            Prefix { (byte: UInt8) in byte.isEntityTagCharacter }
            "\"".utf8
        }
    }
}

extension UInt8 {
    /// Whether the byte is etagc: `!`, any visible ASCII character from `#` on, or obs-text
    /// (RFC 9110 §8.8.3).
    fileprivate var isEntityTagCharacter: Bool {
        self == 0x21 || (0x23 ... 0x7E).contains(self) || self >= 0x80
    }
}

extension EntityTag: ISOLatin1FlaggedFieldValue {
    /// Parses an `ETag` field value given as ISO-8859-1 text, read from bytes that aren't all
    /// UTF-8, as ``init(_:context:)`` does, and records that it was.
    ///
    /// - Parameters:
    ///   - fieldValue: The field's value, each byte as the character of the same number.
    ///   - context: Nothing; the field's text is all parsing needs.
    /// - Throws: ``MalformedEntityTag`` when `fieldValue` is not a value of the field.
    public init(isoLatin1FieldValue fieldValue: String, context: Void = ()) throws(MalformedEntityTag) {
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
