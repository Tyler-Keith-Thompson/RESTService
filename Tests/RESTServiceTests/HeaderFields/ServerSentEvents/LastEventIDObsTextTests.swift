// A Last-Event-ID is a whole field value, whose field-vchar includes obs-text (RFC 9110 §5.5),
// which §5.5 has a recipient "treat ... as opaque data". A field whose bytes aren't all UTF-8
// reads as ISO-8859-1 text, each byte the character of the same number, and setValue sends it as
// those bytes. Each field is made from raw bytes, as a transport that keeps them makes it.

import HTTPTypes
import RESTService
import Testing

@Suite("Last-Event-ID: obs-text read and sent as opaque bytes")
struct LastEventIDObsTextTests {
    @Test("A Last-Event-ID holding the byte 0xE9 reads it as é and setValue sends the same bytes back (RFC 9110 §5.5)")
    func roundTrip() throws {
        let line: [UInt8] = Array("caf".utf8) + [0xE9, 0xFF, 0x80]
        let fields = HTTPFields([HTTPField(name: LastEventID.fieldName, value: line)])
        let expectedID: String = "caf\u{E9}\u{FF}\u{80}"
        let expectedBytes: [[UInt8]] = [line]

        let actual = try #require(try fields.value(LastEventID.self))
        var sent = HTTPFields()
        sent.setValue(actual)

        #expect(actual.id == expectedID)
        #expect(sent[fields: LastEventID.fieldName].map { $0.withUnsafeBytesOfValue { Array($0) } } == expectedBytes)
    }

    @Test("A Last-Event-ID holding é as UTF-8 reads as é and is sent as the same UTF-8")
    func utf8Unchanged() throws {
        let line: [UInt8] = Array("caf".utf8) + [0xC3, 0xA9]
        let fields = HTTPFields([HTTPField(name: LastEventID.fieldName, value: line)])
        let expected = try LastEventID("café")
        let expectedBytes: [[UInt8]] = [line]

        let actual = try #require(try fields.value(LastEventID.self))
        var sent = HTTPFields()
        sent.setValue(actual)

        #expect(actual == expected)
        #expect(sent[fields: LastEventID.fieldName].map { $0.withUnsafeBytesOfValue { Array($0) } } == expectedBytes)
    }

    @Test("A Last-Event-ID on two lines, one UTF-8 and one not, reads as one ID in ISO-8859-1 and is sent as its lines' bytes joined")
    func multipleLines() throws {
        let utf8Line: [UInt8] = [0xC3, 0xA9]
        let isoLatin1Line: [UInt8] = [0xE9]
        let fields = HTTPFields([HTTPField(name: LastEventID.fieldName, value: utf8Line), HTTPField(name: LastEventID.fieldName, value: isoLatin1Line)])
        let expectedID: String = "\u{C3}\u{A9}, \u{E9}"
        let expectedBytes: [[UInt8]] = [utf8Line + Array(", ".utf8) + isoLatin1Line]

        let actual = try #require(try fields.value(LastEventID.self))
        var sent = HTTPFields()
        sent.setValue(actual)

        #expect(actual.id == expectedID)
        #expect(sent[fields: LastEventID.fieldName].map { $0.withUnsafeBytesOfValue { Array($0) } } == expectedBytes)
    }

    @Test("A Last-Event-ID read from the byte 0xE9 is unequal to the same ID read from UTF-8 or made by a caller")
    func unequalToUTF8() throws {
        let isoLatin1Fields = HTTPFields([HTTPField(name: LastEventID.fieldName, value: Array("caf".utf8) + [0xE9])])
        let utf8Fields = HTTPFields([HTTPField(name: LastEventID.fieldName, value: Array("caf".utf8) + [0xC3, 0xA9])])
        let made = try LastEventID("café")

        let fromISOLatin1 = try #require(try isoLatin1Fields.value(LastEventID.self))
        let fromUTF8 = try #require(try utf8Fields.value(LastEventID.self))

        #expect(fromISOLatin1.id == fromUTF8.id)
        #expect(fromISOLatin1 != fromUTF8)
        #expect(fromISOLatin1 != made)
        #expect(fromUTF8 == made)
        #expect(Set([fromISOLatin1, fromUTF8, made]).count == 2)
    }
}
