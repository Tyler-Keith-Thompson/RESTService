import HTTPTypes
import RESTService
import Testing

@Suite("RangesSpecifier")
struct RangesSpecifierTests {
    // MARK: Parsing

    @Test("RFC 9110 §14.1.2's byte range examples parse to their ranges", arguments: [
        ("bytes=0-499", [RangeSpecifier.intRange(firstPosition: 0, lastPosition: 499)]),
        ("bytes=500-999", [.intRange(firstPosition: 500, lastPosition: 999)]),
        ("bytes=-500", [.suffixRange(suffixLength: 500)]),
        ("bytes=9500-", [.intRange(firstPosition: 9500, lastPosition: nil)]),
        ("bytes=0-0,-1", [.intRange(firstPosition: 0, lastPosition: 0), .suffixRange(suffixLength: 1)]),
        ("bytes= 0-999, 4500-5499, -1000", [.intRange(firstPosition: 0, lastPosition: 999), .intRange(firstPosition: 4500, lastPosition: 5499), .suffixRange(suffixLength: 1000)]),
        ("bytes=500-600,601-999", [.intRange(firstPosition: 500, lastPosition: 600), .intRange(firstPosition: 601, lastPosition: 999)]),
        ("bytes=500-700,601-999", [.intRange(firstPosition: 500, lastPosition: 700), .intRange(firstPosition: 601, lastPosition: 999)]),
    ])
    func rfcExamples(fieldValue: String, expected: [RangeSpecifier]) throws {
        let expectedUnit: RangeUnit = .bytes

        let actual = try RangesSpecifier(fieldValue)

        #expect(actual.unit == expectedUnit)
        #expect(actual.rangeSet == expected)
    }

    @Test("A range unit is read in any case and kept as written (RFC 9110 §14.1)")
    func unitCase() throws {
        let expectedName: String = "BYTES"
        let expectedUnit: RangeUnit = .bytes

        let actual = try RangesSpecifier("BYTES=0-1")

        #expect(actual.unit == expectedUnit)
        #expect(actual.unit.name == expectedName)
    }

    @Test("A unit other than bytes may hold other-ranges beside int-ranges and suffix-ranges (RFC 9110 §14.1.1)")
    func otherUnit() throws {
        let expectedName: String = "items"
        let expected: [RangeSpecifier] = [.otherRange("a..b"), .intRange(firstPosition: 3, lastPosition: 4), .suffixRange(suffixLength: 2), .otherRange("-"), .otherRange("x=y!~"), .otherRange("1-2-3")]

        let actual = try RangesSpecifier("items=a..b,3-4,-2,-,x=y!~,1-2-3")

        #expect(actual.unit.name == expectedName)
        #expect(actual.rangeSet == expected)
    }

    @Test("Leading zeros are read, and the range is sent without them")
    func leadingZeros() throws {
        let expected: [RangeSpecifier] = [.intRange(firstPosition: 7, lastPosition: 10), .suffixRange(suffixLength: 0)]
        let expectedFieldValue: String = "bytes=7-10, -0"

        let actual = try RangesSpecifier("bytes=007-010,-000")

        #expect(actual.rangeSet == expected)
        #expect(actual.fieldValue == expectedFieldValue)
    }

    @Test("Positions and lengths of 0 and of UInt64.max parse", arguments: [
        ("bytes=0-0", RangeSpecifier.intRange(firstPosition: 0, lastPosition: 0)),
        ("bytes=0-", .intRange(firstPosition: 0, lastPosition: nil)),
        ("bytes=-0", .suffixRange(suffixLength: 0)),
        ("bytes=0-18446744073709551615", .intRange(firstPosition: 0, lastPosition: .max)),
        ("bytes=18446744073709551615-18446744073709551615", .intRange(firstPosition: .max, lastPosition: .max)),
        ("bytes=18446744073709551615-", .intRange(firstPosition: .max, lastPosition: nil)),
        ("bytes=-18446744073709551615", .suffixRange(suffixLength: .max)),
    ])
    func boundaries(fieldValue: String, expected: RangeSpecifier) throws {
        let expectedRangeSet: [RangeSpecifier] = [expected]

        let actual = try RangesSpecifier(fieldValue)

        #expect(actual.rangeSet == expectedRangeSet)
    }

    @Test("A position or length past UInt64.max throws MalformedRangeRequestField rather than overflowing (RFC 9110 §14.1.2)", arguments: [
        "bytes=18446744073709551616-",
        "bytes=0-18446744073709551616",
        "bytes=-18446744073709551616",
        "bytes=18446744073709551616-18446744073709551617",
        "bytes=0-99999999999999999999999999999999",
        "bytes=0-1, -184467440737095516150",
        "items=18446744073709551616-",
    ])
    func overflow(fieldValue: String) {
        #expect(throws: MalformedRangeRequestField()) { try RangesSpecifier(fieldValue) }
    }

    @Test("An int-range whose last position is less than its first throws MalformedRangeRequestField (RFC 9110 §14.1.1)", arguments: [
        "bytes=5-4", "bytes=1-0", "bytes=0-1,10-9", "items=5-4", "bytes=18446744073709551615-18446744073709551614",
    ])
    func lastBeforeFirst(fieldValue: String) {
        #expect(throws: MalformedRangeRequestField()) { try RangesSpecifier(fieldValue) }
    }

    @Test("Optional whitespace and empty elements around and between ranges are skipped (RFC 9110 §5.6.1.2)")
    func recipientListForm() throws {
        let expected: [RangeSpecifier] = [.intRange(firstPosition: 0, lastPosition: 1), .intRange(firstPosition: 2, lastPosition: 3)]

        let actual = try RangesSpecifier(" \tbytes=, ,0-1 ,\t, 2-3 , ")

        #expect(actual.rangeSet == expected)
    }

