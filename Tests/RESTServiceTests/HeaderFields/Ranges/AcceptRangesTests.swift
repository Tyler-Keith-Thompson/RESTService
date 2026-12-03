import HTTPTypes
import RESTService
import Testing

@Suite("AcceptRanges")
struct AcceptRangesTests {
    // MARK: Parsing

    @Test("RFC 9110 §14.3's examples parse to their one unit", arguments: ["bytes", "none"])
    func rfcExamples(fieldValue: String) throws {
        let expectedNames: [String] = [fieldValue]

        let actual = try AcceptRanges(fieldValue)

        #expect(actual.units.map(\.name) == expectedNames)
    }

    @Test("bytes in any case is RangeUnit.bytes, kept as written")
    func bytes() throws {
        let expected: [RangeUnit] = [.bytes]
        let expectedNames: [String] = ["Bytes"]

        let actual = try AcceptRanges("Bytes")

        #expect(actual.units == expected)
        #expect(actual.units.map(\.name) == expectedNames)
    }

    @Test("Units are listed in order, each as written, a unit listed twice kept twice")
    func order() throws {
        let expectedNames: [String] = ["items", "bytes", "x-unit", "bytes"]

        let actual = try AcceptRanges("items, bytes,x-unit ,bytes")

        #expect(actual.units.map(\.name) == expectedNames)
    }

    @Test("Any token is a range unit (RFC 9110 §14.1), registered or not", arguments: ["a", "9", "!#$%&'*+-.^_`|~", "x-custom"])
    func anyToken(fieldValue: String) throws {
        let expectedNames: [String] = [fieldValue]

        let actual = try AcceptRanges(fieldValue)

        #expect(actual.units.map(\.name) == expectedNames)
    }

    @Test("Optional whitespace and empty elements around and between units are skipped (RFC 9110 §5.6.1.2)")
    func recipientListForm() throws {
        let expected: [RangeUnit] = try [.bytes, RangeUnit("items")]

        let actual = try AcceptRanges(" ,\tbytes , ,items,\t")

        #expect(actual.units == expected)
    }

    @Test("A field on two lines reads as one list, in order")
    func repeatedField() throws {
        var fields = HTTPFields()
        fields.append(HTTPField(name: .acceptRanges, value: "items"))
        fields.append(HTTPField(name: .acceptRanges, value: "bytes"))
        let expected: [RangeUnit] = try [RangeUnit("items"), .bytes]

        let actual = try fields.value(AcceptRanges.self)

        #expect(actual?.units == expected)
    }

    @Test("A response without Accept-Ranges reads as nil")
    func absentIsNil() throws {
        let fields: HTTPFields = [.contentType: "text/plain"]

        let actual = try fields.value(AcceptRanges.self)

        #expect(actual == nil)
    }

    // MARK: Equality

    @Test("Lists are equal when their units match in order, each ignoring case")
    func equality() throws {
        let sut = try AcceptRanges("bytes, items")
        let recased = try AcceptRanges("BYTES, Items")
        let reordered = try AcceptRanges("items, bytes")
        let shorter = try AcceptRanges("bytes")

        #expect(sut == recased)
        #expect(sut.hashValue == recased.hashValue)
        #expect(sut != reordered)
        #expect(sut != shorter)
    }

    // MARK: Serializing

    @Test("The value is sent as its units in order, as written, separated by a comma and a space")
    func serializing() throws {
        let sut = try AcceptRanges([.bytes, RangeUnit("X-Items")])
        let expected: String = "bytes, X-Items"
        var fields = HTTPFields()

        fields.setValue(sut)

        #expect(sut.fieldValue == expected)
        #expect(fields[.acceptRanges] == expected)
    }

    // MARK: Errors

    @Test("A value with no units throws MalformedRangeRequestField, as acceptable-ranges is 1#range-unit", arguments: ["", " ", "\t", ",", " , ,\t"])
    func empty(fieldValue: String) {
        #expect(throws: MalformedRangeRequestField()) { try AcceptRanges(fieldValue) }
    }

    @Test("An element that isn't a token, or two units with no comma between them, throws MalformedRangeRequestField", arguments: [
        "bytes items", "bytes;q=1", "bytes=0-1", "\"bytes\"", "byt\u{E9}s", "bytes\u{01}", "bytes\n", "(bytes)", "bytes/1",
    ])
    func malformed(fieldValue: String) {
        #expect(throws: MalformedRangeRequestField()) { try AcceptRanges(fieldValue) }
    }

    @Test("Building a list of no units throws MalformedRangeRequestField")
    func buildingEmpty() {
        #expect(throws: MalformedRangeRequestField()) { try AcceptRanges([]) }
    }
}
