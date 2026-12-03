// A product's comment holds obs-text (RFC 9110 §5.6.5, §10.1.5, §10.2.4), and RFC 9110 §5.5 has a
// recipient "treat ... as opaque data". A field whose bytes aren't all UTF-8 reads as ISO-8859-1
// text, each byte the character of the same number, and setValue sends it as those bytes. Each
// field is made from raw bytes, as a transport that keeps them makes it.

import HTTPTypes
import RESTService
import Testing

@Suite("User-Agent and Server: obs-text read and sent as opaque bytes")
struct ContextObsTextTests {
    static let isoLatin1Lines: [(name: String, line: [UInt8])] = [
        ("User-Agent", Array("Example/1.0 (caf".utf8) + [0xE9] + Array(")".utf8)),
        ("Server", Array("Example/1.0 (".utf8) + [0x80, 0xE9, 0xFF] + Array(") Other (a \\(b\\))".utf8)),
    ]

    @Test("A field holding the byte 0xE9 in a comment reads it as é and setValue sends the same bytes back (RFC 9110 §5.5)", arguments: isoLatin1Lines)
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

        let actual = name == .userAgent ? try readAndSent(UserAgent.self) : try readAndSent(Server.self)

        #expect(actual.fieldValue == expectedFieldValue)
        #expect(actual.sent[fields: name].map { $0.withUnsafeBytesOfValue { Array($0) } } == expectedBytes)
    }

    @Test("A User-Agent holding é as UTF-8 in a comment reads as é and is sent as the same UTF-8")
    func utf8Unchanged() throws {
        let line: [UInt8] = Array("Example/1.0 (caf".utf8) + [0xC3, 0xA9] + Array(")".utf8)
        let fields = HTTPFields([HTTPField(name: .userAgent, value: line)])
        let expectedRest: [ProductOrComment] = [.comment("café")]
        let expectedBytes: [[UInt8]] = [line]

        let actual = try #require(try fields.value(UserAgent.self))
        var sent = HTTPFields()
        sent.setValue(actual)

        #expect(actual.rest == expectedRest)
        #expect(sent[fields: .userAgent].map { $0.withUnsafeBytesOfValue { Array($0) } } == expectedBytes)
    }

    // User-Agent and Server take one value, so their lines can't be read as a list; comments that
    // mix UTF-8 with other bytes on one line show the same rule: the whole field reads one way.
    @Test("A User-Agent whose comments mix UTF-8 and other bytes reads as ISO-8859-1 throughout and is sent as the same bytes")
    func mixedComments() throws {
        let line: [UInt8] = Array("Example/1.0 (".utf8) + [0xC3, 0xA9] + Array(") (".utf8) + [0xE9] + Array(")".utf8)
        let fields = HTTPFields([HTTPField(name: .userAgent, value: line)])
        let expectedRest: [ProductOrComment] = [.comment("\u{C3}\u{A9}"), .comment("\u{E9}")]
        let expectedBytes: [[UInt8]] = [line]

        let actual = try #require(try fields.value(UserAgent.self))
        var sent = HTTPFields()
        sent.setValue(actual)

        #expect(actual.rest == expectedRest)
        #expect(sent[fields: .userAgent].map { $0.withUnsafeBytesOfValue { Array($0) } } == expectedBytes)
    }

    @Test("A User-Agent read from the byte 0xE9 is unequal to the same text read from UTF-8 or made by a caller")
    func unequalToUTF8() throws {
        let isoLatin1Fields = HTTPFields([HTTPField(name: .userAgent, value: Array("Example/1.0 (caf".utf8) + [0xE9] + Array(")".utf8))])
        let utf8Fields = HTTPFields([HTTPField(name: .userAgent, value: Array("Example/1.0 (caf".utf8) + [0xC3, 0xA9] + Array(")".utf8))])
        let made = try UserAgent(Product(name: "Example", version: "1.0"), [.comment("café")])

        let fromISOLatin1 = try #require(try isoLatin1Fields.value(UserAgent.self))
        let fromUTF8 = try #require(try utf8Fields.value(UserAgent.self))

        #expect(fromISOLatin1.fieldValue == fromUTF8.fieldValue)
        #expect(fromISOLatin1 != fromUTF8)
        #expect(fromISOLatin1 != made)
        #expect(fromUTF8 == made)
        #expect(Set([fromISOLatin1, fromUTF8, made]).count == 2)
    }
}
