import DependencyInjection
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import HTTPTypes
import Logging
import RESTService
import RESTServiceTestSupport
import RESTServiceURLSession
import Testing
import URLMacro

@Suite("Authorization", .timeLimit(.minutes(1)))
struct AuthorizationTests {
    // MARK: Sending

    @Test("A request modifier setting Bearer credentials sends exactly Authorization: Bearer <token>")
    func bearerIsSent() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/me")
            let token: String = "mF_9.B5f-4.1JqM"
            let expected: String = "Bearer mF_9.B5f-4.1JqM"
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse()))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))

            _ = try await sut.get(url) {
                var request = $0
                request.headerFields.setValue(Authorization(try .bearer(token)))
                return request
            }.execute()

            let actualSent = try #require(session.receivedRequests.first)
            let actual = actualSent.headerFields[values: .authorization]
            #expect(actual == [expected])
        }
    }

    @Test("Proxy-Authorization is sent under its own name, in the same form")
    func proxyAuthorizationIsSent() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/me")
            let expected: String = "Basic dGVzdDoxMjPCow=="
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse()))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))

            _ = try await sut.get(url) {
                var request = $0
                request.headerFields.setValue(ProxyAuthorization(try .basic(userID: "test", password: "123\u{A3}")))
                return request
            }.execute()

            let actualSent = try #require(session.receivedRequests.first)
            #expect(actualSent.headerFields[values: .proxyAuthorization] == [expected])
            #expect(actualSent.headerFields[.authorization] == nil)
        }
    }

    // MARK: Bearer

    @Test("Bearer credentials hold the token as their token68, padding included", arguments: ["mF_9.B5f-4.1JqM", "abc==", "a", "A-._~+/z", "x="])
    func bearerToken(token: String) throws {
        let expectedScheme: String = "Bearer"

        let actual = try Credentials.bearer(token)

        #expect(actual.scheme == expectedScheme)
        #expect(actual.token68 == token)
        #expect(actual.parameters.isEmpty)
        #expect(Authorization(actual).fieldValue == "Bearer \(token)")
    }

    @Test("A token that is not a b64token throws MalformedAuthentication", arguments: ["", "=", "a b", "a=b", "a,b", "a\"", "a\tb", "é", "a:b", "a!"])
    func malformedBearerToken(token: String) {
        #expect(throws: MalformedAuthentication()) { try Credentials.bearer(token) }
    }

    // MARK: Basic

    @Test("Basic credentials encode RFC 7617's examples, ASCII and UTF-8")
    func basicExamples() throws {
        let expectedAladdin: String = "Basic QWxhZGRpbjpvcGVuIHNlc2FtZQ=="
        let expectedPound: String = "Basic dGVzdDoxMjPCow=="

        let actualAladdin = try Credentials.basic(userID: "Aladdin", password: "open sesame")
        let actualPound = try Credentials.basic(userID: "test", password: "123\u{A3}")

        #expect(Authorization(actualAladdin).fieldValue == expectedAladdin)
        #expect(Authorization(actualPound).fieldValue == expectedPound)
    }

    // RFC 4648 §3.1: "Implementations MUST NOT add line feeds to base-encoded data unless the
    // specification referring to this document explicitly directs base encoders to add line feeds
    // after a specific number of characters." RFC 7617 directs none, and a line feed would end
    // the field.
    @Test("Basic credentials for a long user-pass encode with no line feeds (RFC 4648 §3.1)")
    func longBasicHasNoLineFeeds() throws {
        let userID: String = String(repeating: "u", count: 100)
        let password: String = String(repeating: "p", count: 100)
        let expected: String = "Basic " + Data("\(userID):\(password)".utf8).base64EncodedString(options: [])

        let actual = Authorization(try Credentials.basic(userID: userID, password: password)).fieldValue

        #expect(actual == expected)
        #expect(!actual.contains("\r"))
        #expect(!actual.contains("\n"))
    }

    // RFC 4648 §3.5: "In some environments, the alteration is critical and therefore decoders MAY
    // chose to reject an encoding if the pad bits have not been set to zero." Foundation's decoder
    // takes the other choice on macOS and Linux alike, so YTp= (the pad bits 01) reads as YTo= ("a:").
    @Test("Basic credentials whose pad bits aren't zero decode as the canonical encoding does, on every platform (RFC 4648 §3.5)", arguments: [
        "Basic YTo=", "Basic YTp=",
    ])
    func nonZeroPadBitsDecode(fieldValue: String) throws {
        let expectedUserID: String = "a"
        let expectedPassword: String = ""

        let actual = try #require(try Authorization(fieldValue).credentials.userPass)

        #expect(actual.userID == expectedUserID)
        #expect(actual.password == expectedPassword)
    }

    @Test("Basic credentials decode back to their user-id and password, non-ASCII ones included", arguments: [
        ("Aladdin", "open sesame"),
        ("test", "123\u{A3}"),
        ("", ""),
        ("user", "pa:ss:word"),
        ("J\u{F6}rg", "\u{65E5}\u{672C}"),
    ])
    func basicRoundTrip(userID: String, password: String) throws {
        let credentials = try Credentials.basic(userID: userID, password: password)

        let actual = try #require(try credentials.userPass)

        #expect(actual.userID == userID)
        #expect(actual.password == password)
    }

    @Test("A user-id and password are encoded in Normalization Form C, as charset=UTF-8 asks")
    func basicNormalizesToNFC() throws {
        // "e" followed by a combining acute accent, which NFC composes into U+00E9.
        let decomposed: String = "e\u{301}"
        let expected = try Credentials.basic(userID: "\u{E9}", password: "\u{E9}")

        let actual = try Credentials.basic(userID: decomposed, password: decomposed)

        #expect(actual.token68 == expected.token68)
    }

    @Test("A user-id holding a colon throws MalformedAuthentication", arguments: [":", "a:b", "user:"])
    func basicUserIDWithColon(userID: String) {
        #expect(throws: MalformedAuthentication()) { try Credentials.basic(userID: userID, password: "secret") }
    }

    @Test("A user-id or password holding a control character throws MalformedAuthentication", arguments: [
        ("a\u{0}b", "p"), ("a\nb", "p"), ("a\u{7F}", "p"), ("a", "p\u{1F}"), ("a", "\r"), ("a", "p\u{7F}"),
    ])
    func basicControlCharacters(userID: String, password: String) {
        #expect(throws: MalformedAuthentication()) { try Credentials.basic(userID: userID, password: password) }
    }

    @Test("A Basic scheme reads in any case")
    func basicSchemeCaseInsensitive() throws {
        let credentials = try Authorization("BASIC QWxhZGRpbjpvcGVuIHNlc2FtZQ==").credentials
        let expectedUserID: String = "Aladdin"

        let actual = try #require(try credentials.userPass)

        #expect(actual.userID == expectedUserID)
    }

    @Test("Credentials of another scheme have no user-pass")
    func userPassOfAnotherScheme() throws {
        let credentials = try Credentials.bearer("QWxhZGRpbjpvcGVuIHNlc2FtZQ==")

        let actual = try credentials.userPass

        #expect(actual == nil)
    }

    @Test("Basic credentials that don't decode to a user-pass throw MalformedAuthentication when read", arguments: [
        // Not base64: `-` and `.` are token68 characters outside its alphabet.
        "Basic abc-", "Basic a.bc",
        // "abc", with no colon.
        "Basic YWJj",
        // 0xFF 0x3A, which is not UTF-8.
        "Basic /zo=",
        // "a\u{0}:b", a control character in the user-id.
        "Basic YQA6Yg==",
        // A scheme alone, and parameters.
        "Basic", "Basic realm=\"a\"",
    ])
    func malformedUserPass(fieldValue: String) throws {
        let credentials = try Authorization(fieldValue).credentials

        #expect(throws: MalformedAuthentication()) { try credentials.userPass }
    }

    // MARK: Parsing

    @Test("A token68 parses whole, = padding included")
    func token68Padding() throws {
        let expected = try Credentials(scheme: "Basic", token68: "QWxhZGRpbjpvcGVuIHNlc2FtZQ==")

        let actual = try Authorization("Basic QWxhZGRpbjpvcGVuIHNlc2FtZQ==")

        #expect(actual.credentials == expected)
        #expect(actual.credentials.token68 == "QWxhZGRpbjpvcGVuIHNlc2FtZQ==")
    }

    @Test("A scheme compares case-insensitively, a token68 exactly")
    func schemeCaseInsensitive() throws {
        let expected = try Credentials.bearer("abc")
        let different = try Credentials.bearer("ABC")

        let actual = try Authorization("bEaReR abc").credentials

        #expect(actual == expected)
        #expect(actual.hashValue == expected.hashValue)
        #expect(actual.scheme == "bEaReR")
        #expect(actual != different)
    }

    @Test("Parameters parse in order, in either form, with BWS around = and empty elements skipped")
    func parameters() throws {
        let expected = try Credentials(scheme: "Digest", parameters: [
            AuthenticationParameter(name: "username", value: "Mufasa"),
            AuthenticationParameter(name: "realm", value: "http-auth@example.org"),
            AuthenticationParameter(name: "nc", value: "00000001"),
            AuthenticationParameter(name: "opaque", value: "a \"b\" \\c"),
        ])

        let actual = try Authorization(#"  Digest username="Mufasa", ,realm = "http-auth@example.org",nc=00000001 ,, opaque\#t=\#t"a \"b\" \\c",  "#)

        #expect(actual.credentials == expected)
    }

    @Test("Parameter names compare case-insensitively, values exactly")
    func parameterNamesCaseInsensitive() throws {
        let expected = try Credentials(scheme: "Digest", parameters: [AuthenticationParameter(name: "username", value: "Mufasa")])
        let differentValue = try Credentials(scheme: "Digest", parameters: [AuthenticationParameter(name: "username", value: "mufasa")])

        let actual = try Authorization(#"DIGEST USERNAME="Mufasa""#).credentials

        #expect(actual == expected)
        #expect(actual.hashValue == expected.hashValue)
        #expect(actual != differentValue)
    }

    @Test("A scheme alone parses to credentials with nothing after it", arguments: ["Negotiate", " Negotiate\t", "Negotiate ", "Negotiate ,", "Negotiate , ,"])
    func schemeAlone(fieldValue: String) throws {
        let expected = try Credentials(scheme: "Negotiate")

        let actual = try Authorization(fieldValue)

        #expect(actual.credentials == expected)
        #expect(actual.fieldValue == "Negotiate")
    }

    @Test("A value that breaks the credentials grammar throws MalformedAuthentication", arguments: [
        "", " ", ",", ", Bearer abc", "Bearer abc,", "Bearer abc, Bearer def", "Bearer a b", "Bearer\tabc",
        "Bearer abc def=1", "Bearer =abc", "Bear(er abc", "Basic,", "Basic, realm=\"a\"", "Digest a=1, b", "Digest a=1, b=", "Digest a= ,b=1",
        "Digest a=\"unterminated", "Digest a=\"x\\", "Digest a=1 b=2", "Digest a=1, A=2", "Digest a=\"\u{1}\"", "Digest =1",
    ])
    func malformed(fieldValue: String) {
        #expect(throws: MalformedAuthentication()) { try Authorization(fieldValue) }
        #expect(throws: MalformedAuthentication()) { try ProxyAuthorization(fieldValue) }
    }

    @Test("An Authorization field on two lines throws, as it takes one set of credentials")
    func twoLines() throws {
        var fields = HTTPFields()
        fields.append(HTTPField(name: .authorization, value: "Bearer abc"))
        fields.append(HTTPField(name: .authorization, value: "Bearer def"))

        #expect(throws: MalformedAuthentication()) { try fields.value(Authorization.self) }
    }

    @Test("Proxy-Authorization reads the credentials Authorization does")
    func proxyAuthorizationParses() throws {
        let expected = try Credentials.basic(userID: "Aladdin", password: "open sesame")

        let actual = try ProxyAuthorization("Basic QWxhZGRpbjpvcGVuIHNlc2FtZQ==")

        #expect(actual.credentials == expected)
        #expect(ProxyAuthorization.fieldName == .proxyAuthorization)
        #expect(Authorization.fieldName == .authorization)
    }

    // MARK: Building

    @Test("A scheme that is not a token throws MalformedAuthentication", arguments: ["", "Bear er", "Bearer:", "B\u{E9}arer"])
    func malformedScheme(scheme: String) {
        #expect(throws: MalformedAuthentication()) { try Credentials(scheme: scheme, token68: "abc") }
        #expect(throws: MalformedAuthentication()) { try Credentials(scheme: scheme) }
    }

    @Test("Two parameters with the same name, in any case, throw MalformedAuthentication")
    func duplicateParameters() throws {
        let parameters = try [AuthenticationParameter(name: "realm", value: "a"), AuthenticationParameter(name: "REALM", value: "b")]

        #expect(throws: MalformedAuthentication()) { try Credentials(scheme: "Digest", parameters: parameters) }
    }

    @Test("A parameter whose name is not a token, or whose value holds a control character, throws MalformedAuthentication", arguments: [
        ("", "a"), ("re alm", "a"), ("realm=", "a"), ("realm", "a\u{0}"), ("realm", "a\nb"), ("realm", "\u{7F}"),
    ])
    func malformedParameter(name: String, value: String) {
        #expect(throws: MalformedAuthentication()) { try AuthenticationParameter(name: name, value: value) }
    }

    @Test("Parameters serialize as tokens when they are, quoted otherwise, and a realm always quoted")
    func parameterSerialization() throws {
        let credentials = try Credentials(scheme: "Digest", parameters: [
            AuthenticationParameter(name: "realm", value: "simple"),
            AuthenticationParameter(name: "nc", value: "00000001"),
            AuthenticationParameter(name: "title", value: #"Login to "apps""#),
            AuthenticationParameter(name: "empty", value: ""),
        ])
        let expected: String = #"Digest realm="simple", nc=00000001, title="Login to \"apps\"", empty="""#

        let actual = Authorization(credentials).fieldValue

        #expect(actual == expected)
    }

    // RFC 7616 §3.4: "For historical reasons, a sender MUST only generate the quoted string syntax
    // for the following parameters: username, realm, nonce, uri, response, cnonce, and opaque."
    @Test("Digest credentials serialize as RFC 7616 §3.9.1's example does: username, realm, uri, nonce, cnonce, response and opaque quoted, algorithm, nc and qop bare")
    func digestSerializesAsRFC7616Example() throws {
        let credentials = try Credentials(scheme: "Digest", parameters: [
            AuthenticationParameter(name: "username", value: "Mufasa"),
            AuthenticationParameter(name: "realm", value: "http-auth@example.org"),
            AuthenticationParameter(name: "uri", value: "/dir/index.html"),
            AuthenticationParameter(name: "algorithm", value: "MD5"),
            AuthenticationParameter(name: "nonce", value: "7ypf/xlj9XXwfDPEoM4URrv/xwf94BcCAzFZH4GiTo0v"),
            AuthenticationParameter(name: "nc", value: "00000001"),
            AuthenticationParameter(name: "cnonce", value: "f2/wE4q74E6zIJEtWaHKaf5wv/H5QzzpXusqGemxURZJ"),
            AuthenticationParameter(name: "qop", value: "auth"),
            AuthenticationParameter(name: "response", value: "8ca523f5e9506fed4657c9700eebdbec"),
            AuthenticationParameter(name: "opaque", value: "FQhe/qaU925kfnzjCev0ciny7QMkPqMAFRtzCUYo5tdS"),
        ])
        let expected: String = #"Digest username="Mufasa", realm="http-auth@example.org", uri="/dir/index.html", algorithm=MD5, nonce="7ypf/xlj9XXwfDPEoM4URrv/xwf94BcCAzFZH4GiTo0v", nc=00000001, cnonce="f2/wE4q74E6zIJEtWaHKaf5wv/H5QzzpXusqGemxURZJ", qop=auth, response="8ca523f5e9506fed4657c9700eebdbec", opaque="FQhe/qaU925kfnzjCev0ciny7QMkPqMAFRtzCUYo5tdS""#

        let actual = Authorization(credentials).fieldValue

        #expect(actual == expected)
    }

    @Test("Digest's username, realm, nonce, uri, response, cnonce and opaque are quoted even when their values are tokens, in any case of the scheme and name (RFC 7616 §3.4)")
    func digestQuotesListedParametersWhoseValuesAreTokens() throws {
        let credentials = try Credentials(scheme: "DIGEST", parameters: [
            AuthenticationParameter(name: "Username", value: "Mufasa"),
            AuthenticationParameter(name: "nonce", value: "abc"),
            AuthenticationParameter(name: "URI", value: "x"),
            AuthenticationParameter(name: "response", value: "8ca523f5"),
            AuthenticationParameter(name: "cnonce", value: "def"),
            AuthenticationParameter(name: "opaque", value: "ghi"),
        ])
        let expected: String = #"DIGEST Username="Mufasa", nonce="abc", URI="x", response="8ca523f5", cnonce="def", opaque="ghi""#

        let actual = Authorization(credentials).fieldValue

        #expect(actual == expected)
    }

    @Test("Another scheme's parameters named as Digest's quoted ones are sent bare when their values are tokens (RFC 7616 §3.4 binds Digest alone)")
    func otherSchemesKeepTokensBare() throws {
        let credentials = try Credentials(scheme: "Example", parameters: [
            AuthenticationParameter(name: "username", value: "Mufasa"),
            AuthenticationParameter(name: "nonce", value: "abc"),
            AuthenticationParameter(name: "response", value: "8ca523f5"),
        ])
        let expected: String = "Example username=Mufasa, nonce=abc, response=8ca523f5"

        let actual = Authorization(credentials).fieldValue

        #expect(actual == expected)
    }

    // MARK: Redaction

    @Test("Printing credentials, or a field holding them, names the scheme and never the token")
    func bearerIsRedacted() throws {
        let token: String = "s3cr3t-t0k3n"
        let credentials = try Credentials.bearer(token)
        let expected: String = "Bearer <redacted>"
        var dumped = ""
        dump(Authorization(credentials), to: &dumped)

        let actual = [
            credentials.description,
            String(describing: credentials),
            String(reflecting: credentials),
            "\(credentials)",
            String(describing: Authorization(credentials)),
            String(reflecting: ProxyAuthorization(credentials)),
            dumped,
        ]

        #expect(credentials.description == expected)
        #expect(actual.allSatisfy { !$0.contains(token) })
    }

    @Test("Printing Basic credentials or their user-pass never shows the user-id or password")
    func basicIsRedacted() throws {
        let userID: String = "aladdin-user"
        let password: String = "open-sesame-pw"
        let credentials = try Credentials.basic(userID: userID, password: password)
        let userPass = try #require(try credentials.userPass)
        var dumped = ""
        dump(userPass, to: &dumped)
        dump(credentials, to: &dumped)

        let actual = [String(describing: credentials), String(reflecting: userPass), "\(userPass)", dumped]

        #expect(actual.allSatisfy { !$0.contains(userID) && !$0.contains(password) && !$0.contains(credentials.token68 ?? "") })
    }

    @Test("Printing parameter credentials redacts the parameters, and a scheme alone prints as itself")
    func parametersAreRedacted() throws {
        let secret: String = "6629fae49393a05397450978507c4ef1"
        let credentials = try Credentials(scheme: "Digest", parameters: [AuthenticationParameter(name: "response", value: secret)])
        let alone = try Credentials(scheme: "Negotiate")

        let actual = String(describing: credentials)

        #expect(actual == "Digest <redacted>")
        #expect(!actual.contains(secret))
        #expect(alone.description == "Negotiate")
    }
}
