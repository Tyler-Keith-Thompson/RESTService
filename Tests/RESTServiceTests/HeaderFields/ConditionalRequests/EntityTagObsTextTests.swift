// Entity tags hold obs-text (RFC 9110 §8.8.3's etagc), which RFC 9110 §5.5 has a recipient
// "treat ... as opaque data". A field whose bytes aren't all UTF-8 reads as ISO-8859-1 text, each
// byte the character of the same number, and each tag keeps the bytes it came as: they are what
// it is sent as, in ETag, If-Match and If-None-Match, and what equality and both comparisons use.
// Each field is made from raw bytes, as a transport that keeps them makes it.

import HTTPTypes
import RESTService
import Testing

@Suite("Entity tags: obs-text read and sent as opaque bytes")
struct EntityTagObsTextTests {
    static let isoLatin1Lines: [(name: String, line: [UInt8])] = [
        ("ETag", Array("W/\"caf".utf8) + [0xE9] + Array("\"".utf8)),
        ("If-Match", Array("\"a\", \"caf".utf8) + [0xE9] + Array("\"".utf8)),
        ("If-None-Match", Array("W/\"caf".utf8) + [0xE9, 0xFF, 0x80] + Array("\", \"b\"".utf8)),
    ]

    @Test("A field holding the byte 0xE9 reads it as é and setValue sends the same bytes back (RFC 9110 §5.5)", arguments: isoLatin1Lines)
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

        let actual = switch name {
        case .eTag: try readAndSent(EntityTag.self)
        case .ifMatch: try readAndSent(IfMatch.self)
        default: try readAndSent(IfNoneMatch.self)
        }

        #expect(actual.fieldValue == expectedFieldValue)
        #expect(actual.sent[fields: name].map { $0.withUnsafeBytesOfValue { Array($0) } } == expectedBytes)
    }

    @Test("An ETag holding é as UTF-8 reads as é and is sent as the same UTF-8")
    func utf8Unchanged() throws {
        let line: [UInt8] = Array("\"caf".utf8) + [0xC3, 0xA9] + Array("\"".utf8)
        let fields = HTTPFields([HTTPField(name: .eTag, value: line)])
        let expectedOpaqueTag: String = "café"
        let expectedBytes: [[UInt8]] = [line]
        let expected = try EntityTag(opaqueTag: expectedOpaqueTag)

        let actual = try #require(try fields.value(EntityTag.self))
        var sent = HTTPFields()
        sent.setValue(actual)

        #expect(actual == expected)
        #expect(actual.opaqueTag == expectedOpaqueTag)
        #expect(sent[fields: .eTag].map { $0.withUnsafeBytesOfValue { Array($0) } } == expectedBytes)
    }

    @Test("An If-None-Match on two lines, one UTF-8 and one not, reads as ISO-8859-1 throughout and is sent as its lines' bytes joined")
    func multipleLines() throws {
        let utf8Line: [UInt8] = Array("\"".utf8) + [0xC3, 0xA9] + Array("\"".utf8)
        let isoLatin1Line: [UInt8] = Array("\"".utf8) + [0xE9] + Array("\"".utf8)
        let fields = HTTPFields([HTTPField(name: .ifNoneMatch, value: utf8Line), HTTPField(name: .ifNoneMatch, value: isoLatin1Line)])
        let expectedOpaqueTags: [String] = ["\u{C3}\u{A9}", "\u{E9}"]
        let expectedBytes: [[UInt8]] = [utf8Line + Array(", ".utf8) + isoLatin1Line]
        let utf8Tag = try EntityTag(opaqueTag: "é")

        let actual = try #require(try fields.value(IfNoneMatch.self))
        var sent = HTTPFields()
        sent.setValue(actual)

        guard case .entityTags(let entityTags) = actual else {
            Issue.record("Expected entity tags, got \(actual)")
            return
        }
        #expect(entityTags.map(\.opaqueTag) == expectedOpaqueTags)
        // The first tag came as C3 A9, the bytes of `é` in UTF-8, so it matches that tag although
        // it reads as other text.
        #expect(entityTags[0] == utf8Tag)
        #expect(entityTags[0].weakly(matches: utf8Tag))
        #expect(sent[fields: .ifNoneMatch].map { $0.withUnsafeBytesOfValue { Array($0) } } == expectedBytes)
    }

    @Test("An ETag read from the byte 0xE9 is unequal to and matches neither way the same text read from UTF-8 or made by a caller")
    func unequalToUTF8() throws {
        let isoLatin1Fields = HTTPFields([HTTPField(name: .eTag, value: Array("\"caf".utf8) + [0xE9] + Array("\"".utf8))])
        let utf8Fields = HTTPFields([HTTPField(name: .eTag, value: Array("\"caf".utf8) + [0xC3, 0xA9] + Array("\"".utf8))])
        let made = try EntityTag(opaqueTag: "café")

        let fromISOLatin1 = try #require(try isoLatin1Fields.value(EntityTag.self))
        let fromUTF8 = try #require(try utf8Fields.value(EntityTag.self))

        #expect(fromISOLatin1.opaqueTag == fromUTF8.opaqueTag)
        #expect(fromISOLatin1 != fromUTF8)
        #expect(fromISOLatin1 != made)
        #expect(fromUTF8 == made)
        #expect(!fromISOLatin1.strongly(matches: fromUTF8))
        #expect(!fromISOLatin1.weakly(matches: fromUTF8))
        #expect(Set([fromISOLatin1, fromUTF8, made]).count == 2)
    }

    @Test("A tag read from the byte 0xE9 and put in an If-None-Match a caller makes is sent as that byte")
    func revalidatesWithTheBytesRead() throws {
        let response = HTTPFields([HTTPField(name: .eTag, value: Array("\"caf".utf8) + [0xE9] + Array("\"".utf8))])
        let entityTag = try #require(try response.value(EntityTag.self))
        let madeTag = try EntityTag(opaqueTag: "x")
        let expectedBytes: [[UInt8]] = [Array("\"caf".utf8) + [0xE9] + Array("\", \"x\"".utf8)]

        var request = HTTPFields()
        request.setValue(IfNoneMatch.entityTags([entityTag, madeTag]))

        #expect(request[fields: .ifNoneMatch].map { $0.withUnsafeBytesOfValue { Array($0) } } == expectedBytes)
    }
}
