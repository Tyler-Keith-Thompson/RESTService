import HTTPTypes

/// A header field's value as a type: the field's name, how its value parses from the text a
/// message carries, and how it serializes back.
///
/// A conforming type reads one field. ``HTTPTypes/HTTPFields/value(_:context:)`` finds that field
/// among a message's fields and parses it:
///
/// ```swift
/// let retryAfter = try response.headerFields.value(RetryAfter.self, context: receivedAt)
/// ```
///
/// A field on more than one line reaches ``init(_:context:)`` as one value, its lines joined with
/// a comma and a space. That is how RFC 9110 §5.3 combines the lines of a list-valued field: a
/// recipient "MAY combine multiple field lines within a field section that have the same field
/// name into one field line ... separated by a comma (",") and optional whitespace". The type's
/// grammar decides what that means: a list-valued field parses the list, and a field that takes a
/// single value throws, as the joined text is not one value.
///
/// ``MediaType`` is one that throws. RFC 9110 §8.3 warns that `Content-Type` "is sometimes
/// incorrectly generated multiple times, resulting in a combined field value that appears to be a
/// list", and that recipients who use "the last syntactically valid member of the list" risk
/// "interoperability and security issues". So a `Content-Type` on more than one line, or written
/// as a list on one, throws ``MalformedMediaType`` rather than picking a member, even when every
/// member is the same.
///
/// Two fields are joined differently. `Cookie` lines are joined with a semicolon and a space, the
/// separator of its own grammar. `Set-Cookie` lines are joined with a comma and a space like any
/// other, but RFC 9110 §5.3 notes that `Set-Cookie` "does not use the list syntax" and "cannot be
/// combined into a single field value", and a cookie's `Expires` date holds a comma of its own, so
/// the joined text can't be split back into its lines. A type for `Set-Cookie` parses one line at
/// a time instead, from `headerFields[values: .setCookie]`, rather than through
/// ``HTTPTypes/HTTPFields/value(_:context:)``.
public protocol HTTPFieldValue: Hashable, Sendable {
    /// What parsing needs besides the field's text, such as when the message arrived; `Void` for a
    /// field whose text is all it needs.
    associatedtype Context = Void
    /// The error parsing throws for a value the field's grammar rejects.
    associatedtype Failure: Error

    /// The name of the field this type reads.
    static var fieldName: HTTPField.Name { get }

    /// Parses a value of the field.
    ///
    /// - Parameters:
    ///   - fieldValue: The field's value, its lines joined with a comma and a space when it is on
    ///     more than one (a semicolon and a space for `Cookie`).
    ///   - context: What parsing needs besides `fieldValue`.
    /// - Throws: ``Failure`` when `fieldValue` is not a value of the field.
    init(_ fieldValue: String, context: Context) throws(Failure)

    /// The value as it is sent, which parses back to the same value.
    var fieldValue: String { get }
}
