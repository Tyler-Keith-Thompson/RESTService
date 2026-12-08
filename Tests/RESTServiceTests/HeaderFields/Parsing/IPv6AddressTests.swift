import RESTService
import Testing

@Suite("IPv6Address")
struct IPv6AddressTests {
    @Test("2001:db8::7 reads as its sixteen octets, the :: standing for five pieces of zero")
    func readsOctets() throws {
        let expected: [UInt8] = [0x20, 0x01, 0x0D, 0xB8, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0x07]

        let actual = try IPv6Address("2001:db8::7")

        #expect(actual.octets == expected)
    }

    // RFC 3986 §3.2.2's nine alternatives, each at its longest, and the shorter heads the
    // optional parts allow. Typed and apart from the @Test, which can't infer a list this long in
    // reasonable time.
    static let alternativeSpellings: [(text: String, expected: [UInt8])] = [
        // 6( h16 ":" ) ls32
        ("1:2:3:4:5:6:7:8", [0, 1, 0, 2, 0, 3, 0, 4, 0, 5, 0, 6, 0, 7, 0, 8]),
        ("1:2:3:4:5:6:192.0.2.1", [0, 1, 0, 2, 0, 3, 0, 4, 0, 5, 0, 6, 192, 0, 2, 1]),
        // "::" 5( h16 ":" ) ls32
        ("::2:3:4:5:6:7:8", [0, 0, 0, 2, 0, 3, 0, 4, 0, 5, 0, 6, 0, 7, 0, 8]),
        ("::2:3:4:5:6:192.0.2.1", [0, 0, 0, 2, 0, 3, 0, 4, 0, 5, 0, 6, 192, 0, 2, 1]),
        // [ h16 ] "::" 4( h16 ":" ) ls32
        ("1::3:4:5:6:7:8", [0, 1, 0, 0, 0, 3, 0, 4, 0, 5, 0, 6, 0, 7, 0, 8]),
        // [ *1( h16 ":" ) h16 ] "::" 3( h16 ":" ) ls32
        ("1:2::4:5:6:7:8", [0, 1, 0, 2, 0, 0, 0, 4, 0, 5, 0, 6, 0, 7, 0, 8]),
        // [ *2( h16 ":" ) h16 ] "::" 2( h16 ":" ) ls32
        ("1:2:3::5:6:7:8", [0, 1, 0, 2, 0, 3, 0, 0, 0, 5, 0, 6, 0, 7, 0, 8]),
        // [ *3( h16 ":" ) h16 ] "::" h16 ":" ls32
        ("1:2:3:4::6:7:8", [0, 1, 0, 2, 0, 3, 0, 4, 0, 0, 0, 6, 0, 7, 0, 8]),
        // [ *4( h16 ":" ) h16 ] "::" ls32
        ("1:2:3:4:5::7:8", [0, 1, 0, 2, 0, 3, 0, 4, 0, 5, 0, 0, 0, 7, 0, 8]),
        ("1:2:3:4:5::192.0.2.1", [0, 1, 0, 2, 0, 3, 0, 4, 0, 5, 0, 0, 192, 0, 2, 1]),
        ("::192.0.2.1", [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 192, 0, 2, 1]),
        // [ *5( h16 ":" ) h16 ] "::" h16
        ("1:2:3:4:5:6::8", [0, 1, 0, 2, 0, 3, 0, 4, 0, 5, 0, 6, 0, 0, 0, 8]),
        ("::8", [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 8]),
        // [ *6( h16 ":" ) h16 ] "::"
        ("1:2:3:4:5:6:7::", [0, 1, 0, 2, 0, 3, 0, 4, 0, 5, 0, 6, 0, 7, 0, 0]),
        ("1::", [0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
        ("::", [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
    ]

    @Test("Each of RFC 3986 §3.2.2's nine IPv6address alternatives reads, to the octets it spells", arguments: alternativeSpellings)
    func alternatives(text: String, expected: [UInt8]) throws {
        let actual = try IPv6Address(text)

        #expect(actual.octets == expected)
    }

    @Test("An h16 of one to four hexadecimal digits in either case reads, leading zeros permitted", arguments: [
        ("f::", [0x00, 0x0F] as [UInt8]), ("ABCD::", [0xAB, 0xCD]), ("aBcD::", [0xAB, 0xCD]), ("0db8::", [0x0D, 0xB8]), ("0000::", [0, 0]), ("ffff::", [0xFF, 0xFF]),
    ])
    func sixteenBits(text: String, expectedFirstPiece: [UInt8]) throws {
        let actual = try IPv6Address(text)

        #expect(Array(actual.octets.prefix(2)) == expectedFirstPiece)
    }

    @Test("An h16 of five hexadecimal digits throws MalformedIPAddress", arguments: ["12345::", "::12345", "1:2:3:4:5:6:7:12345", "00000::"])
    func fiveDigitPieceThrows(text: String) {
        #expect(throws: MalformedIPAddress.self) { try IPv6Address(text) }
    }

    @Test("Without :: anything but eight pieces throws MalformedIPAddress", arguments: [
        "1:2:3:4:5:6:7", "1:2:3:4:5:6:7:8:9", "1:2:3:4:5:6:7:192.0.2.1", "1:2:3:4:5:192.0.2.1", "1",
    ])
    func wrongPieceCountThrows(text: String) {
        #expect(throws: MalformedIPAddress.self) { try IPv6Address(text) }
    }

    @Test("With :: eight or more pieces throw MalformedIPAddress, as it stands for at least one", arguments: [
        "1:2:3:4:5:6:7:8::", "::1:2:3:4:5:6:7:8", "1:2:3:4::5:6:7:8", "::1:2:3:4:5:6:192.0.2.1", "1:2:3:4:5:6::192.0.2.1",
    ])
    func tooManyPiecesWithElisionThrows(text: String) {
        #expect(throws: MalformedIPAddress.self) { try IPv6Address(text) }
    }

    @Test("Seven pieces with :: read, the :: standing for one piece of zero", arguments: [
        ("::2:3:4:5:6:7:8", [0, 0, 0, 2, 0, 3, 0, 4, 0, 5, 0, 6, 0, 7, 0, 8] as [UInt8]), ("1:2:3:4:5:6:7::", [0, 1, 0, 2, 0, 3, 0, 4, 0, 5, 0, 6, 0, 7, 0, 0]),
        ("1:2:3::5:6:7:8", [0, 1, 0, 2, 0, 3, 0, 0, 0, 5, 0, 6, 0, 7, 0, 8]),
    ])
    func sevenPiecesWithElision(text: String, expected: [UInt8]) throws {
        let actual = try IPv6Address(text)

        #expect(actual.octets == expected)
    }

    @Test("Two :: throw MalformedIPAddress", arguments: ["1::2::3", "::1::", "::::", ":::", "1:::2"])
    func twoElisionsThrow(text: String) {
        #expect(throws: MalformedIPAddress.self) { try IPv6Address(text) }
    }

    @Test("An embedded IPv4address reads only as the last 32 bits, with dec-octets of 0 to 255 and no leading zero", arguments: [
        ("::255.255.255.255", true), ("::256.0.0.0", false), ("::1.2.3.256", false), ("::01.2.3.4", false), ("::1.2.3.04", false),
        ("::0.0.0.0", true), ("::1.2.3", false), ("::1.2.3.4.5", false), ("1.2.3.4::", false), ("::1.2.3.4:5", false), ("1:2:3:4:5:6:1.2.3.4:8", false),
        ("::ffff:192.0.2.1", true),
    ])
    func embeddedIPv4Address(text: String, expected: Bool) {
        let actual = (try? IPv6Address(text)) != nil

        #expect(actual == expected)
    }

    @Test("A lone or trailing colon, a zone identifier, brackets, whitespace or another character throws MalformedIPAddress", arguments: [
        "", ":", ":1::", "::1:", "1:2:3:4:5:6:7:8:", ":1:2:3:4:5:6:7:8", "fe80::1%eth0", "[::1]", " ::1", "::1 ", "::g", "1:-2::", "::1\u{0}",
    ])
    func malformedThrows(text: String) {
        #expect(throws: MalformedIPAddress.self) { try IPv6Address(text) }
    }

    @Test("::1 is loopback, as RFC 4291 §2.5.3 has it, in any spelling, and no other address is", arguments: [
        ("::1", true), ("0:0:0:0:0:0:0:1", true), ("0000::0001", true), ("::0.0.0.1", true), ("::2", false), ("::", false), ("1::", false), ("::1:1", false),
        ("::ffff:127.0.0.1", false),
    ])
    func loopback(text: String, expected: Bool) throws {
        let sut = try IPv6Address(text)

        let actual = sut.isLoopback

        #expect(actual == expected)
    }
}
