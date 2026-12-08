// Property tests of From: any mailbox built from an address and a display name serializes and
// parses back to itself; and a mailbox spelled any way RFC 5322 §3.4 and §4.4 allow (comments and
// whitespace around each part, CFWS between the words of an obs-local-part and obs-domain, a
// quoted local part where a dot-atom would do, a quoted display name, a route, a domain-literal
// with obs-dtext's quoted-pairs) parses to the address and display name a model gives, in §3's
// form; and a domain-literal parses exactly when a byte walk of §3.4.1's and §4.4's grammar accepts
// it, kept as written.
// propertyCheck draws only each case's seed, with the generator's raw next(); the case's values
// come from a SwiftPRNG generator with that seed through its platform-stable draws, so a failure's
// reported input is a seed that reproduces it on every platform and Swift release, with `seeds`
// set to `Gen<UInt64>.always(<seed>)`.

import Generators
import PropertyBased
import RESTService
import RESTServiceTestSupport
import Sampling
import Testing

@Suite("From: properties")
struct FromPropertyTests {
    /// Atoms for local parts, domains and display names, with atext's symbols.
    static let atoms: [String] = ["john", "doe", "example", "org", "a", "9", "!#$%&'*+-/=?^_`{|}~"]
    /// Characters a quoted local part or display name may hold beyond atext.
    static let quotedCharacters: [String] = ["a", " ", "\t", "\"", "\\", "@", ",", ".", "(", ")", "<", ">", "[", "]", ";", ":"]
    /// Pieces of a domain-literal's content: dtext, spaces and tabs, and RFC 5322 §4.4's
    /// obs-dtext quoted-pairs, a backslash then a visible character, space or tab.
    static let literalPieces: [String] = ["192.0.2.1", "IPv6:2001:db8::1", "a", " ", "\t", "\\[", "\\]", "\\\\", "\\a", "\\ ", "\\\t"]
    /// Characters a domain-literal's content is drawn from to test it against the reference: dtext,
    /// space and tab, the three characters dtext leaves out, control characters and one beyond ASCII.
    static let literalCharacters: [String] = ["a", "1", ".", ":", " ", "\t", "\\", "[", "]", "\u{01}", "\u{7F}", "\u{E9}"]
    static let cfws: [String] = [" ", "\t", " (c) ", "(a (nested) comment)", "(\\))"]

