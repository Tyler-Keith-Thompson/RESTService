import HTTPTypes

/// A header field's value as a type: the field's name, how its value parses from the text a
/// message carries, and how it serializes back.
///
/// A conforming type reads one field. ``HTTPTypes/HTTPFields/value(_:context:)`` finds that field
/// among a message's fields and parses it:
///
/// ```swift
/// let retryAfter = try response.httpResponse.headerFields.value(RetryAfter.self, context: receivedAt)
/// ```
///
/// A field on more than one line reaches ``init(_:context:)`` as one value, its lines joined with
/// a comma and a space, which is how RFC 9110 §5.3 combines the lines of a list-valued field. The
/// type's grammar decides what that means: a list-valued field parses the list, and a field that
/// takes a single value throws, as the joined text is not one value.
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
    ///     more than one.
    ///   - context: What parsing needs besides `fieldValue`.
    /// - Throws: ``Failure`` when `fieldValue` is not a value of the field.
    init(_ fieldValue: String, context: Context) throws(Failure)

    /// The value as it is sent, which parses back to the same value.
    var fieldValue: String { get }
}
