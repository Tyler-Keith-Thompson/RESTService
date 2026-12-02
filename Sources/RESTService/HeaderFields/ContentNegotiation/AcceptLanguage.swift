import HTTPTypes
internal import Parsing

/// The value of an `Accept-Language` header field (RFC 9110 §12.5.4): the natural languages a user
/// agent prefers in a response, each with its weight, in the order they were listed.
///
/// RFC 9110 §12.5.4 defines it:
///
/// > `Accept-Language = #( language-range [ weight ] )`
/// >
/// > `language-range = <language-range, see [RFC4647], Section 2.1>`
/// >
/// > Each language-range can be given an associated quality value representing an estimate of
/// > the user's preference for the languages specified by that range, as defined in
/// > Section 12.4.2.
///
/// ```swift
/// let english = try LanguageRange(subtags: ["en"])
/// let british = try LanguageRange(subtags: ["en", "GB"])
/// request.headerFields.setValue(try AcceptLanguage([
///     AcceptLanguage.Preference(languageRange: british, quality: QualityValue(thousandths: 1000)),
///     AcceptLanguage.Preference(languageRange: english, quality: QualityValue(thousandths: 700)),
/// ]))
/// ```
///
/// §12.5.4 has a user agent that gives the user no control over the languages send no
/// `Accept-Language` at all, so set one only from the user's own settings. The value only reads
/// and writes the preferences; matching languages against them (RFC 4647 §3) is up to the caller.
/// Equality compares the preferences in order, each language range as ``LanguageRange``
/// compares two.
public struct AcceptLanguage: HTTPFieldValue {
    /// The preferences, in the order they were written, a language range listed twice kept twice.
    public let preferences: [Preference]

    /// An `Accept-Language` value of `preferences`, sent in order.
    ///
    /// - Parameter preferences: The preferences. An empty list sends an empty field value.
    public init(_ preferences: [Preference]) {
        self.preferences = preferences
    }
}

extension AcceptLanguage {
    /// Parses an `Accept-Language` field value, `#( language-range [ weight ] )` (RFC 9110
    /// §12.5.4).
    ///
    /// Each element is a basic language range (RFC 4647 §2.1), `*` or one to eight letters
    /// followed by any number of `-` and one to eight letters and digits, optionally followed by
    /// a weight: `;q=` with optional spaces and tabs around the `;`, the `q` in either case, and
    /// a qvalue (§12.4.2). An element with no weight has a weight of 1. The list is read as
    /// §5.6.1.2 has a recipient read one: elements separated by commas, with optional spaces and
    /// tabs around each, and empty elements skipped. A field on more than one line, joined with a
    /// comma, reads as one list.
    ///
    /// A value with no elements, such as an empty one, is the empty list. RFC 9110 gives an empty
    /// `Accept-Language` no meaning of its own.
    ///
    /// - Parameters:
    ///   - fieldValue: The field's value.
    ///   - context: Nothing; the field's text is all parsing needs.
    /// - Throws: ``MalformedContentNegotiation`` when an element is not a basic language range
    ///   (such as `en_GB`, a subtag of nine characters, or `*-GB`), a `;` after it isn't followed
    ///   by `q=` and a qvalue (such as `q=1.5`, `q=.5` or `q=0.0001`), or two elements have no
    ///   comma between them.
    /// - Complexity: O(*n*), where *n* is the length of `fieldValue` in UTF-8.
    public init(_ fieldValue: String, context: Void = ()) throws(MalformedContentNegotiation) {
        do {
            // Accept-Language = #( language-range [ weight ] ) (RFC 9110 §12.5.4), in
            // §5.6.1.2's recipient list form. The string overload of parse appends End(), so a
            // byte after the list that is not a comma throws. `#` allows no elements at all
            // (§5.6.1), so an empty value parses, to no preferences.
            self.init(try CommaSeparatedList { Preference.parser() }.parse(fieldValue))
        } catch {
            throw MalformedContentNegotiation()
        }
    }

    /// The value as it is sent: the preferences in order, separated by a comma and a space, the
    /// form RFC 9110 §5.6.1.1 has a sender generate, each `q` left out when it is 1; empty for
    /// no preferences.
    ///
    /// - Complexity: O(*n*), where *n* is the length of the result.
    public var fieldValue: String {
        preferences.map(\.fieldValue).joined(separator: ", ")
    }

    /// `Accept-Language`.
    public static var fieldName: HTTPField.Name { .acceptLanguage }
}
