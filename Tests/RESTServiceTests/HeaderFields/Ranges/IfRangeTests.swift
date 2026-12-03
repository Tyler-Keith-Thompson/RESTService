import Foundation
import HTTPTypes
import RESTService
import Testing

@Suite("IfRange")
struct IfRangeTests {
    static let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)

    // MARK: Parsing

    @Test("A strong entity tag parses as the tag, with spaces and tabs around it ignored", arguments: [#""xyzzy""#, #" "xyzzy""#, "\t\"xyzzy\" \t"])
    func entityTag(fieldValue: String) throws {
        let expected = try IfRange.Validator.entityTag(EntityTag(opaqueTag: "xyzzy"))

        let actual = try IfRange(fieldValue, context: Self.receivedAt)

        #expect(actual.validator == expected)
    }

    @Test("An empty opaque tag and one of obs-text parse", arguments: [(#""""#, ""), (#""caf\#u{E9}""#, "caf\u{E9}"), (#""W/a""#, "W/a")])
    func entityTagEdges(fieldValue: String, opaqueTag: String) throws {
        let expected = try IfRange.Validator.entityTag(EntityTag(opaqueTag: opaqueTag))

        let actual = try IfRange(fieldValue, context: Self.receivedAt)

        #expect(actual.validator == expected)
    }

    @Test("Each of the three HTTP-date forms parses to the same instant (RFC 9110 §5.6.7)", arguments: [
        "Sun, 06 Nov 1994 08:49:37 GMT", "Sunday, 06-Nov-94 08:49:37 GMT", "Sun Nov  6 08:49:37 1994", " Sun, 06 Nov 1994 08:49:37 GMT\t",
    ])
    func httpDate(fieldValue: String) throws {
        let expected = IfRange.Validator.httpDate(Date(timeIntervalSince1970: 784_111_777))

        let actual = try IfRange(fieldValue, context: Self.receivedAt)

        #expect(actual.validator == expected)
    }

    @Test("A date whose day name starts with W is a date, not a weak tag", arguments: ["Wed, 09 Nov 1994 08:49:37 GMT", "Wednesday, 09-Nov-94 08:49:37 GMT"])
    func dateStartingWithW(fieldValue: String) throws {
        let expected = IfRange.Validator.httpDate(Date(timeIntervalSince1970: 784_370_977))

        let actual = try IfRange(fieldValue, context: Self.receivedAt)

        #expect(actual.validator == expected)
    }

    @Test("An If-Range field is read from HTTPFields with the arrival date as context")
    func fromFields() throws {
        let fields: HTTPFields = [.ifRange: #""v2""#]
        let expected = try IfRange(entityTag: EntityTag(opaqueTag: "v2"))

        let actual = try fields.value(IfRange.self, context: Self.receivedAt)

        #expect(actual == expected)
    }

    @Test("A request without If-Range reads as nil")
    func absentIsNil() throws {
        let fields: HTTPFields = [.range: "bytes=0-1"]

        let actual = try fields.value(IfRange.self, context: Self.receivedAt)

        #expect(actual == nil)
    }

    // MARK: Building

    @Test("A date is kept to the second, and dates before 1900 and after 9999 move inside them")
    func datePrecision() {
        let cases: [(date: Date, expected: Date)] = [
            (Date(timeIntervalSince1970: 784_111_777.75), Date(timeIntervalSince1970: 784_111_777)),
            (Date(timeIntervalSince1970: -2_208_988_801), Date(timeIntervalSince1970: -2_208_988_800)),
            (Date(timeIntervalSince1970: 253_402_300_800), Date(timeIntervalSince1970: 253_402_300_799)),
        ]
        let expected: [IfRange.Validator] = cases.map { .httpDate($0.expected) }

        let actual = cases.map { IfRange(date: $0.date).validator }

        #expect(actual == expected)
    }

    // MARK: Serializing

    @Test("An entity tag is sent in double quotes, and a date as an IMF-fixdate")
    func serializing() throws {
        let tagged = try IfRange(entityTag: EntityTag(opaqueTag: "xyzzy"))
        let dated = IfRange(date: Date(timeIntervalSince1970: 784_111_777))
        let expectedTagged: String = #""xyzzy""#
        let expectedDated: String = "Sun, 06 Nov 1994 08:49:37 GMT"
        var fields = HTTPFields()

        fields.setValue(tagged)

        #expect(tagged.fieldValue == expectedTagged)
        #expect(dated.fieldValue == expectedDated)
        #expect(fields[.ifRange] == expectedTagged)
    }

    @Test("A date sent in another form is sent back as an IMF-fixdate")
    func normalizesDate() throws {
        let sut = try IfRange("Sunday, 06-Nov-94 08:49:37 GMT", context: Self.receivedAt)
        let expected: String = "Sun, 06 Nov 1994 08:49:37 GMT"

        let actual = sut.fieldValue

        #expect(actual == expected)
    }

    // MARK: Errors

    @Test("A weak entity tag throws MalformedRangeRequestField, as RFC 9110 §13.1.5 has a client never send one", arguments: [#"W/"xyzzy""#, #" W/"""#, #"W/"a""#])
    func weakTag(fieldValue: String) {
        #expect(throws: MalformedRangeRequestField()) { try IfRange(fieldValue, context: Self.receivedAt) }
    }

    @Test("Making a value of a weak entity tag throws MalformedRangeRequestField (RFC 9110 §13.1.5)")
    func buildingWeakTag() throws {
        let weak = try EntityTag(opaqueTag: "xyzzy", isWeak: true)

        #expect(throws: MalformedRangeRequestField()) { try IfRange(entityTag: weak) }
    }

    @Test("A value that is neither one entity tag nor one HTTP-date throws MalformedRangeRequestField", arguments: [
        "", " ", "xyzzy", #"w/"a""#, "W/", "W", #""a" x"#, #""a", "b""#, #""a"#, #""a b""#, "Wed",
        "Sun, 06 Nov 1994 08:49:37 GMT, Sun, 06 Nov 1994 08:49:37 GMT", "Sun, 06 Nov 1994 08:49:37 gmt", "Sun, 31 Feb 1994 08:49:37 GMT",
        "784111777", "\"a\"\n",
    ])
    func malformed(fieldValue: String) {
        #expect(throws: MalformedRangeRequestField()) { try IfRange(fieldValue, context: Self.receivedAt) }
    }

    @Test("An If-Range on two lines throws, as the field is one validator")
    func repeatedField() {
        var fields = HTTPFields()
        fields.append(HTTPField(name: .ifRange, value: #""a""#))
        fields.append(HTTPField(name: .ifRange, value: #""b""#))

        #expect(throws: MalformedRangeRequestField()) { try fields.value(IfRange.self, context: Self.receivedAt) }
    }

    @Test("The values name their fields")
    func fieldNames() {
        let expected: [HTTPField.Name] = [.range, .acceptRanges, .ifRange]

        let actual = [RangesSpecifier.fieldName, AcceptRanges.fieldName, IfRange.fieldName]

        #expect(actual == expected)
    }
}
