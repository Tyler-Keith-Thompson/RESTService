internal import Parsing

/// A content coding (RFC 9110 §8.4.1): an encoding transformation applied to a representation,
/// such as `gzip`, as a `Content-Encoding` field lists them.
///
/// RFC 9110 §8.4.1 defines it:
///
/// > `content-coding = token`
/// >
/// > All content codings are case-insensitive and ought to be registered within the "HTTP
/// > Content Coding Registry", as described in Section 16.6
///
/// and §8.4.1.1 and §8.4.1.3 name two aliases:
///
/// > A recipient SHOULD consider "x-compress" to be equivalent to "compress".
/// >
/// > A recipient SHOULD consider "x-gzip" to be equivalent to "gzip".
///
/// So equality ignores ASCII case and reads `x-gzip` as ``gzip`` and `x-compress` as
/// ``compress``: `X-GZIP` equals ``gzip``. The name keeps the spelling it was written in, which
/// is the one sent. A coding needn't be registered: any token is a content coding.
public struct ContentCoding: Hashable, Sendable {
    /// The coding's name as it was written, such as `gzip` or `x-gzip`.
    public let name: String

    /// The content coding `name`.
    ///
    /// - Parameter name: A token (RFC 9110 §5.6.2): one or more letters, digits and the fifteen
    ///   symbols §5.6.2 lists, such as `-`, `.` and `_`.
    /// - Throws: ``MalformedRepresentationMetadata`` when `name` is not a token.
    /// - Complexity: O(*n*), where *n* is the length of `name` in UTF-8.
    public init(_ name: String) throws(MalformedRepresentationMetadata) {
        // content-coding = token (RFC 9110 §8.4.1).
        guard name.utf8.isToken else { throw MalformedRepresentationMetadata() }
        self.init(uncheckedName: name)
    }

    /// A content coding whose name the caller has already checked.
    init(uncheckedName name: String) {
        self.name = name
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.comparableName == rhs.comparableName
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(comparableName)
    }

    /// `compress`: adaptive Lempel-Ziv-Welch coding, as the UNIX `compress` program produces
    /// (RFC 9110 §8.4.1.1). It equals `x-compress`.
    public static let compress = ContentCoding(uncheckedName: "compress")
    /// `deflate`: the zlib data format holding a deflate compressed stream (RFC 9110 §8.4.1.2).
    public static let deflate = ContentCoding(uncheckedName: "deflate")
    /// `gzip`: LZ77 coding with a 32-bit CRC, as the `gzip` program produces (RFC 9110
    /// §8.4.1.3). It equals `x-gzip`.
    public static let gzip = ContentCoding(uncheckedName: "gzip")
}

extension ContentCoding {
    /// Reads a content coding, `token` (RFC 9110 §8.4.1).
    static func parser() -> some Parser<Substring.UTF8View, ContentCoding> {
        Token().map(ContentCoding.init(uncheckedName:))
    }

    /// The name as equality reads it: lowercased, with `x-gzip` and `x-compress` read as the
    /// codings RFC 9110 §8.4.1.1 and §8.4.1.3 make them equivalent to.
    fileprivate var comparableName: String {
        switch name.asciiLowercased {
        case "x-gzip": "gzip"
        case "x-compress": "compress"
        case let lowercased: lowercased
        }
    }
}
