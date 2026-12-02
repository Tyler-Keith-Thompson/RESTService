import HTTPTypes
internal import Parsing

/// The value of a `Content-Encoding` header field (RFC 9110 §8.4): the content codings applied to
/// a representation, in the order they were applied.
///
/// RFC 9110 §8.4 defines it:
///
/// > `Content-Encoding = #content-coding`
///
/// and says how a sender lists the codings:
///
/// > If one or more encodings have been applied to a representation, the sender that applied the
/// > encodings MUST generate a Content-Encoding header field that lists the content codings in
/// > the order in which they were applied.
///
/// So the last coding in ``codings`` is the first to undo:
///
/// ```swift
/// let codings = try output.response.headerFields.value(ContentEncoding.self)?.codings ?? []
/// let isGzipped = codings == [.gzip]
/// ```
///
/// Each coding compares as ``ContentCoding`` compares two, so `x-gzip` reads as ``ContentCoding/gzip``.
/// The value only reads and writes the codings; decoding the content is up to the caller.
/// Equality compares the codings in order.
public struct ContentEncoding: HTTPFieldValue {
    /// The content codings, in the order they were applied, a coding listed twice kept twice.
    public let codings: [ContentCoding]

    /// A `Content-Encoding` value of `codings`, sent in order.
    ///
    /// - Parameter codings: The content codings, in the order they were applied. An empty list
    ///   sends an empty field value.
    public init(_ codings: [ContentCoding]) {
        self.codings = codings
    }
}

extension ContentEncoding {
    /// Parses a `Content-Encoding` field value, `#content-coding` (RFC 9110 §8.4).
    ///
    /// Each element is a content coding, a token (§8.4.1), kept as it was written. The list is
    /// read as §5.6.1.2 has a recipient read one: elements separated by commas, with optional
    /// spaces and tabs around each, and empty elements skipped. A field on more than one line,
    /// joined with a comma, reads as one list, in order. A value with no elements, such as an
    /// empty one, is the empty list.
    ///
    /// - Parameters:
    ///   - fieldValue: The field's value.
    ///   - context: Nothing; the field's text is all parsing needs.
    /// - Throws: ``MalformedRepresentationMetadata`` when an element is not a token, or two
    ///   codings have no comma between them.
    /// - Complexity: O(*n*), where *n* is the length of `fieldValue` in UTF-8.
    public init(_ fieldValue: String, context: Void = ()) throws(MalformedRepresentationMetadata) {
        do {
            // Content-Encoding = #content-coding (RFC 9110 §8.4), in §5.6.1.2's recipient list
            // form. The string overload of parse appends End(), so a byte after the list that is
            // not a comma throws. `#` allows no elements at all (§5.6.1), so an empty value
            // parses, to no codings.
            self.init(try CommaSeparatedList { ContentCoding.parser() }.parse(fieldValue))
        } catch {
            throw MalformedRepresentationMetadata()
        }
    }

    /// The value as it is sent: the codings in order, as written, separated by a comma and a
    /// space, the form RFC 9110 §5.6.1.1 has a sender generate; empty for no codings.
    ///
    /// - Complexity: O(*n*), where *n* is the length of the result.
    public var fieldValue: String {
        codings.map(\.name).joined(separator: ", ")
    }

    /// `Content-Encoding`.
    public static var fieldName: HTTPField.Name { .contentEncoding }
}
