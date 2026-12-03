// Property tests of UserAgent: any value built from products and comments serializes and parses
// back to itself, with a single space between elements; and any spelling RFC 9110 allows (any run
// of spaces and tabs as RWS, OWS around the value, comments with any characters escaped or not)
// parses to the elements a model holds.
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

@Suite("UserAgent: properties")
struct UserAgentPropertyTests {
    /// Tokens for names and versions, with tchar's symbols.
    static let tokens: [String] = ["Mozilla", "5.0", "libwww", "2.17b3", "a", "9", "!#$%&'*+-.^_`|~", "x-y"]
    /// Pieces of a comment's text: letters, spaces, tabs, delimiters, parentheses, backslashes,
    /// quotes and characters beyond ASCII.
    static let commentPieces: [String] = ["a", "KHTML", " ", "\t", ";", ",", "(", ")", "\\", "\"", "/", "\u{E9}", "\u{1F600}", "x y"]
    static let whitespace: [String] = [" ", "  ", "\t", " \t ", "\t\t"]
    static let around: [String] = ["", "", " ", "\t", " \t"]

    @Test("Any value built from products and comments serializes and parses back to itself", .tags(.randomized))
    func roundTrip() async {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            func product() throws -> Product {
                let name = Self.tokens[generator.integer(in: 0 ..< Self.tokens.count)]
                let version = generator.bernoulli(0.5) ? Self.tokens[generator.integer(in: 0 ..< Self.tokens.count)] : nil
                return try Product(name: name, version: version)
            }
            let first = try product()
            let rest: [ProductOrComment] = try (0 ..< generator.integer(in: 0 ... 5)).map { _ in
                guard generator.bernoulli(0.5) else { return .product(try product()) }
                return .comment((0 ..< generator.integer(in: 0 ... 4)).map { _ in Self.commentPieces[generator.integer(in: 0 ..< Self.commentPieces.count)] }.joined())
            }
            let expected = try UserAgent(first, rest)
            let expectedElements: [ProductOrComment] = [.product(first)] + rest
            // The naive serialization: a single space between elements, and in each comment a
            // backslash before every parenthesis and backslash and nowhere else.
            func spelled(_ element: ProductOrComment) -> String {
                switch element {
                case let .product(product): product.version.map { "\(product.name)/\($0)" } ?? product.name
                case let .comment(text): "(" + text.unicodeScalars.map { "()\\".unicodeScalars.contains($0) ? "\\\($0)" : "\($0)" }.joined() + ")"
                }
            }
            let expectedFieldValue = expectedElements.map(spelled).joined(separator: " ")

            let actual = try UserAgent(expected.fieldValue)

            #expect(actual == expected, "\(expected.fieldValue)")
            #expect(actual.elements == expectedElements)
            #expect(expected.fieldValue == expectedFieldValue)
            #expect(actual.fieldValue == expected.fieldValue)
        }
    }

    @Test("Any spelling RFC 9110 allows parses to the model's elements", .tags(.randomized))
    func anySpelling() async {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            func pick(_ choices: [String]) -> String { choices[generator.integer(in: 0 ..< choices.count)] }
            func product() throws -> (Product, String) {
                let name = pick(Self.tokens)
                let version = generator.bernoulli(0.5) ? pick(Self.tokens) : nil
                return (try Product(name: name, version: version), version.map { "\(name)/\($0)" } ?? name)
            }
            // A comment's text, and a spelling of it: each character that is a parenthesis or a
            // backslash escaped, any other escaped or not.
            func comment() -> (String, String) {
                let text = (0 ..< generator.integer(in: 0 ... 4)).map { _ in pick(Self.commentPieces) }.joined()
                let spelled = text.unicodeScalars.map { scalar -> String in
                    let mustEscape = scalar == "(" || scalar == ")" || scalar == "\\"
                    let escapes = mustEscape || (scalar.isASCII && generator.bernoulli(0.25))
                    return (escapes ? "\\" : "") + String(scalar)
                }.joined()
                return (text, "(" + spelled + ")")
            }
            let (first, firstSpelling) = try product()
            var expected: [ProductOrComment] = [.product(first)]
            var fieldValue = pick(Self.around) + firstSpelling
            for _ in 0 ..< generator.integer(in: 0 ... 5) {
                fieldValue += pick(Self.whitespace)
                if generator.bernoulli(0.5) {
                    let (next, spelling) = try product()
                    expected.append(.product(next))
                    fieldValue += spelling
                } else {
                    let (text, spelling) = comment()
                    expected.append(.comment(text))
                    fieldValue += spelling
                }
            }
            fieldValue += pick(Self.around)

            let actual = try UserAgent(fieldValue)

            #expect(actual.elements == expected, "\(fieldValue)")
        }
    }

    @Test("Any comment holding obs-text reads as UTF-8 when the field is UTF-8 and as ISO-8859-1 otherwise, and setValue sends the same bytes back (RFC 9110 §5.5)", .tags(.randomized))
    func obsTextRoundTrip() async {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })
        // Pieces of the comment as sent and as read: ASCII, the three bytes a comment escapes,
        // and `é` as UTF-8, beside any byte from 0x80 up drawn below.
        let pieces: [(sent: [UInt8], read: [UInt8])] = [
            (Array("a".utf8), Array("a".utf8)),
            (Array(" ".utf8), Array(" ".utf8)),
            (Array("\t;\"".utf8), Array("\t;\"".utf8)),
            (Array("\\(".utf8), Array("(".utf8)),
            (Array("\\)".utf8), Array(")".utf8)),
            (Array("\\\\".utf8), Array("\\".utf8)),
            ([0xC3, 0xA9], [0xC3, 0xA9]),
        ]

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            var drawn: [(sent: [UInt8], read: [UInt8])] = []
            for _ in 0 ..< generator.integer(in: 0 ... 12) {
                if generator.bernoulli(0.5) {
                    let byte = UInt8(generator.integer(in: 0x80 ... 0xFF))
                    drawn.append(([byte], [byte]))
                } else {
                    drawn.append(pieces[generator.integer(in: 0 ..< pieces.count)])
                }
            }
            let line: [UInt8] = Array("Example/1.0 (".utf8) + drawn.flatMap(\.sent) + Array(")".utf8)
            let read: [UInt8] = drawn.flatMap(\.read)
            // The naive reference: a field whose bytes are UTF-8 reads as that UTF-8, and any
            // other as ISO-8859-1, each byte the character of the same number.
            let isUTF8 = String(validating: line, as: UTF8.self) != nil
            let expectedRest: [ProductOrComment] = [.comment(isUTF8 ? String(decoding: read, as: UTF8.self) : String(String.UnicodeScalarView(read.map { Unicode.Scalar($0) })))]
            let expectedBytes: [[UInt8]] = [line]
            let fields = HTTPFields([HTTPField(name: .userAgent, value: line)])

            let actual = try #require(try fields.value(UserAgent.self))
            var sent = HTTPFields()
            sent.setValue(actual)

            #expect(actual.rest == expectedRest)
            #expect(sent[fields: .userAgent].map { $0.withUnsafeBytesOfValue { Array($0) } } == expectedBytes)
        }
    }
}
