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
        case "Authentication-Info": try readAndSent(AuthenticationInfo.self)
        default: try readAndSent(ProxyAuthenticationInfo.self)
        }

        #expect(actual.fieldValue == expectedFieldValue)
        #expect(actual.sent[fields: name].map { $0.withUnsafeBytesOfValue { Array($0) } } == expectedBytes)
    }
}