    @Test("A request without Range reads as nil")
    func absentIsNil() throws {
        let fields: HTTPFields = [.accept: "*/*"]

        let actual = try fields.value(RangesSpecifier.self)

        #expect(actual == nil)
    }

    @Test("A Range on two lines throws, as the second line's unit and = make a bytes other-range")
    func repeatedField() {
        var fields = HTTPFields()
        fields.append(HTTPField(name: .range, value: "bytes=0-1"))
        fields.append(HTTPField(name: .range, value: "bytes=2-3"))

        #expect(throws: MalformedRangeRequestField()) { try fields.value(RangesSpecifier.self) }
    }

    // MARK: Equality

    @Test("Values are equal when their units match ignoring case and their ranges match in order")
    func equality() throws {
        let sut = try RangesSpecifier("bytes=0-1,-5")
        let recased = try RangesSpecifier("Bytes=0-1, -5")
        let reordered = try RangesSpecifier("bytes=-5,0-1")
        let otherUnit = try RangesSpecifier("items=0-1,-5")

        #expect(sut == recased)
        #expect(sut.hashValue == recased.hashValue)
        #expect(sut != reordered)
        #expect(sut != otherUnit)
    }

    @Test("Range units compare ignoring ASCII case (RFC 9110 §14.1)", arguments: [("bytes", "BYTES"), ("Items", "iTEMS"), ("x-unit", "X-UNIT")])
    func unitEquality(name: String, other: String) throws {
        let sut = try RangeUnit(name)
        let recased = try RangeUnit(other)

        #expect(sut == recased)
        #expect(sut.hashValue == recased.hashValue)
        #expect(sut.name == name)
    }

    // MARK: Serializing

    @Test("The value is sent as the unit as written, =, then the ranges separated by a comma and a space")
    func serializing() throws {
        let sut = try RangesSpecifier(unit: RangeUnit("Bytes"), rangeSet: [
            .intRange(firstPosition: 0, lastPosition: 499), .intRange(firstPosition: 9500, lastPosition: nil), .suffixRange(suffixLength: 500),
        ])
        let expected: String = "Bytes=0-499, 9500-, -500"
        var fields = HTTPFields()

        fields.setValue(sut)

        #expect(sut.fieldValue == expected)
        #expect(fields[.range] == expected)
    }

    @Test("An other-range is sent as written")
    func serializingOtherRange() throws {
        let sut = try RangesSpecifier(unit: RangeUnit("items"), rangeSet: [.otherRange("a..b"), .otherRange("-")])
        let expected: String = "items=a..b, -"

        let actual = sut.fieldValue

        #expect(actual == expected)
    }

    // MARK: Errors

    @Test("A value that breaks the grammar throws MalformedRangeRequestField", arguments: [
        "", " ", "bytes", "bytes=", "bytes=,", "bytes= , ,", "=0-1", "bytes =0-1", "bytes= =0-1", "by tes=0-1", "\"bytes\"=0-1",
        "bytes=0-1 2-3", "bytes=0-1;", "bytes=0- 1", "bytes=0 -1", "bytes=0-1\u{01}", "bytes=1-\u{E9}", "bytes=0-1\n", "bytes=0-1, bytes=2-3",
    ])
    func malformed(fieldValue: String) {
        #expect(throws: MalformedRangeRequestField()) { try RangesSpecifier(fieldValue) }
    }

    @Test("A bytes range that is an other-range throws MalformedRangeRequestField (RFC 9110 §14.1.2)", arguments: [
        "bytes=abc", "bytes=-", "bytes=0--1", "bytes=--1", "bytes=1-2-3", "bytes=0x10-", "bytes=0-1,a", "BYTES=a",
    ])
    func bytesOtherRange(fieldValue: String) {
        #expect(throws: MalformedRangeRequestField()) { try RangesSpecifier(fieldValue) }
    }

    @Test("An empty range set throws MalformedRangeRequestField, as range-set is 1#range-spec")
    func buildingEmpty() {
        #expect(throws: MalformedRangeRequestField()) { try RangesSpecifier(unit: .bytes, rangeSet: []) }
    }

    @Test("Building an int-range whose last position is less than its first throws MalformedRangeRequestField")
    func buildingLastBeforeFirst() {
        let rangeSet: [RangeSpecifier] = [.intRange(firstPosition: 0, lastPosition: 1), .intRange(firstPosition: 5, lastPosition: 4)]

        #expect(throws: MalformedRangeRequestField()) { try RangesSpecifier(unit: .bytes, rangeSet: rangeSet) }
    }

    @Test("Building an other-range that can't be sent, or in a bytes range set, throws MalformedRangeRequestField", arguments: [
        ("bytes", "a"), ("BYTES", "a"), ("items", ""), ("items", "a,b"), ("items", "a b"), ("items", "\u{E9}"), ("items", "a\u{7F}"),
        ("items", "0-5"), ("items", "5-"), ("items", "-5"), ("items", "5-4"), ("items", "18446744073709551616-"),
    ])
    func buildingOtherRange(unit: String, text: String) throws {
        let rangeUnit = try RangeUnit(unit)
        let rangeSet: [RangeSpecifier] = [.otherRange(text)]

        #expect(throws: MalformedRangeRequestField()) { try RangesSpecifier(unit: rangeUnit, rangeSet: rangeSet) }
    }

    @Test("A range unit name that isn't a token throws MalformedRangeRequestField", arguments: ["", " ", "by tes", "bytes=", "a,b", "\"bytes\"", "byt\u{E9}s"])
    func buildingMalformedUnit(name: String) {
        #expect(throws: MalformedRangeRequestField()) { try RangeUnit(name) }
    }
}
