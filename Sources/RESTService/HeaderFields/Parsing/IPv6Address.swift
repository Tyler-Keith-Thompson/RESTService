internal import Parsing

// Read with swift-parsing rather than the platform's inet_pton, which needs Darwin, Glibc or Musl
// and has no portable spelling on Windows or WASI, and which on Apple platforms takes a leading
// zero in an embedded IPv4 address's octet that RFC 3986's dec-octet doesn't.
/// An IPv6 address written as RFC 3986 §3.2.2's `IPv6address`, the text forms of RFC 4291 §2.2:
/// eight pieces of one to four hexadecimal digits separated by `:`, the last two of which may be
/// an `IPv4address`, with one `::` standing for one or more pieces of zero, such as `2001:db8::7`
/// or `::ffff:192.0.2.1`. It has no zone identifier, which RFC 3986's grammar doesn't support.
package struct IPv6Address: Hashable, Sendable {
    /// The sixteen octets, most significant first: fifteen zeros and a one for `::1`.
    package let octets: [UInt8]

    /// The address written in `text`.
    ///
    /// - Parameter text: An `IPv6address` (RFC 3986 §3.2.2), with nothing around it and no
    ///   brackets.
    /// - Throws: `MalformedIPAddress` when `text` isn't one: more or fewer than eight pieces with
    ///   no `::`, eight or more with one, two `::`, a piece of more than four hexadecimal digits,
    ///   an `IPv4address` anywhere but at the end or one that is malformed, or any other character.
    /// - Complexity: O(*n*), where *n* is the length of `text`.
    package init(_ text: some StringProtocol) throws(MalformedIPAddress) {
        do {
            self = try Self.parser().parse(String(text))
        } catch {
            throw MalformedIPAddress()
        }
    }

    init(octets: [UInt8]) {
        self.octets = octets
    }

    /// Whether the address is `::1`, the loopback address (RFC 4291 §2.5.3).
    package var isLoopback: Bool {
        octets.dropLast().allSatisfy { $0 == 0 } && octets.last == 1
    }
}

extension IPv6Address {
    /// Reads an `IPv6address` (RFC 3986 §3.2.2).
    static func parser() -> some Parser<Substring.UTF8View, IPv6Address> {
        // IPv6address =                            6( h16 ":" ) ls32
        //             /                       "::" 5( h16 ":" ) ls32
        //             / [               h16 ] "::" 4( h16 ":" ) ls32
        //             / [ *1( h16 ":" ) h16 ] "::" 3( h16 ":" ) ls32
        //             / [ *2( h16 ":" ) h16 ] "::" 2( h16 ":" ) ls32
        //             / [ *3( h16 ":" ) h16 ] "::"    h16 ":"   ls32
        //             / [ *4( h16 ":" ) h16 ] "::"              ls32
        //             / [ *5( h16 ":" ) h16 ] "::"              h16
        //             / [ *6( h16 ":" ) h16 ] "::"
        // ls32        = ( h16 ":" h16 ) / IPv4address
        // (RFC 3986 §3.2.2). The nine alternatives say the same as: pieces separated by `:`, then
        // optionally `::` and more pieces, where only the address's last piece may be an
        // IPv4address, which stands for two; without `::` there are eight, and with it at most
        // seven, the rest being the zeros it elides. Read that way, each piece is read once,
        // where nine alternatives sharing prefixes would read the same pieces again for each.
        Parse {
            Pieces()
            Optionally {
                "::".utf8
                Pieces()
            }
        }
        .compactMap { (head: [Piece], tail: [Piece]?) in IPv6Address(head: head, elidedBefore: tail) }
    }

    /// The address whose pieces are `head`, then, when `tail` isn't `nil`, the zeros a `::` elides
    /// and `tail`; `nil` when they don't make one (RFC 3986 §3.2.2).
    private init?(head: [Piece], elidedBefore tail: [Piece]?) {
        // ls32 is only ever the address's last 32 bits, so an IPv4address is only its last piece,
        // and none when the address ends in `::` (`1.2.3.4::`).
        let pieces = head + (tail ?? [])
        let endsInElision = tail?.isEmpty == true
        guard !pieces.dropLast(endsInElision ? 0 : 1).contains(where: \.isIPv4Address) else { return nil }
        let octets = head.flatMap(\.octets)
        let tailOctets = (tail ?? []).flatMap(\.octets)
        if tail == nil {
            guard octets.count == 16 else { return nil }
            self.init(octets: octets)
        } else {
            // The `::` stands for "one or more" pieces of zero (RFC 4291 §2.2), so at least two
            // octets are left for it.
            guard octets.count + tailOctets.count <= 14 else { return nil }
            self.init(octets: octets + Array(repeating: 0, count: 16 - octets.count - tailOctets.count) + tailOctets)
        }
    }
}

/// One piece of an IPv6 address: an `h16`, or the `IPv4address` that may end it (RFC 3986
/// §3.2.2).
private enum Piece {
    case sixteenBits(UInt16)
    case ipv4Address(IPv4Address)

    var isIPv4Address: Bool {
        if case .ipv4Address = self { true } else { false }
    }

    /// The octets the piece stands for, most significant first.
    var octets: [UInt8] {
        switch self {
        case let .sixteenBits(value): [UInt8(value >> 8), UInt8(value & 0xFF)]
        case let .ipv4Address(address): address.octets
        }
    }
}

/// Reads pieces separated by `:`, `*( piece ":" ) piece` or nothing, stopping before a `::` or a
/// `:` that no piece follows.
private struct Pieces: Parser {
    var body: some Parser<Substring.UTF8View, [Piece]> {
        // An address holds at most eight pieces, so reading stops at nine: the ninth is left for
        // the caller's End() to fail on, and a long run costs no more than that.
        Many(0 ... 8) {
            // An IPv4address is tried first, as its first dec-octet is also an h16 (`1.2.3.4`
            // starts with `1`). It fails within four bytes when there is no `.` after one to three
            // digits, so each piece is read at most twice.
            OneOf {
                IPv4Address.parser().map(Piece.ipv4Address)
                SixteenBits().map(Piece.sixteenBits)
            }
        } separator: {
            ":".utf8
        }
    }
}

/// Reads an `h16`, `1*4HEXDIG` (RFC 3986 §3.2.2): sixteen bits in one to four case-insensitive
/// hexadecimal digits, leading zeros permitted.
private struct SixteenBits: Parser {
    var body: some Parser<Substring.UTF8View, UInt16> {
        Prefix(1 ... 4) { (byte: UInt8) in byte.hexadecimalDigitValue != nil }
            .map { (digits: Substring.UTF8View) in
                digits.reduce(0) { (value: UInt16, digit: UInt8) in value << 4 | UInt16(digit.hexadecimalDigitValue ?? 0) }
            }
    }
}

extension UInt8 {
    /// The value of the byte as a hexadecimal digit (RFC 5234 §B.1's HEXDIG, in either case), or
    /// `nil` when it isn't one.
    fileprivate var hexadecimalDigitValue: UInt8? {
        switch self {
        case 0x30 ... 0x39: self - 0x30
        case 0x41 ... 0x46: self - 0x41 + 10
        case 0x61 ... 0x66: self - 0x61 + 10
        default: nil
        }
    }
}
