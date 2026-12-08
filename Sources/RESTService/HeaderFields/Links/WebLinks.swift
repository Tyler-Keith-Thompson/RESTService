import Foundation
import HTTPTypes
internal import Parsing

/// The value of a `Link` header field (RFC 8288 §3): typed links from the response's resource to
/// others, such as the pages of a paginated collection.
///
/// The field's references may be relative, so reading it takes the URL to resolve them against:
/// the URL the response came from, ``RESTServiceResponse/url``. ``url(for:)`` finds a target by
/// its relation type:
///
/// ```swift
/// let output = try await client.get(collection).execute()
/// let links = try output.response.headerFields.value(WebLinks.self, context: output.url)
/// let nextPage = links?.url(for: .next)
/// ```
///
/// After a redirect that is the URL the redirected request reached, not the one first asked for,
/// as RFC 3986 §5.1.3 makes the URI of the last request the base; without one it is the
/// request's target URL.
///
/// Equality compares the links in order.
///
/// Read from a field whose bytes aren't all UTF-8, a value holds its text as ISO-8859-1, compares
/// unequal to the same text read from UTF-8, and is sent as the bytes it was read from, as
/// `HTTPFieldValue` describes.
public struct WebLinks: HTTPFieldValue {
    /// Whether the value was read as ISO-8859-1 text from a field whose bytes aren't all UTF-8;
    /// only `init(isoLatin1FieldValue:context:)` sets it.
    var isISOLatin1 = false

    /// The link-values, in the order they were written.
    public let links: [WebLink]

    /// A `Link` value of `links`, sent in order.
    init(_ links: [WebLink]) {
        self.links = links
    }

    /// The target of the first link whose relation types include `relationType` and that has no
    /// `anchor`, or `nil` when there is none.
    ///
    /// ```swift
    /// let nextPage = links.url(for: .next)
    /// ```
    ///
    /// A link with an `anchor` has another context than the response's resource, and RFC 8288
    /// §3.2 doesn't let an application use it without that context, so this skips it; find it in
    /// ``links`` and read its ``WebLink/anchor``.
    ///
    /// - Parameter relationType: The relation type, compared case-insensitively.
    /// - Complexity: O(*n*), where *n* is the number of relation types across the links.
    public func url(for relationType: WebLink.RelationType) -> URL? {
        urls(for: relationType).first
    }

    /// The targets of every link whose relation types include `relationType` and that has no
    /// `anchor`, in the order they were written.
    ///
    /// A link with an `anchor` is skipped, as ``url(for:)`` says.
    ///
    /// - Parameter relationType: The relation type, compared case-insensitively.
    /// - Complexity: O(*n*), where *n* is the number of relation types across the links.
    public func urls(for relationType: WebLink.RelationType) -> [URL] {
        links.filter { $0.anchor == nil && $0.relationTypes.contains(relationType) }.map(\.target)
    }
}

extension WebLinks {
    /// Parses a `Link` field value, `#link-value` (RFC 8288 §3), resolving its references against
    /// `context`.
    ///
    /// The list is read as RFC 9110 §5.6.1.2 has a recipient read one: link-values separated by
    /// commas, with optional spaces and tabs around each, and empty elements skipped. A field on
    /// more than one line, joined with a comma, reads as one list, and a value with no links, such
    /// as an empty one, is the empty list. Each link-value is
    /// `"<" URI-Reference ">" *( OWS ";" OWS link-param )`:
    ///
    /// - The reference runs to the first `>`, so a comma or `;` inside it belongs to it. It
    ///   follows RFC 3986's grammar exactly and resolves as RFC 3986 §5.2 says, as
    ///   ``Location/init(_:context:)`` describes.
    /// - A link-param is `token BWS [ "=" BWS ( token / quoted-string ) ]`: whitespace is allowed
    ///   around the `=`, a value is read in either form (a quoted-string without its quotes, each
    ///   quoted-pair read as the character after the backslash), and one with no value reads as
    ///   the empty string. Names compare case-insensitively (§2.2), so `REL` is `rel`.
    /// - `rel` must be present (§3.3) and holds relation types separated by spaces, each a
    ///   registered name in any case or a URI. A `rel` after the first is ignored, as §3.3 says.
    /// - `anchor` holds a URI-reference, resolved like the target. An `anchor` after the first is
    ///   ignored, as RFC 8288 Appendix B.2 reads only the first.
    /// - A `media`, `title`, `title*` or `type` after the first of its name is ignored (§3.4.1).
    ///
    /// A malformed link-value makes the whole value throw rather than being skipped: the leniency
    /// RFC 9110 §5.6.1.2 asks of a recipient covers empty elements, not malformed ones, and a link
    /// quietly lost (a `next` page, say) is harder to notice than an error.
    ///
    /// - Parameters:
    ///   - fieldValue: The field's value.
    ///   - context: The URL to resolve the references against: the URL the response came from,
    ///     ``RESTServiceResponse/url``, which is the one a redirected request ended at
    ///     (RFC 3986 §5.1.3).
    /// - Throws: ``MalformedWebLink`` when `fieldValue` breaks the grammar: a link-value that
    ///   doesn't start with `<` or whose `>` is missing, a reference or `anchor` that isn't a
    ///   URI-reference, doesn't resolve to a URL with a scheme or gives an `http` or `https` URL a
    ///   userinfo (RFC 9110 §4.2.4, as ``Location/init(_:context:)`` says), a `;` with no
    ///   link-param after it, a name or value that isn't a token or a quoted-string, an
    ///   unterminated quoted-string, a missing `rel`, a `rel` that is empty, starts or ends with a
    ///   space, or holds a relation type that is neither a registered name nor a URI, or two
    ///   link-values with no comma between them.
    /// - Complexity: O(*n*), where *n* is the length of `fieldValue`, plus the resolution of each
    ///   reference.
    public init(_ fieldValue: String, context: URL) throws(MalformedWebLink) {
        let linkValues: [LinkValue]
        do {
            linkValues = try Self.parser().parse(fieldValue)
        } catch {
            throw MalformedWebLink()
        }
        self.init(try linkValues.map { linkValue throws(MalformedWebLink) in try WebLink(linkValue, resolvingAgainst: context) })
    }

