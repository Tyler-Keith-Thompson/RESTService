// Property tests of entity tags: any tag serializes and parses back to itself, If-Match and
// If-None-Match lists do too through any spelling RFC 9110 §5.6.1.2 has a recipient accept, the
// two comparisons agree with RFC 9110 §8.8.3.2's definitions written out naively, and the
// date fields round-trip any whole second they can carry.
// propertyCheck draws only each case's seed, with the generator's raw next(); the case's values
// come from a SwiftPRNG generator with that seed through its platform-stable draws, so a failure's
// reported input is a seed that reproduces it on every platform and Swift release, with `seeds`
// set to `Gen<UInt64>.always(<seed>)`.

import Foundation
import Generators
import PropertyBased
import RESTService
import RESTServiceTestSupport
import Sampling
import Testing

@Suite("EntityTag: properties")
struct EntityTagPropertyTests {
    /// Characters an opaque tag may hold, chosen so tags collide often: etagc's edges (`!`, `#`,
    /// `~`), the delimiters a list reads (`,`, `*`, `/`, `W`), a backslash, and obs-text.
    static let tagCharacters: [Character] = Array("!#~,*/W\\a1éß日")

    @Test("Any entity tag serializes and parses back to itself", .tags(.randomized))
    func roundTrip() async {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            let opaque = (0 ..< generator.integer(in: 0 ... 8)).map { _ in generator.integer(in: 0 ..< Self.tagCharacters.count) }
            let isWeak = generator.bernoulli(0.5)
            let opaqueTag = String(opaque.map { Self.tagCharacters[$0] })
            let expected = try EntityTag(opaqueTag: opaqueTag, isWeak: isWeak)

            let actual = try EntityTag(expected.fieldValue)

            #expect(actual == expected)
            #expect(actual.opaqueTag == opaqueTag)
            #expect(actual.isWeak == isWeak)
            #expect(actual.fieldValue == expected.fieldValue)
        }
    }

    @Test("Any list of tags, spelled with any optional whitespace and empty elements, parses to the same tags", .tags(.randomized))
    func listRoundTrip() async {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            let tags = (0 ..< generator.integer(in: 0 ... 5)).map { _ in
                let opaque = (0 ..< generator.integer(in: 0 ... 4)).map { _ in generator.integer(in: 0 ..< Self.tagCharacters.count) }
                return (opaque, generator.bernoulli(0.5))
            }
            let separators = (0 ..< 7).map { _ in generator.integer(in: 0 ... 5) }
            let spellings = [",", ", ", " ,", "\t,\t", ", ,", ",,"]
            let expected = try tags.map { opaque, isWeak in
                try EntityTag(opaqueTag: String(opaque.map { Self.tagCharacters[$0] }), isWeak: isWeak)
            }
            // Leading and trailing separators make empty elements at the ends too.
            let fieldValue = spellings[separators[0]]
                + expected.enumerated().map { index, tag in tag.fieldValue + spellings[separators[(index + 1) % separators.count]] }.joined()

            let actualIfMatch = try IfMatch(fieldValue)
            let actualIfNoneMatch = try IfNoneMatch(fieldValue)
            let actualSerialized = try IfNoneMatch(IfNoneMatch.entityTags(expected).fieldValue)

            #expect(actualIfMatch == .entityTags(expected))
            #expect(actualIfNoneMatch == .entityTags(expected))
            #expect(actualSerialized == .entityTags(expected))
        }
    }

    @Test("Strong and weak comparison agree with RFC 9110 §8.8.3.2's definitions", .tags(.randomized))
    func comparisonMatchesReference() async {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            // Two characters, so equal opaque tags are common.
            func opaque() -> [Int] {
                (0 ..< generator.integer(in: 0 ... 2)).map { _ in generator.integer(in: 0 ... 1) }
            }
            let first = opaque()
            let firstIsWeak = generator.bernoulli(0.5)
            let second = opaque()
            let secondIsWeak = generator.bernoulli(0.5)
            let firstText = String(first.map { ["a", "é"][$0] })
            let secondText = String(second.map { ["a", "é"][$0] })
            let sut = try EntityTag(opaqueTag: firstText, isWeak: firstIsWeak)
            let other = try EntityTag(opaqueTag: secondText, isWeak: secondIsWeak)
            let sameBytes = Array(firstText.utf8) == Array(secondText.utf8)
            let expectedStrong = !firstIsWeak && !secondIsWeak && sameBytes
            let expectedWeak = sameBytes
            let expectedEqual = firstIsWeak == secondIsWeak && sameBytes

            let actualStrong = sut.strongly(matches: other)
            let actualWeak = sut.weakly(matches: other)
            let actualEqual = sut == other

            #expect(actualStrong == expectedStrong)
            #expect(actualStrong == other.strongly(matches: sut))
            #expect(actualWeak == expectedWeak)
            #expect(actualWeak == other.weakly(matches: sut))
            #expect(actualEqual == expectedEqual)
            #expect(!actualEqual || sut.hashValue == other.hashValue)
        }
    }

    @Test("Any whole second in the years 0000 through 9999 round-trips through Last-Modified, If-Modified-Since and If-Unmodified-Since, or reads back as 1900-01-01 00:00:00 UTC before 1900", .tags(.randomized))
    func dateFieldsRoundTrip() async {
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            // 0000-01-01 00:00:00 through 9999-12-31 23:59:59 UTC.
            let seconds = generator.integer(in: -62_167_219_200 ... 253_402_300_799)
            let date = Date(timeIntervalSince1970: TimeInterval(seconds))
            let expected = Date(timeIntervalSince1970: TimeInterval(max(seconds, -2_208_988_800)))

            let actualLastModified = try LastModified(LastModified(date).fieldValue, context: receivedAt)
            let actualIfModifiedSince = try IfModifiedSince(IfModifiedSince(date).fieldValue, context: receivedAt)
            let actualIfUnmodifiedSince = try IfUnmodifiedSince(IfUnmodifiedSince(date).fieldValue, context: receivedAt)

            #expect(actualLastModified.date == expected)
            #expect(actualIfModifiedSince.date == expected)
            #expect(actualIfUnmodifiedSince.date == expected)
        }
    }

    @Test("Any list of tags holding obs-text reads as UTF-8 when the field is UTF-8 and as ISO-8859-1 otherwise, is sent as the same bytes, and matches a tag exactly when their bytes are equal (RFC 9110 §5.5, §8.8.3.2)", .tags(.randomized))
    func obsTextRoundTrip() async {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })
        // Pieces of an opaque tag beside any byte from 0x80 up drawn below: etagc's ASCII edges,
        // a backslash, which an opaque tag holds unescaped, and `é` as UTF-8.
        let pieces: [[UInt8]] = [Array("!".utf8), Array("#~".utf8), Array("a".utf8), Array("\\".utf8), [0xC3, 0xA9]]

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            let tags: [(opaqueTag: [UInt8], isWeak: Bool)] = (0 ..< generator.integer(in: 1 ... 4)).map { _ in
                let opaqueTag = (0 ..< generator.integer(in: 0 ... 6)).flatMap { _ in
                    generator.bernoulli(0.5) ? [UInt8(generator.integer(in: 0x80 ... 0xFF))] : pieces[generator.integer(in: 0 ..< pieces.count)]
                }
                return (opaqueTag, generator.bernoulli(0.5))
            }
            let line: [UInt8] = Array(tags.map { (tag: (opaqueTag: [UInt8], isWeak: Bool)) in Array((tag.isWeak ? "W/\"" : "\"").utf8) + tag.opaqueTag + Array("\"".utf8) }.joined(separator: Array(", ".utf8)))
            // The naive reference: a field whose bytes are UTF-8 reads as that UTF-8, and any
            // other as ISO-8859-1, each byte the character of the same number.
            let isUTF8 = String(validating: line, as: UTF8.self) != nil
            let expectedOpaqueTags: [String] = tags.map { tag in isUTF8 ? String(decoding: tag.opaqueTag, as: UTF8.self) : String(String.UnicodeScalarView(tag.opaqueTag.map { Unicode.Scalar($0) })) }
            let expectedBytes: [[UInt8]] = [line]
            let fields = HTTPFields([HTTPField(name: .ifNoneMatch, value: line)])

            let actual = try #require(try fields.value(IfNoneMatch.self))
            var sent = HTTPFields()
            sent.setValue(actual)

            guard case .entityTags(let entityTags) = actual else {
                Issue.record("Expected entity tags, got \(actual)")
                return
            }
            #expect(entityTags.map(\.opaqueTag) == expectedOpaqueTags)
            #expect(sent[fields: .ifNoneMatch].map { $0.withUnsafeBytesOfValue { Array($0) } } == expectedBytes)
            // A tag read from its own field, alone, matches exactly the tags whose bytes are its.
            for (index, tag) in tags.enumerated() {
                let alone = HTTPFields([HTTPField(name: .eTag, value: Array("\"".utf8) + tag.opaqueTag + Array("\"".utf8))])
                let entityTag = try #require(try alone.value(EntityTag.self))
                let expectedMatches: [Bool] = tags.map { $0.opaqueTag == tag.opaqueTag }

                #expect(entityTags.map { $0.weakly(matches: entityTag) } == expectedMatches, "tag \(index)")
            }
        }
    }
}
