// An auth-param's value can be a quoted-string, which holds obs-text (RFC 9110 §5.6.4, §11.2),
// and RFC 9110 §5.5 has a recipient "treat ... as opaque data". A field whose bytes aren't all
// UTF-8 reads as ISO-8859-1 text, each byte the character of the same number, and setValue sends
// it as those bytes. Each field is made from raw bytes, as a transport that keeps them makes it.

import HTTPTypes
import RESTService
import Testing

@Suite("Authentication fields: obs-text read and sent as opaque bytes")
struct AuthenticationObsTextTests {
    static let isoLatin1Lines: [(name: String, line: [UInt8])] = [
        ("Authorization", Array("Custom realm=\"caf".utf8) + [0xE9] + Array("\"".utf8)),
        ("Proxy-Authorization", Array("Custom realm=\"caf".utf8) + [0xE9, 0xFF] + Array("\", a=b".utf8)),
        ("WWW-Authenticate", Array("Basic realm=\"caf".utf8) + [0xE9] + Array("\", Bearer".utf8)),
        ("Proxy-Authenticate", Array("Basic realm=\"".utf8) + [0x80, 0xE9] + Array("\"".utf8)),
        ("Authentication-Info", Array("nextnonce=\"caf".utf8) + [0xE9] + Array("\"".utf8)),
        ("Proxy-Authentication-Info", Array("a=b, nextnonce=\"caf".utf8) + [0xE9] + Array("\"".utf8)),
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

        let actual = switch field.name {
        case "Authorization": try readAndSent(Authorization.self)
        case "Proxy-Authorization": try readAndSent(ProxyAuthorization.self)
        case "WWW-Authenticate": try readAndSent(WWWAuthenticate.self)
        case "Proxy-Authenticate": try readAndSent(ProxyAuthenticate.self)
        case "Authentication-Info": try readAndSent(AuthenticationInfo.self)
        default: try readAndSent(ProxyAuthenticationInfo.self)
        }

        #expect(actual.fieldValue == expectedFieldValue)
        #expect(actual.sent[fields: name].map { $0.withUnsafeBytesOfValue { Array($0) } } == expectedBytes)
    }

    @Test("A WWW-Authenticate holding é as UTF-8 in a realm reads as é and is sent as the same UTF-8")
    func utf8Unchanged() throws {
        let line: [UInt8] = Array("Basic realm=\"caf".utf8) + [0xC3, 0xA9] + Array("\"".utf8)
        let fields = HTTPFields([HTTPField(name: .wwwAuthenticate, value: line)])
        let expectedRealms: [String?] = ["café"]
        let expectedBytes: [[UInt8]] = [line]

        let actual = try #require(try fields.value(WWWAuthenticate.self))
        var sent = HTTPFields()
        sent.setValue(actual)

        #expect(actual.challenges.map(\.realm) == expectedRealms)
        #expect(sent[fields: .wwwAuthenticate].map { $0.withUnsafeBytesOfValue { Array($0) } } == expectedBytes)
    }

    @Test("A WWW-Authenticate on two lines, one UTF-8 and one not, reads as ISO-8859-1 throughout and is sent as its lines' bytes joined")
    func multipleLines() throws {
        let utf8Line: [UInt8] = Array("Basic realm=\"".utf8) + [0xC3, 0xA9] + Array("\"".utf8)
        let isoLatin1Line: [UInt8] = Array("Digest realm=\"".utf8) + [0xE9] + Array("\"".utf8)
        let fields = HTTPFields([HTTPField(name: .wwwAuthenticate, value: utf8Line), HTTPField(name: .wwwAuthenticate, value: isoLatin1Line)])
        let expectedRealms: [String?] = ["\u{C3}\u{A9}", "\u{E9}"]
        let expectedBytes: [[UInt8]] = [utf8Line + Array(", ".utf8) + isoLatin1Line]

        let actual = try #require(try fields.value(WWWAuthenticate.self))
        var sent = HTTPFields()
        sent.setValue(actual)

        #expect(actual.challenges.map(\.realm) == expectedRealms)
        #expect(sent[fields: .wwwAuthenticate].map { $0.withUnsafeBytesOfValue { Array($0) } } == expectedBytes)
    }

    @Test("A WWW-Authenticate read from the byte 0xE9 is unequal to the same text read from UTF-8 or made by a caller")
    func unequalToUTF8() throws {
        let isoLatin1Fields = HTTPFields([HTTPField(name: .wwwAuthenticate, value: Array("Basic realm=\"caf".utf8) + [0xE9] + Array("\"".utf8))])
        let utf8Fields = HTTPFields([HTTPField(name: .wwwAuthenticate, value: Array("Basic realm=\"caf".utf8) + [0xC3, 0xA9] + Array("\"".utf8))])
        let made = try #require(try utf8Fields.value(WWWAuthenticate.self).map { WWWAuthenticate($0.challenges) })

        let fromISOLatin1 = try #require(try isoLatin1Fields.value(WWWAuthenticate.self))
        let fromUTF8 = try #require(try utf8Fields.value(WWWAuthenticate.self))

        #expect(fromISOLatin1.fieldValue == fromUTF8.fieldValue)
        #expect(fromISOLatin1 != fromUTF8)
        #expect(fromUTF8 == made)
        #expect(Set([fromISOLatin1, fromUTF8, made]).count == 2)
    }
}
