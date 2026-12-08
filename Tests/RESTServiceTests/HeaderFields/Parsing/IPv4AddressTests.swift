import RESTService
import Testing

@Suite("IPv4Address")
struct IPv4AddressTests {
    @Test("192.0.2.1 reads as its four octets, most significant first")
    func readsOctets() throws {
        let expected: [UInt8] = [192, 0, 2, 1]

        let actual = try IPv4Address("192.0.2.1")

        #expect(actual.octets == expected)
    }

    @Test("Each of dec-octet's five alternatives reads, from 0 to 255", arguments: [
        ("0.9.10.99", [0, 9, 10, 99] as [UInt8]),
        ("100.199.200.249", [100, 199, 200, 249]),
        ("250.255.0.0", [250, 255, 0, 0]),
    ])
    func decimalOctetAlternatives(text: String, expected: [UInt8]) throws {
        let actual = try IPv4Address(text)

        #expect(actual.octets == expected)
    }

    @Test("255.255.255.255, every octet at its greatest, reads")
    func greatestOctets() throws {
        let expected: [UInt8] = [255, 255, 255, 255]

        let actual = try IPv4Address("255.255.255.255")

        #expect(actual.octets == expected)
    }

    @Test("An octet past 255 throws MalformedIPAddress", arguments: ["256.0.0.0", "0.0.0.256", "260.1.1.1", "300.1.1.1", "999.1.1.1"])
    func octetPastGreatestThrows(text: String) {
        #expect(throws: MalformedIPAddress.self) { try IPv4Address(text) }
    }

    @Test("An octet with a leading zero throws MalformedIPAddress, as dec-octet has none", arguments: ["01.2.3.4", "1.2.3.04", "00.0.0.0", "1.002.3.4"])
    func leadingZeroThrows(text: String) {
        #expect(throws: MalformedIPAddress.self) { try IPv4Address(text) }
    }

    @Test("Anything but four dec-octets separated by dots throws MalformedIPAddress", arguments: [
        "", "1", "1.2.3", "1.2.3.4.5", "1..2.3", "1.2.3.", ".1.2.3", "1.2.3.4 ", " 1.2.3.4", "1.2.3.a", "1.2.3.1234", "0x7f.0.0.1", "127.1", "+1.2.3.4",
    ])
    func malformedThrows(text: String) {
        #expect(throws: MalformedIPAddress.self) { try IPv4Address(text) }
    }

    @Test("An address in 127.0.0.0/8 is loopback, as RFC 1122 §3.2.1.3 has it, and no other", arguments: [
        ("127.0.0.1", true), ("127.255.255.255", true), ("127.1.2.3", true), ("126.255.255.255", false), ("128.0.0.0", false), ("0.0.0.0", false),
    ])
    func loopback(text: String, expected: Bool) throws {
        let sut = try IPv4Address(text)

        let actual = sut.isLoopback

        #expect(actual == expected)
    }
}
