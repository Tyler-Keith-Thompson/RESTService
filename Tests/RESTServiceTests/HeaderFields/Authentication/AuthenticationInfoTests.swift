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

@Suite("AuthenticationInfo", .timeLimit(.minutes(1)))
struct AuthenticationInfoTests {
    // MARK: From a response

    @Test("A 200's Authentication-Info parses into its parameters, read from the response")
    func responseCarriesParameters() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/me")
            let fieldValue: String = #"nextnonce="abc123", qop=auth, rspauth="6629fae4", nc=00000001"#
            let expected = try [
                AuthenticationParameter(name: "nextnonce", value: "abc123"),
                AuthenticationParameter(name: "qop", value: "auth"),
                AuthenticationParameter(name: "rspauth", value: "6629fae4"),
                AuthenticationParameter(name: "nc", value: "00000001"),
            ]
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(headerFields: [.authenticationInfo: fieldValue])))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))

            let response = try await sut.get(url).execute().response

            let actual = try #require(try response.headerFields.value(AuthenticationInfo.self))
            #expect(actual.parameters == expected)
            #expect(actual[parameter: "NextNonce"] == "abc123")
            #expect(actual[parameter: "cnonce"] == nil)
        }
    }

    @Test("A Proxy-Authentication-Info parses into its parameters, read from the response")
    func responseCarriesProxyParameters() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/me")
            let expected = try [AuthenticationParameter(name: "nextnonce", value: "proxy-1")]
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(headerFields: [.proxyAuthenticationInfo: #"nextnonce="proxy-1""#])))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))

            let response = try await sut.get(url).execute().response

            let actual = try #require(try response.headerFields.value(ProxyAuthenticationInfo.self))
            #expect(actual.parameters == expected)
            #expect(actual[parameter: "nextnonce"] == "proxy-1")
        }
    }

    @Test("An Authentication-Info field on two lines reads as one list of parameters")
    func twoLines() throws {
        var fields = HTTPFields()
        fields.append(HTTPField(name: .authenticationInfo, value: #"nextnonce="a""#))
        fields.append(HTTPField(name: .authenticationInfo, value: "qop=auth"))
        let expected = try [
            AuthenticationParameter(name: "nextnonce", value: "a"),
            AuthenticationParameter(name: "qop", value: "auth"),
        ]

        let actual = try #require(try fields.value(AuthenticationInfo.self))

        #expect(actual.parameters == expected)
    }

    // MARK: Parsing

    @Test("Parameters parse in order, names in any case, values in either form, with BWS around = and empty elements skipped")
    func parameters() throws {
        let expected = try [
            AuthenticationParameter(name: "rspauth", value: "a b"),
            AuthenticationParameter(name: "QOP", value: "auth"),
            AuthenticationParameter(name: "nc", value: "1"),
        ]

        let actual = try AuthenticationInfo(" , ,\trspauth = \"a b\" , ,qop\t=\tauth,, nc=\"1\" ,\t")

        #expect(actual.parameters == expected)
        #expect(actual.parameters.map(\.name) == ["rspauth", "qop", "nc"])
        #expect(actual[parameter: "qop"] == "auth")
    }

    @Test("A quoted-pair reads as the character after the backslash, and a comma inside quotes is part of the value", arguments: [
        (#"rspauth="a\"b""#, #"a"b"#),
        (#"rspauth="a\\b""#, #"a\b"#),
        (#"rspauth="\a\ b""#, "a b"),
        (#"rspauth="""#, ""),
        (#"rspauth="a,b, c=d""#, "a,b, c=d"),
        ("rspauth=\"\u{E9}\"", "\u{E9}"),
    ])
    func quotedPairs(fieldValue: String, expected: String) throws {
        let actual = try AuthenticationInfo(fieldValue)[parameter: "rspauth"]

        #expect(actual == expected)
    }

    @Test("A value with no parameters is the empty list", arguments: ["", " ", ",", " ,\t, "])
    func emptyList(fieldValue: String) throws {
        let expected = try AuthenticationInfo([])

        let actual = try AuthenticationInfo(fieldValue)
        let actualProxy = try ProxyAuthenticationInfo(fieldValue)

        #expect(actual == expected)
        #expect(actual.parameters.isEmpty)
        #expect(actual.fieldValue == "")
        #expect(actualProxy.parameters.isEmpty)
        #expect(actualProxy.fieldValue == "")
    }

    @Test("A single parameter is a list of one")
    func singleParameter() throws {
        let expected = try [AuthenticationParameter(name: "nextnonce", value: "abc")]

        let actual = try AuthenticationInfo("nextnonce=abc")
        let actualProxy = try ProxyAuthenticationInfo("nextnonce=abc")

        #expect(actual.parameters == expected)
        #expect(actualProxy.parameters == expected)
        #expect(actual.fieldValue == "nextnonce=abc")
    }

    @Test("A parameter given twice throws MalformedAuthentication, its names compared case-insensitively", arguments: [
        #"nextnonce="a", nextnonce="b""#,
        #"nextnonce="a", NextNonce="a""#,
        #"qop=auth, nextnonce=a, QOP=auth"#,
    ])
    func duplicateParameter(fieldValue: String) {
        #expect(throws: MalformedAuthentication()) { try AuthenticationInfo(fieldValue) }
        #expect(throws: MalformedAuthentication()) { try ProxyAuthenticationInfo(fieldValue) }
    }

    @Test("The same parameter on two field lines throws MalformedAuthentication, as the lines join into one list")
    func duplicateAcrossLines() {
        var fields = HTTPFields()
        fields.append(HTTPField(name: .authenticationInfo, value: #"nextnonce="a""#))
        fields.append(HTTPField(name: .authenticationInfo, value: #"nextnonce="b""#))

        #expect(throws: MalformedAuthentication()) { try fields.value(AuthenticationInfo.self) }
    }

    @Test("A value that breaks the #auth-param grammar throws MalformedAuthentication", arguments: [
        // An element with no `=`: a bare name, a challenge's scheme, a token68.
        "nextnonce", #"nextnonce="a", qop"#, #"Digest nextnonce="a""#, "abc==",
        // No value, or no name.
        "nextnonce=", "nextnonce= ,qop=auth", "=abc",
        // An unterminated quoted-string, a bad quoted-pair, a control character.
        #"nextnonce="a"#, #"nextnonce="a\"#, "nextnonce=\"a\\\u{1}\"", "nextnonce=\"a\u{1}\"",
        // Two elements with no comma between them.
        #"nextnonce="a" qop=auth"#, "nextnonce=a qop=auth",
        // Characters no token or quoted-string holds.
        "next nonce=a", "nextnonce=a b", "nextnonce=@", "n(once=a", "nextnonce=\u{E9}",
        // CR, LF or NUL outside a quoted-string, which OWS never covers.
        "nextnonce=a\r\n", "nextnonce=a,\nqop=auth", "next\u{0}nonce=a",
    ])
    func malformed(fieldValue: String) {
        #expect(throws: MalformedAuthentication()) { try AuthenticationInfo(fieldValue) }
        #expect(throws: MalformedAuthentication()) { try ProxyAuthenticationInfo(fieldValue) }
    }

    // MARK: Building and sending

    @Test("Parameters serialize in order, separated by a comma and a space, as tokens when they are, quoted otherwise, and a realm always quoted")
    func serialization() throws {
        let parameters = try [
            AuthenticationParameter(name: "nextnonce", value: "abc123"),
            AuthenticationParameter(name: "rspauth", value: #"a "b" c"#),
            AuthenticationParameter(name: "realm", value: "simple"),
            AuthenticationParameter(name: "empty", value: ""),
        ]
        let value = try AuthenticationInfo(parameters)
        let expected: String = #"nextnonce=abc123, rspauth="a \"b\" c", realm="simple", empty="""#

        let actual = value.fieldValue

        #expect(actual == expected)
        #expect(try AuthenticationInfo(actual) == value)
        #expect(try ProxyAuthenticationInfo(parameters).fieldValue == expected)
        #expect(try ProxyAuthenticationInfo(actual).parameters == parameters)
    }

    @Test("setValue writes Authentication-Info and Proxy-Authentication-Info under their names, in their serialized form")
    func sentUnderName() throws {
        var fields = HTTPFields()
        let value = try AuthenticationInfo([AuthenticationParameter(name: "nextnonce", value: "a")])
        let proxyValue = try ProxyAuthenticationInfo([AuthenticationParameter(name: "nextnonce", value: "b")])
        let expected: String = "nextnonce=a"
        let expectedProxy: String = "nextnonce=b"

        fields.setValue(value)
        fields.setValue(proxyValue)

        #expect(fields[.authenticationInfo] == expected)
        #expect(fields[.proxyAuthenticationInfo] == expectedProxy)
    }

    @Test("Building from parameters that name one twice, in any case, throws MalformedAuthentication")
    func malformedBuild() throws {
        let nextNonce = try AuthenticationParameter(name: "nextnonce", value: "a")
        let upperNextNonce = try AuthenticationParameter(name: "NEXTNONCE", value: "b")

        #expect(throws: MalformedAuthentication()) { try AuthenticationInfo([nextNonce, nextNonce]) }
        #expect(throws: MalformedAuthentication()) { try AuthenticationInfo([nextNonce, upperNextNonce]) }
        #expect(throws: MalformedAuthentication()) { try ProxyAuthenticationInfo([nextNonce, upperNextNonce]) }
    }

    @Test("Equality compares parameters in order, names case-insensitively and values exactly, and equal values hash alike")
    func equality() throws {
        let value = try AuthenticationInfo("qop=auth, nextnonce=a")

        let sameInAnyCase = try AuthenticationInfo(#"QOP="auth", NextNonce=a"#)
        let otherValueCase = try AuthenticationInfo("qop=Auth, nextnonce=a")
        let otherOrder = try AuthenticationInfo("nextnonce=a, qop=auth")

        #expect(sameInAnyCase == value)
        #expect(sameInAnyCase.hashValue == value.hashValue)
        #expect(otherValueCase != value)
        #expect(otherOrder != value)
    }

    @Test("Field names are Authentication-Info and Proxy-Authentication-Info")
    func fieldNames() {
        let expected: String = "Authentication-Info"
        let expectedProxy: String = "Proxy-Authentication-Info"

        #expect(AuthenticationInfo.fieldName == .authenticationInfo)
        #expect(ProxyAuthenticationInfo.fieldName == .proxyAuthenticationInfo)
        #expect(AuthenticationInfo.fieldName.rawName == expected)
        #expect(ProxyAuthenticationInfo.fieldName.rawName == expectedProxy)
    }
}
