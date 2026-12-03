// An If-Range entity tag holds obs-text (RFC 9110 §8.8.3's etagc), which RFC 9110 §5.5 has a
// recipient "treat ... as opaque data". A field whose bytes aren't all UTF-8 reads as ISO-8859-1
// text, each byte the character of the same number, and the tag keeps the bytes it came as, so it
// is sent as those bytes. Each field is made from raw bytes, as a transport that keeps them makes
// it.

import Foundation
import HTTPTypes
import RESTService
import Testing

@Suite("IfRange: obs-text read and sent as opaque bytes")
struct IfRangeObsTextTests {
    static let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)

    @Test("An If-Range holding the byte 0xE9 reads it as é and setValue sends the same bytes back (RFC 9110 §5.5)")
    func roundTrip() throws {
        let line: [UInt8] = Array("\"caf".utf8) + [0xE9, 0xFF] + Array("\"".utf8)
        let fields = HTTPFields([HTTPField(name: .ifRange, value: line)])
        let expectedFieldValue: String = "\"caf\u{E9}\u{FF}\""
        let expectedBytes: [[UInt8]] = [line]

        let actual = try #require(try fields.value(IfRange.self, context: Self.receivedAt))
        var sent = HTTPFields()
        sent.setValue(actual)

        #expect(actual.fieldValue == expectedFieldValue)
        #expect(sent[fields: .ifRange].map { $0.withUnsafeBytesOfValue { Array($0) } } == expectedBytes)
    }

    @Test("A tag read from an ETag of the byte 0xE9 and made into an If-Range is sent as that byte")
    func resumesWithTheBytesRead() throws {
        let line: [UInt8] = Array("\"caf".utf8) + [0xE9] + Array("\"".utf8)
        let response = HTTPFields([HTTPField(name: .eTag, value: line)])
        let entityTag = try #require(try response.value(EntityTag.self))
        let expectedBytes: [[UInt8]] = [line]

        var request = HTTPFields()
        request.setValue(try IfRange(entityTag: entityTag))

        #expect(request[fields: .ifRange].map { $0.withUnsafeBytesOfValue { Array($0) } } == expectedBytes)
    }

    @Test("An If-Range read from the byte 0xE9 is unequal to the same text read from UTF-8, which is sent as its UTF-8")
    func unequalToUTF8() throws {
        let utf8Line: [UInt8] = Array("\"caf".utf8) + [0xC3, 0xA9] + Array("\"".utf8)
        let isoLatin1Fields = HTTPFields([HTTPField(name: .ifRange, value: Array("\"caf".utf8) + [0xE9] + Array("\"".utf8))])
        let utf8Fields = HTTPFields([HTTPField(name: .ifRange, value: utf8Line)])
        let made = try IfRange(entityTag: EntityTag(opaqueTag: "café"))
        let expectedUTF8Bytes: [[UInt8]] = [utf8Line]

        let fromISOLatin1 = try #require(try isoLatin1Fields.value(IfRange.self, context: Self.receivedAt))
        let fromUTF8 = try #require(try utf8Fields.value(IfRange.self, context: Self.receivedAt))
        var sent = HTTPFields()
        sent.setValue(fromUTF8)

        #expect(fromISOLatin1.fieldValue == fromUTF8.fieldValue)
        #expect(fromISOLatin1 != fromUTF8)
        #expect(fromUTF8 == made)
        #expect(sent[fields: .ifRange].map { $0.withUnsafeBytesOfValue { Array($0) } } == expectedUTF8Bytes)
    }

    @Test("A weak tag of the byte 0xE9 still throws MalformedRangeRequestField")
    func weakTagThrows() {
        let fields = HTTPFields([HTTPField(name: .ifRange, value: Array("W/\"caf".utf8) + [0xE9] + Array("\"".utf8))])

        #expect(throws: MalformedRangeRequestField()) { try fields.value(IfRange.self, context: Self.receivedAt) }
    }
}
