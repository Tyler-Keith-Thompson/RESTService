import Foundation
internal import Parsing

/// One link-value of a `Link` header field (RFC 8288 §3): a target, the relation types that link
/// the context to it, the context when an `anchor` changes it, and the target's attributes.
///
/// A link-value with several relation types is that many links sharing the context, the target
/// and the attributes (§3.3). ``WebLinks`` reads a whole field, and its
/// ``WebLinks/url(for:)`` finds a target by relation type.
///
/// Equality compares every part, in order: the references as written, their resolved URLs, the
/// relation types (case-insensitively), and the target attributes (names case-insensitively,
/// values exactly).
public struct WebLink: Hashable, Sendable {
    /// The target's URI-reference as it was written between `<` and `>`.
    public let targetReference: String
    /// The link target (§3.1): ``targetReference`` resolved against the base URL the field was
    /// read with (RFC 3986 §5).
    public let target: URL
    /// The relation types of the first `rel` parameter, in order; never empty. A `rel` after the
    /// first is ignored, as RFC 8288 §3.3 has a parser do.
    public let relationTypes: [RelationType]
    /// The first `anchor` parameter's URI-reference as it was written, or `nil` when the link has
    /// none.
    public let anchorReference: String?
    /// The link context the `anchor` parameter sets (§3.2): ``anchorReference`` resolved against
    /// the base URL the field was read with, or `nil` when the link has no `anchor`, and so has
    /// the representation's URL as its context.
    public let anchor: URL?
    /// Every link-param but `rel` and `anchor`, in the order they were written. A `media`,
    /// `title`, `title*` or `type` after the first of its name is dropped, as RFC 8288 §3.4.1 has
    /// a parser ignore it; `hreflang` and extension attributes are kept however many there are.
    public let targetAttributes: [TargetAttribute]

    /// A link-value whose parts the caller has already checked.
    init(targetReference: String, target: URL, relationTypes: [RelationType], anchorReference: String?, anchor: URL?, targetAttributes: [TargetAttribute]) {
        self.targetReference = targetReference
        self.target = target
        self.relationTypes = relationTypes
        self.anchorReference = anchorReference
        self.anchor = anchor
        self.targetAttributes = targetAttributes
    }

    /// The value of the target attribute named `name`, compared case-insensitively: the first
    /// `name*` attribute decoded (RFC 8187 §3.2), or the first `name` attribute when there is no
    /// `name*` or it can't be decoded; `nil` when there is neither.
    ///
    /// ```swift
    /// let mediaType = link[targetAttribute: "type"]
    /// ```
    ///
    /// RFC 8288 §3.4.2 has an application treat `name` and `name*` as one attribute and use
    /// `name*`, and lets it fall back to `name` when decoding fails. A `name*` decodes when its
    /// character encoding is `UTF-8` in any case, its language tag holds only letters, digits and
    /// `-`, and its value is attr-char and percent-encoded octets that are UTF-8, sent as a token:
    /// RFC 8187 §3.2.2 doesn't allow a quoted-string there, so one sent quoted never decodes.
    /// The language is not returned. A `name` that itself ends in `*` gives that attribute's
    /// value as it was written, still encoded.
    ///
    /// - Parameter name: The attribute's name.
    /// - Complexity: O(*n*), where *n* is the length of the target attributes.
    public subscript(targetAttribute name: String) -> String? {
        let name = name.asciiLowercased
        guard !name.hasSuffix("*") else { return value(named: name) }
        let extended = targetAttributes.first { $0.name.asciiLowercased == name + "*" }
        return extended.flatMap { $0.isQuotedExtendedValue ? nil : $0.value.decodedExtendedValue } ?? value(named: name)
    }

    /// The link's title: the `title*` attribute decoded (RFC 8187 §3.2), or the `title` attribute
    /// when there is no `title*` or it can't be decoded; `nil` when there is neither.
    ///
    /// The same as `self[targetAttribute: "title"]`, which says when a `title*` decodes.
    ///
    /// - Complexity: O(*n*), where *n* is the length of the target attributes.
    public var title: String? {
        self[targetAttribute: "title"]
    }

    /// The value of the first target attribute whose name, lowercased, is `lowercasedName`.
    private func value(named lowercasedName: String) -> String? {
        targetAttributes.first { $0.name.asciiLowercased == lowercasedName }?.value
    }
}

extension WebLink {
    /// The link-value as it is sent: `<reference>`, then `rel`, the `anchor` when there is one,
    /// and the target attributes in order, each after a `;` and a space.
    ///
    /// The `rel` and `anchor` values and a `title` are always quoted, as RFC 8288 §3 notes senders
    /// do for interoperability; any other value is quoted only when it is not a token.
    var fieldValue: String {
        var text = "<\(targetReference)>; rel=\(relationTypes.map(\.name).joined(separator: " ").quotedString)"
        if let anchorReference { text += "; anchor=\(anchorReference.quotedString)" }
        for attribute in targetAttributes { text += "; \(attribute.fieldValue)" }
        return text
    }
}

extension String {
    /// The text of an RFC 8187 §3.2 ext-value, `charset "'" [ language ] "'" value-chars`, decoded,
    /// or `nil` when its charset is not UTF-8 or it doesn't follow the grammar.
    fileprivate var decodedExtendedValue: String? {
        // value-chars = *( pct-encoded / attr-char ) (§3.2.1); a malformed pct-encoded is left to
        // the decoding below.
        let extendedValue = Parse(input: Substring.UTF8View.self) {
            Prefix { (byte: UInt8) in byte != UInt8(ascii: "'") }
            "'".utf8
            Skip { Prefix { (byte: UInt8) in byte.isLanguageTagCharacter } }
            "'".utf8
            Prefix { (byte: UInt8) in byte.isAttributeCharacter || byte == UInt8(ascii: "%") }
        }
        guard let (charset, value) = try? extendedValue.parse(self),
              String(decoding: charset, as: UTF8.self).asciiLowercased == "utf-8" else { return nil }
        // Foundation's decoding gives `nil` for a `%` without two hexadecimal digits after it and
        // for octets that aren't UTF-8. RFC 8187 leaves non-decodable octets to the recipient, and
        // falling back to `title` beats replacement characters in a label.
        return String(decoding: value, as: UTF8.self).removingPercentEncoding
    }
}

extension UInt8 {
    /// Whether the byte may appear in a language tag (RFC 5646 §2.1): a letter, a digit or `-`.
    fileprivate var isLanguageTagCharacter: Bool {
        (0x41 ... 0x5A).contains(self) || (0x61 ... 0x7A).contains(self) || (0x30 ... 0x39).contains(self) || self == UInt8(ascii: "-")
    }

    /// Whether the byte is an attr-char (RFC 8187 §3.2.1): a token character but `*`, `'` and `%`.
    fileprivate var isAttributeCharacter: Bool {
        isTokenCharacter && self != UInt8(ascii: "*") && self != UInt8(ascii: "'") && self != UInt8(ascii: "%")
    }
}