    /// The value as it is sent: the link-values in order, separated by a comma and a space, the
    /// form RFC 9110 §5.6.1.1 has a sender generate.
    ///
    /// Each link-value is `<reference>`, then `; rel="…"`, `; anchor="…"` when it has an anchor,
    /// and its target attributes in order. The `rel` and `anchor` values and a `title` are always
    /// quoted, as RFC 8288 §3 notes senders do for interoperability, and any other value only when
    /// it is not a token.
    ///
    /// - Complexity: O(*n*), where *n* is the length of the result.
    public var fieldValue: String {
        links.map(\.fieldValue).joined(separator: ", ")
    }

    /// `Link`.
    public static var fieldName: HTTPField.Name {
        // "Link" is a token, the only thing `init?(_:)` checks, so the force unwrap can't fire.
        HTTPField.Name("Link")!
    }
}

extension WebLinks {
    /// A link-value as the grammar reads it: the reference between `<` and `>`, and each
    /// link-param's name, its value, a missing value read as the empty string, and whether the
    /// value was sent as a quoted-string.
    fileprivate struct LinkValue {
        let targetReference: String
        let parameters: [(name: String, value: (text: String, isQuoted: Bool))]
    }

    /// Reads `#link-value` in the recipient's list form (RFC 9110 §5.6.1.2), with OWS around it.
    ///
    /// Only the syntax is read here; what the parameters mean is checked once the whole value has
    /// parsed, so no meaning is undone by backtracking.
    fileprivate static func parser() -> some Parser<Substring.UTF8View, [LinkValue]> {
        // Link = #link-value, link-value = "<" URI-Reference ">" *( OWS ";" OWS link-param )
        // (RFC 8288 §3).
        CommaSeparatedList {
            Parse { (targetReference: Substring.UTF8View, parameters: [(String, (String, Bool))]) in
                // The bytes came from a String and only an ASCII byte ends them, so they are
                // still UTF-8.
                LinkValue(targetReference: String(decoding: targetReference, as: UTF8.self), parameters: parameters.map { (name: $0.0, value: (text: $0.1.0, isQuoted: $0.1.1)) })
            } with: {
                "<".utf8
                // The reference runs to the first `>`; its own grammar is checked when it
                // resolves.
                Prefix { (byte: UInt8) in byte != 0x3E }
                ">".utf8
                LinkParameters()
            }
        }
    }
}

/// Reads a link-value's `*( OWS ";" OWS link-param )` (RFC 8288 §3): each link-param's name, its
/// value, a missing value read as the empty string, and whether the value was sent as a
/// quoted-string.
private struct LinkParameters: Parser {
    // Each item starts with OWS and `;`, so this looks past the OWS for the `;` and stops when
    // there is none, rather than a `Many` that ends when an item fails: that would throw and catch
    // a parsing error after every link-value, which on Linux costs microseconds a byte test
    // doesn't. For the same reason it looks for the `=` rather than trying an `Optionally`. A `;`
    // with no link-param after it, or an `=` with no value, fails the link-value at once: a
    // `Many` or an `Optionally` would end the link-value before the `;` or the `=`, which nothing
    // that may follow a link-value (OWS and a comma, or the end) starts with, so the field failed
    // either way.
    func parse(_ input: inout Substring.UTF8View) throws -> [(String, (String, Bool))] {
        var parameters: [(String, (String, Bool))] = []
        while true {
            var rest = input
            try OptionalWhitespace().parse(&rest)
            guard rest.first == UInt8(ascii: ";") else { return parameters }
            input = rest
            try ";".utf8.parse(&input)
            try OptionalWhitespace().parse(&input)
            // link-param = token BWS [ "=" BWS ( token / quoted-string ) ] (RFC 8288 §3).
            let name = try Token().parse(&input)
            try OptionalWhitespace().parse(&input)
            guard input.first == UInt8(ascii: "=") else {
                parameters.append((name, ("", false)))
                continue
            }
            try "=".utf8.parse(&input)
            try OptionalWhitespace().parse(&input)
            // Which form was sent is kept: RFC 8187 §3.2.2 allows an ext-value only as a token.
            let (value, isQuoted) = try TokenOrQuotedString().parse(&input)
            parameters.append((name, (value, isQuoted)))
        }
    }
}

