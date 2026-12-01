import HTTPTypes
import OpenAPIRuntime
internal import Parsing

extension HTTPResponse {
    // For the transports, which each read the same framing from the head they receive. A response
    // to HEAD, a 1xx, a 204 and a 304 has no content whatever its Content-Length says (RFC 9112
    // §6.3, rule 1), as there the field states the size a GET's content would have
    // (RFC 9110 §8.6). Content-Encoding makes the length the encoded one, which a transport that
    // decodes the content (URLSession does) no longer delivers, so its caller passes `decodes`.
    /// The length of the body this response announces in its `Content-Length`, when it has one
    /// and the transport delivers the body as it was sent.
    ///
    /// Each `Content-Length` field line is read as a comma-separated list of decimal numbers, digits
    /// only. The length is known when every number on every line is the same and fits an `Int64`.
    ///
    /// - Parameters:
    ///   - method: The method of the request the response answers.
    ///   - decodes: Whether the transport undoes a `Content-Encoding` before delivering the body.
    /// - Returns: `.known` with the announced length, `.known(0)` for a response that has no
    ///   content, and `.unknown` otherwise.
    /// - Complexity: O(*n*) in the length of the `Content-Length` field values.
    package func announcedBodyLength(answering method: HTTPRequest.Method, decodingContent decodes: Bool) -> HTTPBody.Length {
        if method == .head || status.kind == .informational || status == .noContent || status == .notModified {
            return .known(0)
        }
        if decodes, headerFields[.contentEncoding] != nil {
            return .unknown
        }
        // Transfer-Encoding overrides Content-Length (RFC 9112 §6.3, rule 3).
        if headerFields[.transferEncoding] != nil {
            return .unknown
        }
        // RFC 9110 §8.6: "a recipient of a Content-Length header field value consisting of the
        // same decimal value repeated as a comma-separated list (e.g, "Content-Length: 42, 42")
        // MAY either reject the message as invalid or replace that invalid field value with a
        // single instance of the decimal value". The client takes the second option, across field
        // lines too, since lines of one field combine into one list (§5.3). A differing or
        // invalid value anywhere gives no length.
        guard let lengths = try? Set(headerFields[values: .contentLength].flatMap({ try ContentLength().parse($0) })),
              lengths.count == 1,
              let length = lengths.first
        else {
            return .unknown
        }
        return .known(length)
    }
}

/// Reads one `Content-Length` field line as a list of one or more lengths, `1#( 1*DIGIT )`.
private struct ContentLength: Parser {
    var body: some Parser<Substring.UTF8View, [Int64]> {
        // Content-Length = 1*DIGIT (RFC 9110 §8.6), each element of a list read as §5.6.1.2 has a
        // recipient read one. DIGIT is %x30-39 (RFC 5234 Appendix B.1), so no sign and no
        // whitespace inside a number, and leading zeros read as the number they pad ("042" is 42).
        CommaSeparatedList {
            // §8.6: "a recipient MUST anticipate potentially large decimal numerals and prevent
            // parsing errors due to integer conversion overflows". `Int64(_:)` returns nil past
            // `Int64.max`, which fails the element, so a length too large to represent gives no
            // length rather than a wrong one. swift-parsing's `Digits` isn't used: it reads an
            // `Int`, which is 32 bits on watchOS's arm64_32.
            Prefix(1...) { (byte: UInt8) in (0x30 ... 0x39).contains(byte) }
                .compactMap { (digits: Substring.UTF8View) in Int64(String(decoding: digits, as: UTF8.self)) }
        }
        // An empty value, or a list of empty elements, holds no length.
        .filter { (lengths: [Int64]) in !lengths.isEmpty }
    }
}
