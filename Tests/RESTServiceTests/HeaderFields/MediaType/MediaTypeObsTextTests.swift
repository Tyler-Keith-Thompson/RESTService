// A media type's parameter value can be a quoted-string, which holds obs-text (RFC 9110 §5.6.4),
// and RFC 9110 §5.5 has a recipient "treat ... as opaque data". A field whose bytes aren't all
// UTF-8 reads as ISO-8859-1 text, each byte the character of the same number, and setValue sends
// it as those bytes. Each field is made from raw bytes, as a transport that keeps them makes it.

import HTTPTypes
import RESTService
import Testing

@Suite("Content-Type and Accept-Patch: obs-text read and sent as opaque bytes")
struct MediaTypeObsTextTests {
    static let isoLatin1Lines: [(name: String, line: [UInt8])] = [
        ("Content-Type", Array("text/plain;p=\"caf".utf8) + [0xE9] + Array("\"".utf8)),
        ("Accept-Patch", Array("text/plain;p=\"caf".utf8) + [0xE9, 0xFF, 0x80] + Array("\", application/json".utf8)),
    ]

    @Test("A field holding the byte 0xE9 in a quoted-string reads it as é and setValue sends the same bytes back (RFC 9110 §5.5)", arguments: isoLatin1Lines)
    func roundTrip(field: (name: String, line: [UInt8])) throws {
        let name = try #require(HTTPField.Name(field.name))
        let fields = HTTPFields([HTTPField(name: name, value: field.line)])
        let expectedFieldValue = String(String.UnicodeScalarView(field.line.map { Unicode.Scalar($0) }))
        let expectedBytes: [[UInt8]] = [field.line]
        func readAndSent<Value: HTTPFieldValue>(_ type: Value.Type) throws -> (fieldValue: String, sent: HTTPFields) where Value.Context == Void {
            let value = try #require(try fields.value(type))
            var sent = HTTPFields()
            sent.setValue(value)
            return (value.fieldValue, sent)
        }

        let actual = name == .contentType ? try readAndSent(MediaType.self) : try readAndSent(AcceptPatch.self)

        #expect(actual.fieldValue == expectedFieldValue)
        #expect(actual.sent[fields: name].map { $0.withUnsafeBytesOfValue { Array($0) } } == expectedBytes)
    }

    @Test("A Content-Type holding é as UTF-8 in a quoted-string reads as é and is sent as the same UTF-8")
    func utf8Unchanged() throws {
        let line: [UInt8] = Array("text/plain;p=\"caf".utf8) + [0xC3, 0xA9] + Array("\"".utf8)
        let fields = HTTPFields([HTTPField(name: .contentType, value: line)])
        let expectedValue: String = "café"
        let expectedBytes: [[UInt8]] = [line]
        let expected = try MediaType(type: "text", subtype: "plain", parameters: [MediaType.Parameter(name: "p", value: expectedValue)])

        let actual = try #require(try fields.value(MediaType.self))
        var sent = HTTPFields()
        sent.setValue(actual)

        #expect(actual == expected)
        #expect(actual.parameters.map(\.value) == [expectedValue])
        #expect(sent[fields: .contentType].map { $0.withUnsafeBytesOfValue { Array($0) } } == expectedBytes)
    }

    @Test("An Accept-Patch on two lines, one UTF-8 and one not, reads as ISO-8859-1 throughout and is sent as its lines' bytes joined")
    func multipleLines() throws {
        let utf8Line: [UInt8] = Array("text/plain;p=\"".utf8) + [0xC3, 0xA9] + Array("\"".utf8)
        let isoLatin1Line: [UInt8] = Array("text/html;p=\"".utf8) + [0xE9] + Array("\"".utf8)
        let fields = HTTPFields([HTTPField(name: AcceptPatch.fieldName, value: utf8Line), HTTPField(name: AcceptPatch.fieldName, value: isoLatin1Line)])
        let expectedValues: [[String]] = [["\u{C3}\u{A9}"], ["\u{E9}"]]
        let expectedBytes: [[UInt8]] = [utf8Line + Array(", ".utf8) + isoLatin1Line]

        let actual = try #require(try fields.value(AcceptPatch.self))
        var sent = HTTPFields()
        sent.setValue(actual)

        #expect(actual.mediaTypes.map { $0.parameters.map(\.value) } == expectedValues)
        #expect(sent[fields: AcceptPatch.fieldName].map { $0.withUnsafeBytesOfValue { Array($0) } } == expectedBytes)
    }

    @Test("A Content-Type read from the byte 0xE9 is unequal to the same text read from UTF-8 or made by a caller")
    func unequalToUTF8() throws {
        let isoLatin1Fields = HTTPFields([HTTPField(name: .contentType, value: Array("text/plain;p=\"caf".utf8) + [0xE9] + Array("\"".utf8))])
        let utf8Fields = HTTPFields([HTTPField(name: .contentType, value: Array("text/plain;p=\"caf".utf8) + [0xC3, 0xA9] + Array("\"".utf8))])
        let made = try MediaType(type: "text", subtype: "plain", parameters: [MediaType.Parameter(name: "p", value: "café")])

        let fromISOLatin1 = try #require(try isoLatin1Fields.value(MediaType.self))
        let fromUTF8 = try #require(try utf8Fields.value(MediaType.self))

        #expect(fromISOLatin1.fieldValue == fromUTF8.fieldValue)
        #expect(fromISOLatin1 != fromUTF8)
        #expect(fromISOLatin1 != made)
        #expect(fromUTF8 == made)
        #expect(Set([fromISOLatin1, fromUTF8, made]).count == 2)
    }
}
