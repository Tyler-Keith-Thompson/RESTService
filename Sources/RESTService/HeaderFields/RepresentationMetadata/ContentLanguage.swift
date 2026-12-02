import HTTPTypes
internal import Parsing

/// The value of a `Content-Language` header field (RFC 9110 §8.5): the natural languages of the
/// representation's intended audience, in the order they were listed.
///
/// RFC 9110 §8.5 defines it:
///
/// > `Content-Language = #language-tag`
///
/// and says what a list and an absent field mean:
///
/// > If no Content-Language is specified, the default is that the content is intended for all
/// > language audiences.
/// >
/// > Multiple languages MAY be listed for content that is intended for multiple audiences.
///
/// So no field at all reads as `nil`, content for every audience:
///
/// ```swift
/// let languages = try output.response.headerFields.value(ContentLanguage.self)?.tags
/// ```
///
/// Each tag is a well-formed ``LanguageTag`` and compares as one, ignoring case. Equality compares
/// the tags in order.
public struct ContentLanguage: HTTPFieldValue {
    /// The language tags, in the order they were written, a tag listed twice kept twice.
    public let tags: [LanguageTag]

    /// A `Content-Language` value of `tags`, sent in order.
    ///
    /// - Parameter tags: The language tags. An empty list sends an empty field value.
    public init(_ tags: [LanguageTag]) {
        self.tags = tags
    }
}

extension ContentLanguage {
    /// Parses a `Content-Language` field value, `#language-tag` (RFC 9110 §8.5).
    ///
    /// Each element is a well-formed language tag (RFC 5646 §2.1, §2.2.9), kept as it was
    /// written. The list is read as §5.6.1.2 has a recipient read one: elements separated by
    /// commas, with optional spaces and tabs around each, and empty elements skipped. A field on
    /// more than one line, joined with a comma, reads as one list, in order. A value with no
    /// elements, such as an empty one, is the empty list.
    ///
    /// - Parameters:
    ///   - fieldValue: The field's value.
    ///   - context: Nothing; the field's text is all parsing needs.
    /// - Throws: ``MalformedRepresentationMetadata`` when an element is not a well-formed language
    ///   tag (such as `en_GB`, `i-foo`, a subtag of nine characters, or a singleton with no
    ///   subtag after it), or two tags have no comma between them.
    /// - Complexity: O(*n*), where *n* is the length of `fieldValue` in UTF-8.
    public init(_ fieldValue: String, context: Void = ()) throws(MalformedRepresentationMetadata) {
        do {
            // Content-Language = #language-tag (RFC 9110 §8.5), in §5.6.1.2's recipient list
            // form. The string overload of parse appends End(), so a byte after the list that is
            // not a comma throws. `#` allows no elements at all (§5.6.1), so an empty value
            // parses, to no tags.
            self.init(try CommaSeparatedList { LanguageTag.parser() }.parse(fieldValue))
        } catch {
            throw MalformedRepresentationMetadata()
        }
    }

    /// The value as it is sent: the tags in order, as written, separated by a comma and a space,
    /// the form RFC 9110 §5.6.1.1 has a sender generate; empty for no tags.
    ///
    /// - Complexity: O(*n*), where *n* is the length of the result.
    public var fieldValue: String {
        tags.map(\.fieldValue).joined(separator: ", ")
    }

    /// `Content-Language`.
    public static var fieldName: HTTPField.Name { .contentLanguage }
}
