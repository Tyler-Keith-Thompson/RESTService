// A link-param's value can be a quoted-string, which holds obs-text (RFC 8288 §3, RFC 9110
// §5.6.4), and RFC 9110 §5.5 has a recipient "treat ... as opaque data". A field whose bytes
// aren't all UTF-8 reads as ISO-8859-1 text, each byte the character of the same number, and
// setValue sends it as those bytes. Each field is made from raw bytes, as a transport that keeps
// them makes it.

import Foundation
import HTTPTypes
import RESTService
import Testing
import URLMacro

@Suite("Link: obs-text read and sent as opaque bytes")
struct WebLinksObsTextTests {
    @Test("A Link holding the byte 0xE9 in a title reads it as é and setValue sends the same bytes back (RFC 9110 §5.5)")
    func roundTrip() throws {
        let line: [UInt8] = Array("<https://example.com/2>; rel=\"next\"; title=\"caf".utf8) + [0xE9, 0xFF, 0x80] + Array("\"".utf8)
        let fields = HTTPFields([HTTPField(name: WebLinks.fieldName, value: line)])
        let base = #URL("https://example.com/1")
        let expectedFieldValue = String(String.UnicodeScalarView(line.map { Unicode.Scalar($0) }))
        let expectedTitles: [String?] = ["caf\u{E9}\u{FF}\u{80}"]
        let expectedBytes: [[UInt8]] = [line]

        let actual = try #require(try fields.value(WebLinks.self, context: base))
        var sent = HTTPFields()
        sent.setValue(actual)

        #expect(actual.fieldValue == expectedFieldValue)
        #expect(actual.links.map(\.title) == expectedTitles)
        #expect(sent[fields: WebLinks.fieldName].map { $0.withUnsafeBytesOfValue { Array($0) } } == expectedBytes)
    }

    @Test("A Link holding é as UTF-8 in a title reads as é and is sent as the same UTF-8")
    func utf8Unchanged() throws {
        let line: [UInt8] = Array("<https://example.com/2>; rel=\"next\"; title=\"caf".utf8) + [0xC3, 0xA9] + Array("\"".utf8)
        let fields = HTTPFields([HTTPField(name: WebLinks.fieldName, value: line)])
        let base = #URL("https://example.com/1")
        let expectedTitles: [String?] = ["café"]
        let expectedBytes: [[UInt8]] = [line]

        let actual = try #require(try fields.value(WebLinks.self, context: base))
        var sent = HTTPFields()
        sent.setValue(actual)

        #expect(actual.links.map(\.title) == expectedTitles)
        #expect(sent[fields: WebLinks.fieldName].map { $0.withUnsafeBytesOfValue { Array($0) } } == expectedBytes)
    }

    @Test("A Link on two lines, one UTF-8 and one not, reads as ISO-8859-1 throughout and is sent as its lines' bytes joined")
    func multipleLines() throws {
        let utf8Line: [UInt8] = Array("<https://example.com/2>; rel=\"next\"; title=\"".utf8) + [0xC3, 0xA9] + Array("\"".utf8)
        let isoLatin1Line: [UInt8] = Array("<https://example.com/0>; rel=\"prev\"; title=\"".utf8) + [0xE9] + Array("\"".utf8)
        let fields = HTTPFields([HTTPField(name: WebLinks.fieldName, value: utf8Line), HTTPField(name: WebLinks.fieldName, value: isoLatin1Line)])
        let base = #URL("https://example.com/1")
        let expectedTitles: [String?] = ["\u{C3}\u{A9}", "\u{E9}"]
        let expectedBytes: [[UInt8]] = [utf8Line + Array(", ".utf8) + isoLatin1Line]

        let actual = try #require(try fields.value(WebLinks.self, context: base))
        var sent = HTTPFields()
        sent.setValue(actual)

        #expect(actual.links.map(\.title) == expectedTitles)
        #expect(sent[fields: WebLinks.fieldName].map { $0.withUnsafeBytesOfValue { Array($0) } } == expectedBytes)
    }

    @Test("A Link read from the byte 0xE9 is unequal to the same text read from UTF-8")
    func unequalToUTF8() throws {
        let isoLatin1Fields = HTTPFields([HTTPField(name: WebLinks.fieldName, value: Array("<https://example.com/2>; rel=\"next\"; title=\"caf".utf8) + [0xE9] + Array("\"".utf8))])
        let utf8Fields = HTTPFields([HTTPField(name: WebLinks.fieldName, value: Array("<https://example.com/2>; rel=\"next\"; title=\"caf".utf8) + [0xC3, 0xA9] + Array("\"".utf8))])
        let base = #URL("https://example.com/1")

        let fromISOLatin1 = try #require(try isoLatin1Fields.value(WebLinks.self, context: base))
        let fromUTF8 = try #require(try utf8Fields.value(WebLinks.self, context: base))

        #expect(fromISOLatin1.fieldValue == fromUTF8.fieldValue)
        #expect(fromISOLatin1 != fromUTF8)
        #expect(Set([fromISOLatin1, fromUTF8]).count == 2)
    }
}
