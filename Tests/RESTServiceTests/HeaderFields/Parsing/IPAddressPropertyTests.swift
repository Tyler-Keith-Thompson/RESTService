// Property tests of IPv4Address and IPv6Address against naive references: regular expressions
// transliterated from RFC 3986 §3.2.2's ABNF, which accept exactly the text the parsers read; the
// octets an IPv4address's decimal numbers spell; and addresses built from a model of sixteen
// octets, spelled in every way RFC 4291 §2.2 allows, which read back to the model.
// propertyCheck draws only each case's seed, with the generator's raw next(); the case's values
// come from a SwiftPRNG generator with that seed through its platform-stable draws, so a failure's
// reported input is a seed that reproduces it on every platform and Swift release, with `seeds`
// set to `Gen<UInt64>.always(<seed>)`.

import Foundation
import Generators
import PropertyBased
import RESTService
import Sampling
import Testing

@Suite("IPv4Address and IPv6Address properties")
struct IPAddressPropertyTests {
    // dec-octet = DIGIT / %x31-39 DIGIT / "1" 2DIGIT / "2" %x30-34 DIGIT / "25" %x30-35
    static let decimalOctet = "(?:25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9][0-9]|[0-9])"
    // IPv4address = dec-octet "." dec-octet "." dec-octet "." dec-octet
    static let ipv4Address = "\(decimalOctet)\\.\(decimalOctet)\\.\(decimalOctet)\\.\(decimalOctet)"
    // h16 = 1*4HEXDIG
    static let sixteenBits = "[0-9A-Fa-f]{1,4}"
    // ls32 = ( h16 ":" h16 ) / IPv4address
    static let leastSignificant32Bits = "(?:\(sixteenBits):\(sixteenBits)|\(ipv4Address))"
    // IPv6address, its nine alternatives as RFC 3986 §3.2.2 writes them.
    static let ipv6Address = [
        "(?:\(sixteenBits):){6}\(leastSignificant32Bits)",
        "::(?:\(sixteenBits):){5}\(leastSignificant32Bits)",
        "(?:\(sixteenBits))?::(?:\(sixteenBits):){4}\(leastSignificant32Bits)",
        "(?:(?:\(sixteenBits):){0,1}\(sixteenBits))?::(?:\(sixteenBits):){3}\(leastSignificant32Bits)",
        "(?:(?:\(sixteenBits):){0,2}\(sixteenBits))?::(?:\(sixteenBits):){2}\(leastSignificant32Bits)",
        "(?:(?:\(sixteenBits):){0,3}\(sixteenBits))?::\(sixteenBits):\(leastSignificant32Bits)",
        "(?:(?:\(sixteenBits):){0,4}\(sixteenBits))?::\(leastSignificant32Bits)",
        "(?:(?:\(sixteenBits):){0,5}\(sixteenBits))?::\(sixteenBits)",
        "(?:(?:\(sixteenBits):){0,6}\(sixteenBits))?::",
    ].joined(separator: "|")

    static let ipv4Pieces = ["0", "1", "9", "10", "99", "100", "199", "200", "249", "250", "255", "256", "260", "300", "01", "00", "1000", ".", ".", ".", "a", " ", ":"]
    static let ipv6Pieces = [
        "0", "1", "f", "F", "db8", "ffff", "0000", "12345", ":", ":", ":", "::", "::", ".", "1.2.3.4", "255.255.255.255", "256", "01", "g", " ", "%", "[", "]",
    ]

    @Test("Text strung from pieces reads as an IPv4Address exactly when RFC 3986's IPv4address matches it, to the numbers it spells", .tags(.randomized))
    func ipv4MatchesGrammar() async throws {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })
        let pattern = try Regex(Self.ipv4Address)

        await propertyCheck(count: 2000, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            let text = (0 ..< generator.integer(in: 0 ... 9)).map { _ in Self.ipv4Pieces[generator.integer(in: 0 ..< Self.ipv4Pieces.count)] }.joined()
            let matches = (try? pattern.wholeMatch(in: text)) != nil
            let expected: [UInt8]? = matches ? text.split(separator: ".").compactMap { UInt8($0) } : nil

            let actual = (try? IPv4Address(text))?.octets

            #expect(actual == expected, "\(text)")
        }
    }

    @Test("Text strung from pieces reads as an IPv6Address exactly when one of RFC 3986's nine IPv6address alternatives matches it", .tags(.randomized))
    func ipv6MatchesGrammar() async throws {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })
        let pattern = try Regex(Self.ipv6Address)

        await propertyCheck(count: 4000, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            let text = (0 ..< generator.integer(in: 0 ... 18)).map { _ in Self.ipv6Pieces[generator.integer(in: 0 ..< Self.ipv6Pieces.count)] }.joined()
            let expected = (try? pattern.wholeMatch(in: text)) != nil

            let actual = (try? IPv6Address(text)) != nil

            #expect(actual == expected, "\(text)")
        }
    }

    @Test("Sixteen octets spelled in any form RFC 4291 §2.2 allows read back to themselves", .tags(.randomized))
    func ipv6SpellingsReadBack() async throws {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })
        let pattern = try Regex(Self.ipv6Address)

        await propertyCheck(count: 2000, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            // Pieces of zero are common, so that runs of them can be elided.
            let pieces: [UInt16] = (0 ..< 8).map { _ in generator.bernoulli(0.4) ? 0 : UInt16(generator.integer(in: 0 ... 0xFFFF)) }
            let expected = pieces.flatMap { [UInt8($0 >> 8), UInt8($0 & 0xFF)] }
            // h16: one to four digits, leading zeros added at random, in either case.
            var spelled = pieces.map { piece in
                let digits = String(piece, radix: 16, uppercase: generator.bernoulli(0.5))
                return String(repeating: "0", count: generator.integer(in: 0 ... (4 - digits.count))) + digits
            }
            // ls32 as an IPv4address, at random.
            if generator.bernoulli(0.3) {
                spelled.removeLast(2)
                spelled.append(expected.suffix(4).map(String.init).joined(separator: "."))
            }
            // Any run of one or more pieces of zero elided, at random; an IPv4address counts as
            // two pieces and is never elided.
            let elidable = spelled.count == 8 ? 8 : 6
            var text = spelled.joined(separator: ":")
            let zeroRuns = (0 ..< elidable).flatMap { start in
                (start ..< elidable).prefix { pieces[$0] == 0 }.map { end in (start, end) }
            }
            if !zeroRuns.isEmpty, generator.bernoulli(0.7) {
                let (start, end) = zeroRuns[generator.integer(in: 0 ..< zeroRuns.count)]
                text = spelled[..<start].joined(separator: ":") + "::" + spelled[(end + 1)...].joined(separator: ":")
            }
            #expect((try? pattern.wholeMatch(in: text)) != nil, "\(text)")

            let actual = try? IPv6Address(text)

            #expect(actual?.octets == expected, "\(text)")
        }
    }
}
