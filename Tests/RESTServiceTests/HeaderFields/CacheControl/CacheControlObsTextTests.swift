// A cache directive's argument can be a quoted-string, which holds obs-text (RFC 9111 §5.2, RFC
// 9110 §5.6.4), and RFC 9110 §5.5 has a recipient "treat ... as opaque data". A field whose bytes
// aren't all UTF-8 reads as ISO-8859-1 text, each byte the character of the same number, and
// setValue sends it as those bytes. Each field is made from raw bytes, as a transport that keeps
// them makes it.

import HTTPTypes
import RESTService
import Testing

@Suite("Cache-Control: obs-text read and sent as opaque bytes")
struct CacheControlObsTextTests {
    @Test("A Cache-Control holding the byte 0xE9 in a quoted-string reads it as é and setValue sends the same bytes back (RFC 9110 §5.5)")
    func roundTrip() throws {
        let line: [UInt8] = Array("max-age=60, ext=\"caf".utf8) + [0xE9, 0xFF, 0x80] + Array("\"".utf8)
        let fields = HTTPFields([HTTPField(name: .cacheControl, value: line)])
        let expectedFieldValue = String(String.UnicodeScalarView(line.map { Unicode.Scalar($0) }))
        let expectedBytes: [[UInt8]] = [line]

        let actual = try #require(try fields.value(CacheControl.self))
        var sent = HTTPFields()
        sent.setValue(actual)

        #expect(actual.fieldValue == expectedFieldValue)
        #expect(sent[fields: .cacheControl].map { $0.withUnsafeBytesOfValue { Array($0) } } == expectedBytes)
    }

    @Test("A Cache-Control holding é as UTF-8 in a quoted-string reads as é and is sent as the same UTF-8")
    func utf8Unchanged() throws {
        let line: [UInt8] = Array("ext=\"caf".utf8) + [0xC3, 0xA9] + Array("\"".utf8)
        let fields = HTTPFields([HTTPField(name: .cacheControl, value: line)])
        let expectedFieldValue: String = "ext=\"café\""
        let expectedBytes: [[UInt8]] = [line]

        let actual = try #require(try fields.value(CacheControl.self))
        var sent = HTTPFields()
        sent.setValue(actual)

        #expect(actual.fieldValue == expectedFieldValue)
        #expect(sent[fields: .cacheControl].map { $0.withUnsafeBytesOfValue { Array($0) } } == expectedBytes)
    }

    @Test("A Cache-Control on two lines, one UTF-8 and one not, reads as ISO-8859-1 throughout and is sent as its lines' bytes joined")
    func multipleLines() throws {
        let utf8Line: [UInt8] = Array("a=\"".utf8) + [0xC3, 0xA9] + Array("\"".utf8)
        let isoLatin1Line: [UInt8] = Array("b=\"".utf8) + [0xE9] + Array("\"".utf8)
        let fields = HTTPFields([HTTPField(name: .cacheControl, value: utf8Line), HTTPField(name: .cacheControl, value: isoLatin1Line)])
        let expectedFieldValue: String = "a=\"\u{C3}\u{A9}\", b=\"\u{E9}\""
        let expectedBytes: [[UInt8]] = [utf8Line + Array(", ".utf8) + isoLatin1Line]

        let actual = try #require(try fields.value(CacheControl.self))
        var sent = HTTPFields()
        sent.setValue(actual)

        #expect(actual.fieldValue == expectedFieldValue)
        #expect(sent[fields: .cacheControl].map { $0.withUnsafeBytesOfValue { Array($0) } } == expectedBytes)
    }

    @Test("A Cache-Control read from the byte 0xE9 is unequal to the same text read from UTF-8 or made by a caller")
    func unequalToUTF8() throws {
        let isoLatin1Fields = HTTPFields([HTTPField(name: .cacheControl, value: Array("ext=\"caf".utf8) + [0xE9] + Array("\"".utf8))])
        let utf8Fields = HTTPFields([HTTPField(name: .cacheControl, value: Array("ext=\"caf".utf8) + [0xC3, 0xA9] + Array("\"".utf8))])

        let fromISOLatin1 = try #require(try isoLatin1Fields.value(CacheControl.self))
        let fromUTF8 = try #require(try utf8Fields.value(CacheControl.self))
        let made = CacheControl(fromUTF8.directives)

        #expect(fromISOLatin1.fieldValue == fromUTF8.fieldValue)
        #expect(fromISOLatin1 != fromUTF8)
        #expect(fromUTF8 == made)
        #expect(Set([fromISOLatin1, fromUTF8, made]).count == 2)
    }
}
