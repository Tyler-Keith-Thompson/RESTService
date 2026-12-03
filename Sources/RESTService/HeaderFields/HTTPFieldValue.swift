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
///
/// A field value can hold bytes from 0x80 up, obs-text, which RFC 9110 §5.5 has a recipient
/// "treat ... as opaque data". When they are UTF-8, a value reads as the text they spell. When a
/// field's bytes aren't all UTF-8, a `String` can't hold them, so a type whose grammar carries
/// obs-text (a quoted-string, a comment or an entity tag) reads the field as ISO-8859-1 text
/// instead: each byte is the character of the same number, so the byte 0xE9 reads as `é`. Such a
/// value compares unequal to the same text read from UTF-8, as the two came as different bytes,
/// and ``HTTPTypes/HTTPFields/setValue(_:)`` sends it as the bytes it was read from. A caller who
/// writes its ``fieldValue`` into `HTTPFields` by hand sends that text's UTF-8 instead. The
/// whole field reads one way, so a field whose lines mix UTF-8 with other bytes reads as
/// ISO-8859-1 throughout. The types that read this way are ``MediaType``, ``AcceptPatch``,
/// ``Accept``, ``Authorization``, ``ProxyAuthorization``, ``WWWAuthenticate``,
/// ``ProxyAuthenticate``, ``AuthenticationInfo``, ``ProxyAuthenticationInfo``, ``CacheControl``,
/// ``WebLinks``, ``UserAgent``, ``Server``, ``EntityTag``, ``IfMatch``, ``IfNoneMatch``,
/// ``IfRange`` and ``LastEventID``; other types get each byte that isn't UTF-8 as U+FFFD. A value a caller makes
/// is always text sent as UTF-8.
///
/// Whether such bytes arrive at all is the transport's: each transport's documentation says.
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
    ///
    /// For a value read from a field whose bytes aren't all UTF-8, this is its ISO-8859-1 text,
    /// whose UTF-8 differs from the bytes it was read from;
    /// ``HTTPTypes/HTTPFields/setValue(_:)`` sends those bytes instead.
    var fieldValue: String { get }
}
