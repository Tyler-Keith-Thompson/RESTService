// Property tests of IfRange: any strong entity tag and any whole second an HTTP-date can carry
// serialize and parse back to themselves, a weak tag always throws (RFC 9110 §13.1.5), and a field
// of a tag holding obs-text reads as UTF-8 when its bytes are UTF-8 and as ISO-8859-1 otherwise,
// and is sent as the same bytes (RFC 9110 §5.5).
// propertyCheck draws only each case's seed, with the generator's raw next(); the case's values
// come from a SwiftPRNG generator with that seed through its platform-stable draws, so a failure's
// reported input is a seed that reproduces it on every platform and Swift release, with `seeds`
// set to `Gen<UInt64>.always(<seed>)`.

import Foundation
import Generators
import HTTPTypes
import PropertyBased
import RESTService
import RESTServiceTestSupport
import Sampling
import Testing

@Suite("IfRange: properties")
struct IfRangePropertyTests {
    static let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)
    /// Characters an opaque tag may hold, with etagc's edges, the `W` and `/` of a weak tag's
    /// prefix, a backslash and obs-text.
    static let tagCharacters: [Character] = Array("!#~,*/W\\a1éß日")

    @Test("Any strong entity tag serializes and parses back to itself, and any weak one throws", .tags(.randomized))
    func entityTagRoundTrip() async {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            let opaqueTag = String((0 ..< generator.integer(in: 0 ... 8)).map { _ in Self.tagCharacters[generator.integer(in: 0 ..< Self.tagCharacters.count)] })
            let isWeak = generator.bernoulli(0.5)
            let entityTag = try EntityTag(opaqueTag: opaqueTag, isWeak: isWeak)
            func parse() throws -> IfRange {
                try IfRange(entityTag.fieldValue, context: Self.receivedAt)
            }

            guard !isWeak else {
                #expect(throws: MalformedRangeRequestField()) { try parse() }
                return
            }
            let actual = try parse()

            let expected = try IfRange(entityTag: entityTag)
            #expect(actual == expected)
            #expect(actual.fieldValue == expected.fieldValue)
            #expect(actual.validator == .entityTag(entityTag))
        }
    }

    @Test("Any whole second in the years 0000 through 9999 round-trips through If-Range, or reads back as 1900-01-01 00:00:00 UTC before 1900", .tags(.randomized))
    func dateRoundTrip() async {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            // 0000-01-01 00:00:00 through 9999-12-31 23:59:59 UTC.
            let seconds = generator.integer(in: -62_167_219_200 ... 253_402_300_799)
            let date = Date(timeIntervalSince1970: TimeInterval(seconds))
            let expected = IfRange.Validator.httpDate(Date(timeIntervalSince1970: TimeInterval(max(seconds, -2_208_988_800))))

            let actual = try IfRange(IfRange(date: date).fieldValue, context: Self.receivedAt)

            #expect(actual.validator == expected)
        }
    }

    @Test("Any strong tag holding obs-text reads as UTF-8 when the field is UTF-8 and as ISO-8859-1 otherwise, and is sent as the same bytes (RFC 9110 §5.5)", .tags(.randomized))
    func obsTextRoundTrip() async {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })
        // Pieces of an opaque tag beside any byte from 0x80 up drawn below: etagc's ASCII edges,
        // a backslash, and `é` as UTF-8.
        let pieces: [[UInt8]] = [Array("!".utf8), Array("#~".utf8), Array("a".utf8), Array("\\".utf8), [0xC3, 0xA9]]

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            let opaqueTag: [UInt8] = (0 ..< generator.integer(in: 0 ... 6)).flatMap { _ in
                generator.bernoulli(0.5) ? [UInt8(generator.integer(in: 0x80 ... 0xFF))] : pieces[generator.integer(in: 0 ..< pieces.count)]
            }
            let line: [UInt8] = Array("\"".utf8) + opaqueTag + Array("\"".utf8)
            // The naive reference: a field whose bytes are UTF-8 reads as that UTF-8, and any
            // other as ISO-8859-1, each byte the character of the same number.
            let isUTF8 = String(validating: line, as: UTF8.self) != nil
            let expectedFieldValue: String = isUTF8 ? String(decoding: line, as: UTF8.self) : String(String.UnicodeScalarView(line.map { Unicode.Scalar($0) }))
            let expectedBytes: [[UInt8]] = [line]
            let fields = HTTPFields([HTTPField(name: .ifRange, value: line)])

            let actual = try #require(try fields.value(IfRange.self, context: Self.receivedAt))
            var sent = HTTPFields()
            sent.setValue(actual)

            #expect(actual.fieldValue == expectedFieldValue)
            #expect(sent[fields: .ifRange].map { $0.withUnsafeBytesOfValue { Array($0) } } == expectedBytes)
        }
    }
}