extension WebLink {
    /// The link `linkValue` describes, its references resolved against `base`.
    ///
    /// - Throws: ``MalformedWebLink`` when a reference doesn't resolve, `rel` is missing or
    ///   malformed, or `anchor` doesn't resolve.
    fileprivate init(_ linkValue: WebLinks.LinkValue, resolvingAgainst base: URL) throws(MalformedWebLink) {
        guard let target = URL(uriReference: linkValue.targetReference, resolvedAgainst: base) else { throw MalformedWebLink() }
        var relationTypes: [WebLink.RelationType]?
        var anchorReference: String?
        var anchor: URL?
        var targetAttributes: [WebLink.TargetAttribute] = []
        for (name, (value, isQuoted)) in linkValue.parameters {
            switch name.asciiLowercased {
            case "rel":
                guard relationTypes == nil else { continue }
                relationTypes = try value.relationTypes
            case "anchor":
                guard anchorReference == nil else { continue }
                guard let resolved = URL(uriReference: value, resolvedAgainst: base) else { throw MalformedWebLink() }
                anchorReference = value
                anchor = resolved
            case let singleton where WebLink.TargetAttribute.singletonNames.contains(singleton):
                guard !targetAttributes.contains(where: { $0.name.asciiLowercased == singleton }) else { continue }
                targetAttributes.append(WebLink.TargetAttribute(uncheckedName: name, value: value, isQuoted: isQuoted))
            default:
                targetAttributes.append(WebLink.TargetAttribute(uncheckedName: name, value: value, isQuoted: isQuoted))
            }
        }
        guard let relationTypes else { throw MalformedWebLink() }
        self.init(
            targetReference: linkValue.targetReference,
            target: target,
            relationTypes: relationTypes,
            anchorReference: anchorReference,
            anchor: anchor,
            targetAttributes: targetAttributes
        )
    }
}

extension WebLink.TargetAttribute {
    /// The target attributes RFC 8288 §3.4.1 allows once per link-value, ignoring later ones.
    fileprivate static let singletonNames: Set<String> = ["media", "title", "title*", "type"]
}

extension String {
    /// The value of a `rel` parameter read as `relation-type *( 1*SP relation-type )`
    /// (RFC 8288 §3.3).
    fileprivate var relationTypes: [WebLink.RelationType] {
        get throws(MalformedWebLink) {
            let names: [Substring.UTF8View]
            do {
                names = try RelationTypeNames().parse(self)
            } catch {
                throw MalformedWebLink()
            }
            return try names.map { name throws(MalformedWebLink) in try WebLink.RelationType(String(decoding: name, as: UTF8.self)) }
        }
    }
}

/// Reads `relation-type *( 1*SP relation-type )` (RFC 8288 §3.3) as the bytes of each
/// relation-type, a run of anything but a space; what each must be is checked once it is read.
private struct RelationTypeNames: Parser {
    // Each further name follows a space, so this looks for one and stops when there is none,
    // rather than a `Many` whose separator fails after the last name: that would throw and catch a
    // parsing error for every link's `rel`, which on Linux costs microseconds a byte test doesn't.
    // A space with no name after it throws, as the `End` after it would have.
    func parse(_ input: inout Substring.UTF8View) throws -> [Substring.UTF8View] {
        var names = [try Prefix(1...) { (byte: UInt8) in byte != 0x20 }.parse(&input)]
        while input.first == 0x20 {
            _ = try Prefix(1...) { (byte: UInt8) in byte == 0x20 }.parse(&input)
            names.append(try Prefix(1...) { (byte: UInt8) in byte != 0x20 }.parse(&input))
        }
        return names
    }
}

extension WebLinks: ISOLatin1FlaggedFieldValue {
    /// Parses a `Link` field value given as ISO-8859-1 text, read from bytes that aren't all
    /// UTF-8, as ``init(_:context:)`` does, and records that it was.
    ///
    /// - Parameters:
    ///   - fieldValue: The field's value, each byte as the character of the same number.
    ///   - context: The URL the response came from, which relative references resolve against.
    /// - Throws: ``MalformedWebLink`` when `fieldValue` is not a value of the field.
    public init(isoLatin1FieldValue fieldValue: String, context: URL) throws(MalformedWebLink) {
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
