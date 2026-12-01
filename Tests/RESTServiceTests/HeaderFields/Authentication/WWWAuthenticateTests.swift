import DependencyInjection
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import HTTPTypes
import Logging
import RESTService
import RESTServiceTestSupport
import Testing
import URLMacro

@Suite("WWWAuthenticate", .timeLimit(.minutes(1)))
struct WWWAuthenticateTests {
    // MARK: From a response

    @Test("A 401's WWW-Authenticate with two challenges parses into both, read from the thrown HTTPClientError")
    func unauthorizedCarriesChallenges() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/me")
            let fieldValue: String = #"Basic realm="a", Bearer realm="b", error="invalid_token""#
            let expected = try [
                Challenge(scheme: "Basic", parameters: [AuthenticationParameter(name: "realm", value: "a")]),
                Challenge(scheme: "Bearer", parameters: [
                    AuthenticationParameter(name: "realm", value: "b"),
                    AuthenticationParameter(name: "error", value: "invalid_token"),
                ]),
            ]
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(status: .unauthorized, headerFields: [.wwwAuthenticate: fieldValue])))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            func get() async throws {
                _ = try await sut.get(url).execute()
            }
            let error = await #expect(throws: HTTPClientError.unauthorized) { try await get() }

            let actual = try #require(try error?.response?.headerFields.value(WWWAuthenticate.self))
            #expect(actual.challenges == expected)
            #expect(actual.challenges.map(\.realm) == ["a", "b"])
            #expect(actual.challenges.last?[parameter: "error"] == "invalid_token")
        }
    }

    @Test("A 407's Proxy-Authenticate parses into its challenges, read from the thrown HTTPClientError")
    func proxyAuthenticationRequiredCarriesChallenges() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/me")
            let expected = try [Challenge(scheme: "Basic", parameters: [
                AuthenticationParameter(name: "realm", value: "proxy"),
                AuthenticationParameter(name: "charset", value: "UTF-8"),
            ])]
            let stubbed = StubbedResponse(status: .proxyAuthenticationRequired, headerFields: [.proxyAuthenticate: #"Basic realm="proxy", charset="UTF-8""#])
            let session = URLSession.stubbed(NetworkStub(url, respond: stubbed))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            func get() async throws {
                _ = try await sut.get(url).execute()
            }
            let error = await #expect(throws: HTTPClientError.proxyAuthenticationRequired) { try await get() }

            let actual = try #require(try error?.response?.headerFields.value(ProxyAuthenticate.self))
            #expect(actual.challenges == expected)
        }
    }

    @Test("A WWW-Authenticate field on two lines reads as one list of challenges")
    func twoLines() throws {
        var fields = HTTPFields()
        fields.append(HTTPField(name: .wwwAuthenticate, value: #"Basic realm="a""#))
        fields.append(HTTPField(name: .wwwAuthenticate, value: "Negotiate"))
        let expected = try [
            Challenge(scheme: "Basic", parameters: [AuthenticationParameter(name: "realm", value: "a")]),
            Challenge(scheme: "Negotiate"),
        ]

        let actual = try #require(try fields.value(WWWAuthenticate.self))

        #expect(actual.challenges == expected)
    }

    // MARK: Parsing

    @Test("RFC 9110 §11.6.1's example is two challenges, the second with three parameters")
    func rfcExample() throws {
        let expected = try [
            Challenge(scheme: "Basic", parameters: [AuthenticationParameter(name: "realm", value: "simple")]),
            Challenge(scheme: "Newauth", parameters: [
                AuthenticationParameter(name: "realm", value: "apps"),
                AuthenticationParameter(name: "type", value: "1"),
                AuthenticationParameter(name: "title", value: #"Login to "apps""#),
            ]),
        ]

        let actual = try WWWAuthenticate(#"Basic realm="simple", Newauth realm="apps", type=1, title="Login to \"apps\"""#)

        #expect(actual.challenges == expected)
    }

    @Test("RFC 6750 §3's Bearer challenge reads its realm, error and error_description")
    func bearerChallenge() throws {
        let fieldValue: String = #"Bearer realm="example", error="invalid_token", error_description="The access token expired", scope="openid profile""#

        let actual = try #require(try WWWAuthenticate(fieldValue).challenges.first)

        #expect(actual.scheme == "Bearer")
        #expect(actual.realm == "example")
        #expect(actual[parameter: "error"] == "invalid_token")
        #expect(actual[parameter: "error_description"] == "The access token expired")
        #expect(actual[parameter: "scope"] == "openid profile")
        #expect(actual[parameter: "error_uri"] == nil)
    }

    @Test("A token68 challenge keeps its = padding, and the next element starts a challenge")
    func token68Challenge() throws {
        let expected = try [
            Challenge(scheme: "Negotiate", token68: "YIIBhQYGKwYBBQUCoIIBeTCCAXWg=="),
            Challenge(scheme: "Basic", parameters: [AuthenticationParameter(name: "realm", value: "a")]),
        ]

        let actual = try WWWAuthenticate(#"Negotiate YIIBhQYGKwYBBQUCoIIBeTCCAXWg==, Basic realm="a""#)

        #expect(actual.challenges == expected)
        #expect(actual.challenges.first?.token68 == "YIIBhQYGKwYBBQUCoIIBeTCCAXWg==")
    }

    @Test("An element of a name and = with nothing after it is a token68, as an auth-param needs a value", arguments: ["Foo a=", "Foo a= ", "Foo a=,"])
    func token68EndingInEquals(fieldValue: String) throws {
        let expected = try [Challenge(scheme: "Foo", token68: "a=")]

        let actual = try WWWAuthenticate(fieldValue)

        #expect(actual.challenges == expected)
    }

    @Test("Schemes and parameter names read in any case, and compare case-insensitively")
    func caseInsensitive() throws {
        let expected = try [Challenge(scheme: "Basic", parameters: [
            AuthenticationParameter(name: "realm", value: "a"),
            AuthenticationParameter(name: "charset", value: "UTF-8"),
        ])]

        let actual = try WWWAuthenticate(#"bAsIc REALM="a", CharSet=UTF-8"#)

        #expect(actual.challenges == expected)
        #expect(actual.challenges.first?.scheme == "bAsIc")
        #expect(actual.challenges.first?.realm == "a")
        #expect(actual.hashValue == WWWAuthenticate(expected).hashValue)
    }

    @Test("Parameter values compare exactly, a realm's included")
    func valuesCaseSensitive() throws {
        let lower = try WWWAuthenticate(#"Basic realm="apps""#)

        let actual = try WWWAuthenticate(#"Basic realm="Apps""#)

        #expect(actual != lower)
    }

    @Test("A quoted-pair reads as the character after the backslash", arguments: [
        (#"Basic realm="a\"b""#, #"a"b"#),
        (#"Basic realm="a\\b""#, #"a\b"#),
        (#"Basic realm="\a\ b""#, "a b"),
        (#"Basic realm="""#, ""),
        (#"Basic realm="a,b, c=d""#, "a,b, c=d"),
        // A combining mark straight after the opening quote, which joins it in one Character.
        ("Basic realm=\"\u{329}\u{E9}\", r=\"\\\u{E9}\"", "\u{329}\u{E9}"),
    ])
    func quotedPairs(fieldValue: String, expected: String) throws {
        let actual = try WWWAuthenticate(fieldValue).challenges.first?.realm

        #expect(actual == expected)
    }

    @Test("A token value reads as the quoted one does")
    func tokenValue() throws {
        let expected = try WWWAuthenticate(#"Basic realm="simple""#)

        let actual = try WWWAuthenticate("Basic realm=simple")

        #expect(actual == expected)
    }

    @Test("Whitespace around = and around elements, and empty elements anywhere, are skipped")
    func emptyElementsAndWhitespace() throws {
        let expected = try [
            Challenge(scheme: "Basic", parameters: [
                AuthenticationParameter(name: "realm", value: "a"),
                AuthenticationParameter(name: "charset", value: "UTF-8"),
            ]),
            Challenge(scheme: "Bearer", parameters: [AuthenticationParameter(name: "error", value: "x")]),
            Challenge(scheme: "Negotiate"),
        ]

        let actual = try WWWAuthenticate(" , ,\tBasic realm = \"a\" , ,charset\t=\tUTF-8,, Bearer error=x ,Negotiate, ,\t")

        #expect(actual.challenges == expected)
    }

    @Test("A scheme followed by a space takes the parameters after an empty element")
    func spaceThenEmptyElement() throws {
        let expected = try [Challenge(scheme: "Basic", parameters: [AuthenticationParameter(name: "realm", value: "a")])]

        let actual = try WWWAuthenticate(#"Basic ,realm="a""#)

        #expect(actual.challenges == expected)
    }

    @Test("A value with no challenges is the empty list", arguments: ["", " ", ",", " ,\t, "])
    func emptyList(fieldValue: String) throws {
        let actual = try WWWAuthenticate(fieldValue)

        #expect(actual.challenges.isEmpty)
        #expect(actual.fieldValue == "")
    }

    @Test("One scheme alone is one challenge with nothing after it")
    func oneSchemeAlone() throws {
        let expected = try [Challenge(scheme: "Negotiate")]

        let actual = try WWWAuthenticate("Negotiate")

        #expect(actual.challenges == expected)
        #expect(actual.challenges.first?.token68 == nil)
        #expect(actual.challenges.first?.parameters.isEmpty == true)
        #expect(actual.challenges.first?.realm == nil)
    }

    @Test("A parameter given twice in one challenge throws, in any case")
    func duplicateParameter() {
        #expect(throws: MalformedAuthentication()) { try WWWAuthenticate(#"Basic realm="a", realm="b""#) }
        #expect(throws: MalformedAuthentication()) { try WWWAuthenticate(#"Basic realm="a", REALM="a""#) }
    }

    @Test("The same parameter in two challenges is fine")
    func sameParameterInTwoChallenges() throws {
        let actual = try WWWAuthenticate(#"Basic realm="a", Basic realm="b""#)

        #expect(actual.challenges.map(\.realm) == ["a", "b"])
    }

    @Test("A value that breaks the grammar throws MalformedAuthentication", arguments: [
        // A parameter where none may be: first, after a token68, after a scheme with no space.
        #"realm="a""#, "Negotiate abc, realm=\"a\"", #"Basic, realm="a""#,
        // A tab where 1*SP must follow the scheme.
        "Basic\trealm=\"a\"",
        // No value, an unterminated quoted-string, a bad quoted-pair.
        "Basic a=1, realm=", #"Basic realm="a", charset= "#, #"Basic realm="a"#, #"Basic realm="a\"#, "Basic realm=\"a\\\u{1}\"",
        // A control character in a quoted-string.
        "Basic realm=\"a\u{1}\"",
        // Two elements with no comma between them.
        #"Basic realm="a" Bearer"#, #"Basic realm="a" charset=x"#, "Negotiate abc def",
        // Characters no token, token68 or quoted-string holds.
        "Ba(sic realm=\"a\"", "Basic realm=a b", "Basic re alm=\"a\"", "Basic \"a\"", "Basic realm=@",
        // A token68 holding a character only a token holds.
        "Negotiate abc!",
    ])
    func malformed(fieldValue: String) {
        #expect(throws: MalformedAuthentication()) { try WWWAuthenticate(fieldValue) }
        #expect(throws: MalformedAuthentication()) { try ProxyAuthenticate(fieldValue) }
    }

    // MARK: Building and sending

    @Test("Challenges serialize in order, a realm quoted, and parse back")
    func serialization() throws {
        let value = try WWWAuthenticate([
            Challenge(scheme: "Basic", parameters: [
                AuthenticationParameter(name: "realm", value: "simple"),
                AuthenticationParameter(name: "charset", value: "UTF-8"),
            ]),
            Challenge(scheme: "Negotiate", token68: "abc=="),
            Challenge(scheme: "Newauth"),
            Challenge(scheme: "Bearer", parameters: [AuthenticationParameter(name: "error_description", value: #"The "token" expired"#)]),
        ])
        let expected: String = #"Basic realm="simple", charset=UTF-8, Negotiate abc==, Newauth, Bearer error_description="The \"token\" expired""#

        let actual = value.fieldValue

        #expect(actual == expected)
        #expect(try WWWAuthenticate(actual) == value)
        #expect(try ProxyAuthenticate(actual).challenges == value.challenges)
        #expect(ProxyAuthenticate(value.challenges).fieldValue == expected)
    }

    @Test("A challenge of a scheme that is not a token, a bad token68 or a parameter given twice throws MalformedAuthentication")
    func malformedChallenge() throws {
        let realm = try AuthenticationParameter(name: "realm", value: "a")
        let upperRealm = try AuthenticationParameter(name: "Realm", value: "b")

        #expect(throws: MalformedAuthentication()) { try Challenge(scheme: "Bas ic") }
        #expect(throws: MalformedAuthentication()) { try Challenge(scheme: "", parameters: [realm]) }
        #expect(throws: MalformedAuthentication()) { try Challenge(scheme: "Negotiate", token68: "") }
        #expect(throws: MalformedAuthentication()) { try Challenge(scheme: "Negotiate", token68: "a=b") }
        #expect(throws: MalformedAuthentication()) { try Challenge(scheme: "Basic", parameters: [realm, upperRealm]) }
    }

    @Test("Field names are WWW-Authenticate and Proxy-Authenticate")
    func fieldNames() {
        #expect(WWWAuthenticate.fieldName == .wwwAuthenticate)
        #expect(ProxyAuthenticate.fieldName == .proxyAuthenticate)
    }
}
