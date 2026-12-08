// Property tests of MediaType: any media type serializes and parses back to itself, part for
// part, its quoted parameter values included, and changing the case of what RFC 9110 §8.3.1 makes
// case-insensitive leaves it equal, with an equal hash.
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

@Suite("MediaType: properties")
struct MediaTypePropertyTests {
    /// Characters a token may hold, letters in both cases.
    static let tokenCharacters: [Character] = Array("!#$%&'*+-.^_`|~0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ")
    /// Characters a parameter value may hold: token characters, delimiters, the two a
    /// quoted-string escapes, a space, a tab and obs-text.
    static let valueCharacters: [Character] = Array("aZ09-.+_\"\\ \t;=,/()<>?@[]{}:éß日")

    @Test("Any media type serializes and parses back to the same type, subtype and parameters, in order", .tags(.randomized))
    func roundTrip() async {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            // Indices into `characters`, as many as a draw from `length` picks.
            func indices(into characters: [Character], length: ClosedRange<Int>) -> [Int] {
                (0 ..< generator.integer(in: length)).map { _ in generator.integer(in: 0 ..< characters.count) }
            }
            let type = indices(into: Self.tokenCharacters, length: 1 ... 8)
            let subtype = indices(into: Self.tokenCharacters, length: 1 ... 8)
            let names = (0 ..< generator.integer(in: 0 ... 4)).map { _ in indices(into: Self.tokenCharacters, length: 1 ... 6) }
            let values = (0 ..< 4).map { _ in indices(into: Self.valueCharacters, length: 0 ... 8) }
            let typeText = String(type.map { Self.tokenCharacters[$0] })
            let subtypeText = String(subtype.map { Self.tokenCharacters[$0] })
            // A position suffix keeps the names distinct, whatever their case.
            let parameterList = names.enumerated().map { index, name in
                (String(name.map { Self.tokenCharacters[$0] }) + "\(index)", String(values[index].map { Self.valueCharacters[$0] }))
            }
            let built = try? MediaType(
                type: typeText,
                subtype: subtypeText,
                parameters: parameterList.map { try MediaType.Parameter(name: $0.0, value: $0.1) }
            )
            let expected = try #require(built)

            let actual = try MediaType(expected.fieldValue)

            #expect(actual == expected)
            #expect(actual.type == typeText)
            #expect(actual.subtype == subtypeText)
            #expect(actual.parameters.map(\.name) == parameterList.map(\.0))
            #expect(actual.parameters.map(\.value) == parameterList.map(\.1))
            #expect(actual.fieldValue == expected.fieldValue)
        }
    }

    @Test("Changing the case of the type, subtype, parameter names and a charset value leaves a media type equal, with an equal hash", .tags(.randomized))
    func caseInsensitivity() async {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            func token() -> [Int] {
                (0 ..< generator.integer(in: 1 ... 8)).map { _ in generator.integer(in: 0 ..< Self.tokenCharacters.count) }
            }
            let type = token()
            let subtype = token()
            let charset = token()
            let flips = (0 ..< 32).map { _ in generator.bernoulli(0.5) }
            let flipped = { (text: String, offset: Int) in
                String(text.enumerated().map { index, character in
                    flips[(index + offset) % flips.count] ? Character(character.uppercased()) : Character(character.lowercased())
                })
            }
            let typeText = String(type.map { Self.tokenCharacters[$0] })
            let subtypeText = String(subtype.map { Self.tokenCharacters[$0] })
            let charsetText = String(charset.map { Self.tokenCharacters[$0] })
            let expected = try MediaType("\(typeText)/\(subtypeText);charset=\(charsetText);format=Flowed")
            let fieldValue = "\(flipped(typeText, 0))/\(flipped(subtypeText, 8));\(flipped("charset", 16))=\(flipped(charsetText, 24));format=Flowed"

            let actual = try MediaType(fieldValue)

            #expect(actual == expected)
            #expect(actual.hashValue == expected.hashValue)
        }
    }

    @Test("Any media type's parameters, shuffled and with their names' case changed, leave it equal, with an equal hash (RFC 6838 §4.3)", .tags(.randomized))
    func parameterOrder() async {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            func text(from characters: [Character], length: ClosedRange<Int>) -> String {
                String((0 ..< generator.integer(in: length)).map { _ in characters[generator.integer(in: 0 ..< characters.count)] })
            }
            // A position suffix keeps the names distinct, whatever their case. One time in four
            // the first is charset, whose value compares case-insensitively.
            let parameterList = (0 ..< generator.integer(in: 0 ... 12)).map { index in
                (index == 0 && generator.bernoulli(0.25) ? "charset" : text(from: Self.tokenCharacters, length: 1 ... 6) + "\(index)", text(from: Self.valueCharacters, length: 0 ... 8))
            }
            // Fisher-Yates through the generator's platform-stable integer(in:), so the order
            // reproduces from the seed.
            var shuffled = parameterList
            for index in shuffled.indices.dropLast().reversed() {
                shuffled.swapAt(index, generator.integer(in: index ..< shuffled.count))
            }
            let flips = (0 ..< shuffled.count).map { _ in generator.bernoulli(0.5) }
            let reordered = zip(shuffled, flips).map { parameter, flip in (flip ? parameter.0.uppercased() : parameter.0.lowercased(), parameter.1) }
            let expected = try MediaType(type: "text", subtype: "plain", parameters: parameterList.map { try MediaType.Parameter(name: $0.0, value: $0.1) })

            let actual = try MediaType(type: "text", subtype: "plain", parameters: reordered.map { try MediaType.Parameter(name: $0.0, value: $0.1) })

            #expect(actual == expected)
            #expect(actual.hashValue == expected.hashValue)
        }
    }

    @Test("Equality of any two media types agrees with comparing every parameter against every other, its names and a charset value read case-insensitively", .tags(.randomized))
    func equalityAgreesWithPairwiseReference() async {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })
        // Few names and values, so two drawn media types often share parameters, and often all
        // of them.
        let names: [String] = ["a", "A", "b", "charset", "CharSet"]
        let values: [String] = ["x", "X", "utf-8", "UTF-8"]

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            func mediaType() throws -> MediaType {
                var parameters: [MediaType.Parameter] = []
                for _ in 0 ..< generator.integer(in: 0 ... 3) {
                    let parameter = try MediaType.Parameter(name: names[generator.integer(in: 0 ..< names.count)], value: values[generator.integer(in: 0 ..< values.count)])
                    if !parameters.contains(where: { $0.name.lowercased() == parameter.name.lowercased() }) { parameters.append(parameter) }
                }
                return try MediaType(type: generator.bernoulli(0.5) ? "text" : "TEXT", subtype: "plain", parameters: parameters)
            }
            let lhs = try mediaType()
            let rhs = try mediaType()
            // The naive reference: same type and subtype ignoring case, as many parameters, and
            // each one's name and value found among the other's.
            func matches(_ first: MediaType.Parameter, _ second: MediaType.Parameter) -> Bool {
                let name = first.name.lowercased()
                return name == second.name.lowercased() && (name == "charset" ? first.value.lowercased() == second.value.lowercased() : first.value == second.value)
            }
            let expected = lhs.type.lowercased() == rhs.type.lowercased()
                && lhs.parameters.count == rhs.parameters.count
                && lhs.parameters.allSatisfy { parameter in rhs.parameters.contains { matches(parameter, $0) } }

            let actual = lhs == rhs

            #expect(actual == expected)
            if actual { #expect(lhs.hashValue == rhs.hashValue) }
        }
    }

    @Test("Any quoted-string parameter value holding obs-text reads as UTF-8 when the field is UTF-8 and as ISO-8859-1 otherwise, and setValue sends the same bytes back (RFC 9110 §5.5)", .tags(.randomized))
    func obsTextRoundTrip() async {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })
        // Pieces of the value as sent and as read: ASCII, the two bytes a quoted-string escapes,
        // and `é` as UTF-8, beside any byte from 0x80 up drawn below.
        let pieces: [(sent: [UInt8], read: [UInt8])] = [
            (Array("a".utf8), Array("a".utf8)),
            (Array(" ".utf8), Array(" ".utf8)),
            (Array("\t;=".utf8), Array("\t;=".utf8)),
            (Array("\\\"".utf8), Array("\"".utf8)),
            (Array("\\\\".utf8), Array("\\".utf8)),
            ([0xC3, 0xA9], [0xC3, 0xA9]),
        ]

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            // The first piece is never ASCII, so the value always holds obs-text and is sent as a
            // quoted-string rather than a token.
            var drawn: [(sent: [UInt8], read: [UInt8])] = []
            for index in 0 ..< generator.integer(in: 1 ... 12) {
                if index == 0 || generator.bernoulli(0.5) {
                    let byte = UInt8(generator.integer(in: 0x80 ... 0xFF))
                    drawn.append(([byte], [byte]))
                } else {
                    drawn.append(pieces[generator.integer(in: 0 ..< pieces.count)])
                }
            }
            let line: [UInt8] = Array("text/plain;p=\"".utf8) + drawn.flatMap(\.sent) + Array("\"".utf8)
            let read: [UInt8] = drawn.flatMap(\.read)
            // The naive reference: a field whose bytes are UTF-8 reads as that UTF-8, and any
            // other as ISO-8859-1, each byte the character of the same number.
            let isUTF8 = String(validating: line, as: UTF8.self) != nil
            let expectedValues: [String] = [isUTF8 ? String(decoding: read, as: UTF8.self) : String(String.UnicodeScalarView(read.map { Unicode.Scalar($0) }))]
            let expectedBytes: [[UInt8]] = [line]
            let fields = HTTPFields([HTTPField(name: .contentType, value: line)])

            let actual = try #require(try fields.value(MediaType.self))
            var sent = HTTPFields()
            sent.setValue(actual)

            #expect(actual.parameters.map(\.value) == expectedValues)
            #expect(sent[fields: .contentType].map { $0.withUnsafeBytesOfValue { Array($0) } } == expectedBytes)
        }
    }
}