    @Test("Any mailbox built from an address and a display name serializes and parses back to itself", .tags(.randomized))
    func roundTrip() async {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            func pick(_ choices: [String]) -> String { choices[generator.integer(in: 0 ..< choices.count)] }
            let dotAtom: String = (0 ... generator.integer(in: 0 ... 2)).map { _ in pick(Self.atoms) }.joined(separator: ".")
            let quotedCharacters: [String] = (0 ..< generator.integer(in: 0 ... 4)).map { _ in pick(Self.quotedCharacters) }
            let escaped: String = quotedCharacters.map { (character: String) -> String in character == "\"" || character == "\\" ? "\\" + character : character }.joined()
            let localPart: String = generator.bernoulli(0.5) ? dotAtom : "\"" + escaped + "\""
            let literal: String = "[" + (0 ..< generator.integer(in: 0 ... 4)).map { _ in pick(Self.literalPieces) }.joined() + "]"
            let domain = generator.bernoulli(0.8) ? (0 ... generator.integer(in: 0 ... 2)).map { _ in pick(Self.atoms) }.joined(separator: ".") : literal
            let displayName: String? = generator.bernoulli(0.3) ? nil : (0 ..< generator.integer(in: 0 ... 4)).map { _ in
                generator.bernoulli(0.5) ? pick(Self.atoms) : pick(Self.quotedCharacters)
            }.joined()
            let expected = try From(address: localPart + "@" + domain, displayName: displayName)

            let actual = try From(expected.fieldValue)

            #expect(actual == expected, "\(expected.fieldValue)")
            #expect(actual.fieldValue == expected.fieldValue)
        }
    }

    @Test("A mailbox spelled any way RFC 5322 allows parses to the model's address and display name", .tags(.randomized))
    func anySpelling() async {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            func pick(_ choices: [String]) -> String { choices[generator.integer(in: 0 ..< choices.count)] }
            func optionalSpace() -> String { generator.bernoulli(0.5) ? "" : pick(Self.cfws) }
            // Each atom of a local part written as itself or as a quoted-string, with CFWS around
            // each period now and then (obs-local-part, RFC 5322 §4.4).
            let localAtoms = (0 ... generator.integer(in: 0 ... 2)).map { _ in pick(Self.atoms) }
            let localSpelling = localAtoms.map { atom in
                (generator.bernoulli(0.3) ? "\"" + atom + "\"" : atom)
            }.joined(separator: generator.bernoulli(0.3) ? optionalSpace() + "." + optionalSpace() : ".")
            let domainAtoms = (0 ... generator.integer(in: 0 ... 2)).map { _ in pick(Self.atoms) }
            // A domain-literal, now and then, with obs-dtext's quoted-pairs (RFC 5322 §4.4), kept as
            // written; otherwise atoms with CFWS around each period now and then (obs-domain).
            let literal: String? = generator.bernoulli(0.2) ? "[" + (0 ..< generator.integer(in: 0 ... 4)).map { _ in pick(Self.literalPieces) }.joined() + "]" : nil
            let domainSpelling = literal.map { optionalSpace() + $0 } ?? domainAtoms.joined(separator: generator.bernoulli(0.3) ? optionalSpace() + "." + optionalSpace() : ".")
            let expectedAddress = localAtoms.joined(separator: ".") + "@" + (literal ?? domainAtoms.joined(separator: "."))
            let addressSpelling = optionalSpace() + localSpelling + "@" + domainSpelling + optionalSpace()
            let fieldValue: String
            let expectedDisplayName: String?
            switch generator.integer(in: 0 ..< 3) {
            case 0:
                fieldValue = addressSpelling
                expectedDisplayName = nil
            case 1:
                // A phrase of atoms separated by CFWS reads with single spaces (§3.2.2).
                let words = (0 ... generator.integer(in: 0 ... 2)).map { _ in pick(Self.atoms) }
                fieldValue = optionalSpace() + words.joined(separator: pick(Self.cfws)) + optionalSpace() + "<" + addressSpelling + ">" + optionalSpace()
                expectedDisplayName = words.joined(separator: " ")
            default:
                let name = (0 ..< generator.integer(in: 0 ... 4)).map { _ in pick(Self.quotedCharacters) }.joined()
                let route = generator.bernoulli(0.3) ? "@relay.example" + optionalSpace() + "," + optionalSpace() + "@other.example:" : ""
                let quotedName = "\"" + name.unicodeScalars.map { $0 == "\"" || $0 == "\\" ? "\\\($0)" : "\($0)" }.joined() + "\""
                fieldValue = quotedName + optionalSpace() + "<" + route + addressSpelling + ">"
                expectedDisplayName = name
            }

            let actual = try From(fieldValue)

            #expect(actual.address == expectedAddress, "\(fieldValue)")
            #expect(actual.displayName == expectedDisplayName, "\(fieldValue)")
        }
    }

    @Test("A domain-literal parses exactly when an RFC 5322 §3.4.1 and §4.4 reference accepts it, kept as written", .tags(.randomized))
    func domainLiteralAgainstReference() async {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })
        // domain-literal = "[" *([FWS] dtext) [FWS] "]" (§3.4.1), dtext = %d33-90 / %d94-126 /
        // obs-dtext, obs-dtext = obs-NO-WS-CTL / quoted-pair (§4.4), quoted-pair = "\" (VCHAR /
        // WSP) (§3.2.1), and FWS = 1*WSP in a field value, walked a byte at a time. obs-NO-WS-CTL
        // is left out, as RFC 9110 §5.5 allows no such control character in a field value.
        func isDomainLiteral(_ literal: String) -> Bool {
            let bytes = Array(literal.utf8)
            func isWhitespace(_ byte: UInt8) -> Bool { byte == 0x20 || byte == 0x09 }
            guard bytes.first == UInt8(ascii: "[") else { return false }
            var index = 1
            while index < bytes.count {
                let byte = bytes[index]
                if byte == UInt8(ascii: "]") {
                    return index == bytes.count - 1
                } else if byte == UInt8(ascii: "\\") {
                    guard index + 1 < bytes.count, (0x21 ... 0x7E).contains(bytes[index + 1]) || isWhitespace(bytes[index + 1]) else { return false }
                    index += 2
                } else if (33 ... 90).contains(byte) || (94 ... 126).contains(byte) || isWhitespace(byte) {
                    index += 1
                } else {
                    return false
                }
            }
            return false
        }

        await propertyCheck(count: 2000, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            func pick(_ choices: [String]) -> String { choices[generator.integer(in: 0 ..< choices.count)] }
            let literal: String = "[" + (0 ..< generator.integer(in: 0 ... 6)).map { _ in pick(Self.literalCharacters) }.joined() + "]"
            let fieldValue: String = "a@" + literal
            let isAccepted = isDomainLiteral(literal)

            let actual = try? From(fieldValue)

            #expect((actual != nil) == isAccepted, "\(fieldValue.debugDescription)")
            if let actual {
                let reparsed = try? From(actual.fieldValue)
                #expect(actual.address == fieldValue, "\(fieldValue.debugDescription)")
                #expect(reparsed == actual, "\(fieldValue.debugDescription)")
            }
        }
    }
}

