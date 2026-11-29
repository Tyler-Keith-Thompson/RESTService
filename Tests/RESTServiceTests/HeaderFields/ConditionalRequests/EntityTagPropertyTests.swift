// Property tests of entity tags: any tag serializes and parses back to itself, If-Match and
// If-None-Match lists do too through any spelling RFC 9110 §5.6.1.2 has a recipient accept, the
// two comparisons agree with RFC 9110 §8.8.3.2's definitions written out naively, and the
// date fields round-trip any whole second they can carry.

import Foundation
import PropertyBased
import RESTService
import RESTServiceTestSupport
import Testing

@Suite("EntityTag: properties")
struct EntityTagPropertyTests {
    /// Characters an opaque tag may hold, chosen so tags collide often: etagc's edges (`!`, `#`,
    /// `~`), the delimiters a list reads (`,`, `*`, `/`, `W`), a backslash, and obs-text.
    static let tagCharacters: [Character] = Array("!#~,*/W\\a1éß日")

    @Test("Any entity tag serializes and parses back to itself", .tags(.randomized))
    func roundTrip() async {
        let opaque = Gen.int(in: 0 ... Self.tagCharacters.count - 1).array(of: 0 ... 8)

        await propertyCheck(count: 500, input: opaque, Gen.bool) { opaque, isWeak in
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
        let opaque = Gen.int(in: 0 ... Self.tagCharacters.count - 1).array(of: 0 ... 4)
        let tags = zip(opaque, Gen.bool).array(of: 0 ... 5)
        let separators = Gen.int(in: 0 ... 5).array(of: 7)

        await propertyCheck(count: 500, input: tags, separators) { tags, separators in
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
        // Two characters, so equal opaque tags are common.
        let opaque = Gen.int(in: 0 ... 1).array(of: 0 ... 2)

        await propertyCheck(count: 500, input: opaque, Gen.bool, opaque, Gen.bool) { first, firstIsWeak, second, secondIsWeak in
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

    @Test("Any whole second in the years 0000 through 9999 round-trips through Last-Modified, If-Modified-Since and If-Unmodified-Since", .tags(.randomized))
    func dateFieldsRoundTrip() async {
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)
        // 0000-01-01 00:00:00 through 9999-12-31 23:59:59 UTC.
        let seconds = Gen.int64(in: -62_167_219_200 ... 253_402_300_799)

        await propertyCheck(count: 500, input: seconds) { seconds in
            let date = Date(timeIntervalSince1970: TimeInterval(seconds))

            let actualLastModified = try LastModified(LastModified(date).fieldValue, context: receivedAt)
            let actualIfModifiedSince = try IfModifiedSince(IfModifiedSince(date).fieldValue, context: receivedAt)
            let actualIfUnmodifiedSince = try IfUnmodifiedSince(IfUnmodifiedSince(date).fieldValue, context: receivedAt)

            #expect(actualLastModified.date == date)
            #expect(actualIfModifiedSince.date == date)
            #expect(actualIfUnmodifiedSince.date == date)
        }
    }
}
