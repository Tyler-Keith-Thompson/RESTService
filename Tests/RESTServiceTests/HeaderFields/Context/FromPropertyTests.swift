// Property tests of From: any mailbox built from an address and a display name serializes and
// parses back to itself; and a mailbox spelled any way RFC 5322 §3.4 and §4.4 allow (comments and
// whitespace around each part, CFWS between the words of an obs-local-part and obs-domain, a
// quoted local part where a dot-atom would do, a quoted display name, a route) parses to the
// address and display name a model gives, in §3's form.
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
    static let literals: [String] = ["[192.0.2.1]", "[IPv6:2001:db8::1]", "[a b]", "[]"]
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
            let domain = generator.bernoulli(0.8) ? (0 ... generator.integer(in: 0 ... 2)).map { _ in pick(Self.atoms) }.joined(separator: ".") : pick(Self.literals)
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
            let domainSpelling = domainAtoms.joined(separator: generator.bernoulli(0.3) ? optionalSpace() + "." + optionalSpace() : ".")
            let expectedAddress = localAtoms.joined(separator: ".") + "@" + domainAtoms.joined(separator: ".")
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
}

