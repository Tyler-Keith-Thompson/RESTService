import HTTPTypes
internal import Parsing

/// The value of an `Allow` header field (RFC 9110 §10.2.1): the methods the target resource
/// advertises as supported, in the order the server listed them.
///
/// RFC 9110 §10.2.1 defines it:
///
/// > The "Allow" header field lists the set of methods advertised as supported by the target
/// > resource. The purpose of this field is strictly to inform the recipient of valid request
/// > methods associated with the resource.
/// >
/// > `Allow = #method`
///
/// and says when it is sent:
///
/// > An origin server MUST generate an Allow header field in a 405 (Method Not Allowed) response
/// > and MAY do so in any other response. An empty Allow field value indicates that the resource
/// > allows no methods, which might occur in a 405 response if the resource has been temporarily
/// > disabled by configuration.
///
/// A 405 throws ``HTTPClientError/methodNotAllowed`` carrying the response, so read the field
/// from the error:
///
/// ```swift
/// do {
///     return try await client.delete(url).execute()
/// } catch let error as HTTPClientError where error == .methodNotAllowed {
///     let methods = try error.response?.headerFields.value(Allow.self)?.methods ?? []
///     throw DeleteUnsupported(canArchive: methods.contains(.patch))
/// }
/// ```
///
/// Each method is an `HTTPRequest.Method`, which RFC 9110 §9.1 defines as a token and
/// compares case-sensitively:
///
/// > `method = token`
/// >
/// > The method token is case-sensitive because it might be used as a gateway to object-based
/// > systems with case-sensitive method names. By convention, standardized methods are defined
/// > in all-uppercase US-ASCII letters.
///
/// So `get` is not `GET`, and a method no specification defines, such as `PROPFIND`, is kept as
/// written. Equality compares the methods in order, each case-sensitively.
public struct Allow: HTTPFieldValue {
    /// The methods, in the order they were written, a method listed twice kept twice.
    public let methods: [HTTPRequest.Method]

    /// An `Allow` value of `methods`, sent in order.
    ///
    /// - Parameter methods: The methods. An empty list sends an empty field value, which RFC 9110
    ///   §10.2.1 reads as a resource that allows no methods.
    public init(_ methods: [HTTPRequest.Method]) {
        self.methods = methods
    }
}

extension Allow {
    /// Parses an `Allow` field value, `#method` (RFC 9110 §10.2.1), where each method is a token
    /// (§9.1).
    ///
    /// The list is read as RFC 9110 §5.6.1.2 has a recipient read one: methods separated by
    /// commas, with optional spaces and tabs around each, and empty elements such as
    /// `GET, ,HEAD,` skipped. A field on more than one line, joined with a comma, reads as one
    /// list. A value with no methods, such as an empty one, is the empty list: a resource that
    /// allows no methods. Methods keep the case they were written in, and a method listed twice
    /// is kept twice, in order.
    ///
    /// - Parameters:
    ///   - fieldValue: The field's value.
    ///   - context: Nothing; the field's text is all parsing needs.
    /// - Throws: ``MalformedAllow`` when an element is not a token, or two methods have no comma
    ///   between them.
    /// - Complexity: O(*n*), where *n* is the length of `fieldValue` in UTF-8.
    public init(_ fieldValue: String, context: Void = ()) throws(MalformedAllow) {
        do {
            // Allow = #method, method = token (RFC 9110 §10.2.1, §9.1), in §5.6.1.2's recipient
            // list form. The string overload of parse appends End(), so a byte after the list
            // that is not a comma throws.
            self.init(try CommaSeparatedList { Method() }.parse(fieldValue))
        } catch {
            throw MalformedAllow()
        }
    }

    /// The value as it is sent: the methods in order, separated by a comma and a space, the form
    /// RFC 9110 §5.6.1.1 has a sender generate; empty for no methods.
    ///
    /// - Complexity: O(*n*), where *n* is the length of the result.
    public var fieldValue: String {
        methods.map(\.rawValue).joined(separator: ", ")
    }

    /// `Allow`.
    public static var fieldName: HTTPField.Name { .allow }
}

/// Reads a method, a token (RFC 9110 §9.1), as written.
private struct Method: Parser {
    var body: some Parser<Substring.UTF8View, HTTPRequest.Method> {
        // method = token (RFC 9110 §9.1). HTTPRequest.Method's initializer checks the same tchar
        // rule Token just read, so it never gives nil here; compactMap fails the parse rather than
        // trapping if the two rules ever disagree.
        Token().compactMap { (token: String) in HTTPRequest.Method(token) }
    }
}
