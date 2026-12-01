// Last-Event-ID (WHATWG HTML §9.2.4): any non-empty ID that RFC 9110 §5.5 lets a field value
// carry is sent as it is, and anything else throws MalformedLastEventID rather than being sent
// changed.

import HTTPTypes
import RESTService
import Testing

@Suite("LastEventID")
struct LastEventIDTests {
    @Test("An ID is sent as it is, under Last-Event-ID", arguments: ["1", "abc-123", "a b", "a\tb", "日本", "id: 7", "\u{FEFF}x"])
    func sentAsItIs(_ id: String) throws {
        let expectedName = try #require(HTTPField.Name("Last-Event-ID"))
        let expectedFieldValue = id
        var fields = HTTPFields()

        let sut = try LastEventID(id)
        fields.setValue(sut)

        #expect(sut.id == expectedFieldValue)
        #expect(sut.fieldValue == expectedFieldValue)
        #expect(LastEventID.fieldName == expectedName)
        #expect(fields[expectedName] == expectedFieldValue)
    }

    @Test("A Last-Event-ID field reads back as the ID it carries")
    func readsBack() throws {
        let expected = try LastEventID("42")
        let name = try #require(HTTPField.Name("Last-Event-ID"))
        let fields: HTTPFields = [name: "42"]

        let actual = try fields.value(LastEventID.self)

        #expect(actual == expected)
    }

    @Test("An ID that is empty, holds a control character, or starts or ends with a space or tab throws MalformedLastEventID", arguments: ["", " 1", "1 ", "\t1", "1\t", "a\u{0}b", "a\u{1}b", "a\u{1F}b", "a\u{7F}b", "a\nb", "a\rb"])
    func refusesWhatCantBeSent(_ id: String) {
        let expected = MalformedLastEventID()

        #expect(throws: expected) { try LastEventID(id) }
    }

    @Test("try? gives no field for the empty ID of a stream that set none")
    func emptyIDSendsNothing() {
        let streamLastEventID = ""

        let actual = try? LastEventID(streamLastEventID)

        #expect(actual == nil)
    }
}
