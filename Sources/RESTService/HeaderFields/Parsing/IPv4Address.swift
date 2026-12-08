internal import Parsing

// Read with swift-parsing rather than the platform's inet_pton, which needs Darwin, Glibc or Musl
// and has no portable spelling on Windows or WASI, and which on Apple platforms takes a leading
// zero that RFC 3986's dec-octet doesn't.
/// An IPv4 address written as RFC 3986 §3.2.2's `IPv4address`: four decimal octets from 0 to 255
/// separated by `.`, with no leading zeros, such as `192.0.2.1`.
package struct IPv4Address: Hashable, Sendable {
    /// The four octets, most significant first: `[192, 0, 2, 1]` for `192.0.2.1`.
    package let octets: [UInt8]

    /// The address written in `text`.
    ///
    /// - Parameter text: An `IPv4address` (RFC 3986 §3.2.2), with nothing around it.
    /// - Throws: `MalformedIPAddress` when `text` isn't one: not four octets, an octet past 255,
    ///   an octet with a leading zero (`01`), or any other character.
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

    /// Whether the address is in `127.0.0.0/8`, which RFC 1122 §3.2.1.3 (g) gives to a host's
    /// internal loopback.
    package var isLoopback: Bool {
        octets.first == 127
    }
}

extension IPv4Address {
    /// Reads an `IPv4address` (RFC 3986 §3.2.2).
    static func parser() -> some Parser<Substring.UTF8View, IPv4Address> {
        // IPv4address = dec-octet "." dec-octet "." dec-octet "." dec-octet (RFC 3986 §3.2.2).
        Parse { (first: UInt8, second: UInt8, third: UInt8, fourth: UInt8) in
            IPv4Address(octets: [first, second, third, fourth])
        } with: {
            DecimalOctet()
            ".".utf8
            DecimalOctet()
            ".".utf8
            DecimalOctet()
            ".".utf8
            DecimalOctet()
        }
    }
}

/// Reads a `dec-octet` (RFC 3986 §3.2.2), a number from 0 to 255 written without leading zeros.
private struct DecimalOctet: Parser {
    var body: some Parser<Substring.UTF8View, UInt8> {
        // dec-octet = DIGIT / %x31-39 DIGIT / "1" 2DIGIT / "2" %x30-34 DIGIT / "25" %x30-35
        // (RFC 3986 §3.2.2): one to three digits, no leading zero, at most 255. The digits are
        // read greedily, up to three, and then checked, rather than by five alternatives; the two
        // differ only before a fourth digit, where an IPv4address can't go on either way, since
        // a dec-octet is followed by `.` or the address's end.
        Prefix(1 ... 3) { (byte: UInt8) in (0x30 ... 0x39).contains(byte) }
            .compactMap { (digits: Substring.UTF8View) -> UInt8? in
                guard digits.count == 1 || digits.first != 0x30 else { return nil }
                return UInt8(exactly: digits.reduce(0) { (value: Int, digit: UInt8) in value * 10 + Int(digit - 0x30) })
            }
    }
}
