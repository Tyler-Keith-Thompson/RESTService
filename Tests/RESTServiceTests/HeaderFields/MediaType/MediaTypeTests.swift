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

@Suite("MediaType", .timeLimit(.minutes(1)))
struct MediaTypeTests {
    // MARK: Parsing

    @Test("application/json; charset=utf-8 parses to its type, subtype and a charset parameter")
    func parsesTypeSubtypeAndCharset() throws {
        let expectedType: String = "application"
        let expectedSubtype: String = "json"
        let expectedParameters = try [MediaType.Parameter(name: "charset", value: "utf-8")]

        let actual = try MediaType("application/json; charset=utf-8")

        #expect(actual.type == expectedType)
        #expect(actual.subtype == expectedSubtype)
        #expect(actual.parameters == expectedParameters)
    }

    @Test("A media type without parameters parses with none")
    func noParameters() throws {
        let expectedParameters: [MediaType.Parameter] = []

        let expectedType: String = "text"
        let expectedSubtype: String = "plain"

        let actual = try MediaType("text/plain")

        #expect(actual.type == expectedType)
        #expect(actual.subtype == expectedSubtype)
        #expect(actual.parameters == expectedParameters)
    }

    @Test("Parameters keep the order they were written in")
    func parametersInOrder() throws {
        let expectedNames: [String] = ["charset", "boundary", "q"]

        let actual = try MediaType("multipart/form-data; charset=utf-8; boundary=xyz; q=1")

        #expect(actual.parameters.map(\.name) == expectedNames)
    }

    @Test("The parts keep the case they were written in")
    func keepsCase() throws {
        let expectedType: String = "Text"
        let expectedSubtype: String = "HTML"
        let expectedNames: [String] = ["Charset"]
        let expectedValues: [String] = ["UTF-8"]

        let actual = try MediaType("Text/HTML;Charset=UTF-8")

        #expect(actual.type == expectedType)
        #expect(actual.subtype == expectedSubtype)
        #expect(actual.parameters.map(\.name) == expectedNames)
        #expect(actual.parameters.map(\.value) == expectedValues)
    }

    @Test("Every tchar may appear in a token")
    func everyTokenCharacter() throws {
        let token: String = "!#$%&'*+-.^_`|~09AZaz"

        let actual = try MediaType("\(token)/\(token);\(token)=\(token)")

        #expect(actual.type == token)
        #expect(actual.subtype == token)
        #expect(actual.parameters.map(\.name) == [token])
        #expect(actual.parameters.map(\.value) == [token])
    }

    // RFC 6838 §4.2: restricted-name = restricted-name-first *126restricted-name-chars, so a name
    // runs to 127 characters, every restricted-name-char among them.
    @Test("A 127-character type, subtype and parameter name, using every restricted-name-char, parse and are sent back unchanged (RFC 6838 §4.2)")
    func longestRestrictedNames() throws {
        let restrictedNameChars = Array("abcxyzABCXYZ0189!#$&-^_.+")
        let longest = "a" + String((0 ..< 126).map { restrictedNameChars[$0 % restrictedNameChars.count] })
        let expectedLength: Int = 127
        let expectedFieldValue: String = "\(longest)/\(longest);\(longest)=v"

        let actual = try MediaType(expectedFieldValue)

        #expect(longest.count == expectedLength)
        #expect(actual.type == longest)
        #expect(actual.subtype == longest)
        #expect(actual.parameters.map(\.name) == [longest])
        #expect(actual.fieldValue == expectedFieldValue)
    }

    @Test("A one-character type, subtype, name and value parse")
    func oneCharacterTokens() throws {
        let expected = try MediaType(type: "a", subtype: "b", parameters: [MediaType.Parameter(name: "c", value: "d")])
        let expectedFieldValue: String = "a/b;c=d"

        let actual = try MediaType("a/b;c=d")

        #expect(actual == expected)
        #expect(actual.fieldValue == expectedFieldValue)
    }

    @Test("Spaces and tabs around each ; are optional whitespace", arguments: [
        "text/plain;charset=utf-8", "text/plain; charset=utf-8", "text/plain ;charset=utf-8", "text/plain \t ; \t charset=utf-8",
        "text/plain\t;\tcharset=utf-8",
    ])
    func optionalWhitespaceAroundSemicolon(fieldValue: String) throws {
        let expected = try MediaType(type: "text", subtype: "plain", parameters: [MediaType.Parameter(name: "charset", value: "utf-8")])

        let actual = try MediaType(fieldValue)

        #expect(actual == expected)
        #expect(actual.fieldValue == expected.fieldValue)
    }

    @Test("Spaces and tabs around the whole value are ignored", arguments: [" text/plain", "text/plain ", "\t text/plain \t", " text/plain; charset=utf-8 "])
    func whitespaceAroundValue(fieldValue: String) throws {
        let expectedType: String = "text"
        let expectedSubtype: String = "plain"

        let actual = try MediaType(fieldValue)

        #expect(actual.type == expectedType)
        #expect(actual.subtype == expectedSubtype)
    }

    @Test("A ; with no parameter after it is skipped, as RFC 9110 §5.6.6 makes the parameter optional", arguments: [
        "text/plain;", "text/plain; ", "text/plain;;", "text/plain; ; ;", "text/plain;;charset=utf-8", "text/plain;charset=utf-8;",
        "text/plain; ;charset=utf-8; ;",
    ])
    func emptyParameters(fieldValue: String) throws {
        let expectedFieldValue: String = fieldValue.contains("charset") ? "text/plain;charset=utf-8" : "text/plain"

        let actual = try MediaType(fieldValue)

        #expect(actual.fieldValue == expectedFieldValue)
    }

    @Test("A quoted-string is read without its quotes, each quoted-pair as the character after the backslash")
    func quotedStringWithEscapes() throws {
        let expected: String = #"say "hi" \ bye"#

        let actual = try MediaType(#"text/plain; title="say \"hi\" \\ bye""#)

        #expect(actual.parameters.map(\.value) == [expected])
    }

    @Test("A quoted-pair may escape any visible character, a space or a tab, which then reads as itself")
    func quotedPairOfOrdinaryCharacters() throws {
        let expected: String = "ab c\td"

        let actual = try MediaType("text/plain; x=\"\\a\\b\\ \\c\\\td\"")

        #expect(actual.parameters.map(\.value) == [expected])
    }

    @Test("A quoted-string may be empty, and may hold delimiters, spaces, tabs and obs-text")
    func quotedStringContents() throws {
        let expected: [String] = ["", "a;b=c, (d) /e", "\tf g\t", "café 日本"]

        let actual = try MediaType("text/plain; a=\"\"; b=\"a;b=c, (d) /e\"; c=\"\tf g\t\"; d=\"café 日本\"")

        #expect(actual.parameters.map(\.value) == expected)
    }

    @Test("A quoted-pair may escape obs-text")
    func quotedPairOfObsText() throws {
        let expected: String = "é"

        let actual = try MediaType("text/plain; x=\"\\é\"")

        #expect(actual.parameters.map(\.value) == [expected])
    }

    @Test("A quoted token and the token are the same value")
    func quotedTokenEqualsToken() throws {
        let expected = try MediaType("text/plain; charset=utf-8")
        let expectedValues: [String] = ["utf-8"]

        let actual = try MediaType(#"text/plain; charset="utf-8""#)

        #expect(actual == expected)
        #expect(actual.parameters.map(\.value) == expectedValues)
    }

    // MARK: Malformed values

    @Test("A value without a subtype throws MalformedMediaType", arguments: ["", " ", "\t", "text", "text/", "text/ ", "text/;charset=utf-8", "text;charset=utf-8"])
    func missingSubtype(fieldValue: String) {
        #expect(throws: MalformedMediaType()) { try MediaType(fieldValue) }
    }

    @Test("An empty type throws MalformedMediaType", arguments: ["/plain", " /plain", "/", "/plain; charset=utf-8"])
    func emptyType(fieldValue: String) {
        #expect(throws: MalformedMediaType()) { try MediaType(fieldValue) }
    }

    @Test("Whitespace around the / throws MalformedMediaType", arguments: ["text /plain", "text/ plain", "text\t/plain"])
    func whitespaceAroundSlash(fieldValue: String) {
        #expect(throws: MalformedMediaType()) { try MediaType(fieldValue) }
    }

    @Test("A character no token holds throws MalformedMediaType", arguments: [
        "te@xt/plain", "text/pl(a)in", "té/plain", "text/plain/html", "text/plain; ch[a]rset=utf-8", "text/plain; charset=utf{8}",
        "text/plain; charset=é", "text/plain; charset=utf\u{7F}8", "text/plain; charset=utf\u{01}8", "text\u{00}/plain",
    ])
    func nonTokenCharacters(fieldValue: String) {
        #expect(throws: MalformedMediaType()) { try MediaType(fieldValue) }
    }

    @Test("A parameter without = or a value throws MalformedMediaType", arguments: [
        "text/plain; charset", "text/plain; charset=", "text/plain; =utf-8", "text/plain; charset=;", "text/plain; charset utf-8",
    ])
    func incompleteParameter(fieldValue: String) {
        #expect(throws: MalformedMediaType()) { try MediaType(fieldValue) }
    }

    @Test("Whitespace around a parameter's = throws MalformedMediaType, as RFC 9110 §5.6.6 allows none", arguments: [
        "text/plain; charset =utf-8", "text/plain; charset= utf-8", "text/plain; charset = utf-8", "text/plain; charset=\t\"utf-8\"",
    ])
    func whitespaceAroundEquals(fieldValue: String) {
        #expect(throws: MalformedMediaType()) { try MediaType(fieldValue) }
    }

    @Test("An unterminated quoted-string throws MalformedMediaType", arguments: [
        #"text/plain; x=""#, #"text/plain; x="abc"#, #"text/plain; x="abc\""#, #"text/plain; x="abc; y=d"#,
    ])
    func unterminatedQuote(fieldValue: String) {
        #expect(throws: MalformedMediaType()) { try MediaType(fieldValue) }
    }

    @Test("A backslash at the end of a quoted-string or before a control character throws MalformedMediaType", arguments: [
        "text/plain; x=\"abc\\", "text/plain; x=\"a\\\u{01}\"", "text/plain; x=\"a\\\u{7F}\"", "text/plain; x=\"a\\\u{0A}\"", "text/plain; x=\"a\\\u{00}\"",
    ])
    func badQuotedPair(fieldValue: String) {
        #expect(throws: MalformedMediaType()) { try MediaType(fieldValue) }
    }

    @Test("A control character in a quoted-string throws MalformedMediaType", arguments: [
        "text/plain; x=\"a\u{01}b\"", "text/plain; x=\"a\u{7F}b\"", "text/plain; x=\"a\u{0D}\u{0A}b\"", "text/plain; x=\"a\u{00}b\"",
    ])
    func controlInQuotedString(fieldValue: String) {
        #expect(throws: MalformedMediaType()) { try MediaType(fieldValue) }
    }

    @Test("Anything after the media type but whitespace and parameters throws MalformedMediaType", arguments: [
        "text/plain x", "text/plain; charset=utf-8 x", #"text/plain; charset="utf-8"x"#, #"text/plain; charset="utf-8" x"#, "text/plain,",
        "text/plain; charset=utf-8,", "text/plain (comment)", "text/plain\u{0A}",
    ])
    func trailingJunk(fieldValue: String) {
        #expect(throws: MalformedMediaType()) { try MediaType(fieldValue) }
    }

    @Test("A parameter given twice throws MalformedMediaType, as RFC 6838 §4.3 makes that an error", arguments: [
        "text/plain; charset=utf-8; charset=utf-8", "text/plain; charset=utf-8; Charset=latin1", "text/plain; a=1; b=2; A=3",
    ])
    func duplicateParameter(fieldValue: String) {
        #expect(throws: MalformedMediaType()) { try MediaType(fieldValue) }
    }

    @Test("A Content-Type field sent twice throws MalformedMediaType rather than picking one, per RFC 9110 §8.3")
    func duplicatedField() {
        var sut = HTTPFields()
        sut.append(HTTPField(name: .contentType, value: "text/plain"))
        sut.append(HTTPField(name: .contentType, value: "application/json"))

        #expect(throws: MalformedMediaType()) { try sut.value(MediaType.self) }
    }

    @Test("A Content-Type that appears to be a list throws MalformedMediaType, whether its lines agree or not", arguments: [
        ["text/plain, application/json"], ["application/json", "application/json"], ["text/plain; charset=utf-8", "text/plain"], ["text/plain", ""],
    ])
    func listLikeField(lines: [String]) {
        var sut = HTTPFields()
        for line in lines {
            sut.append(HTTPField(name: .contentType, value: line))
        }

        #expect(throws: MalformedMediaType()) { try sut.value(MediaType.self) }
    }

    // MARK: Equality

    @Test("RFC 9110 §8.3.1's four spellings of HTML in UTF-8 are equal, and hash alike", arguments: [
        "text/html;charset=utf-8", #"Text/HTML;Charset="utf-8""#, #"text/html; charset="utf-8""#, "text/html;charset=UTF-8",
    ])
    func rfcEquivalentForms(fieldValue: String) throws {
        let expected = try MediaType("text/html;charset=utf-8")

        let actual = try MediaType(fieldValue)

        #expect(actual == expected)
        #expect(actual.hashValue == expected.hashValue)
    }

    @Test("Type, subtype and parameter names compare case-insensitively")
    func caseInsensitiveParts() throws {
        let expected = try MediaType("application/vnd.example+json; Version=2")

        let actual = try MediaType("APPLICATION/VND.Example+JSON; version=2")

        #expect(actual == expected)
        #expect(actual.hashValue == expected.hashValue)
    }

    @Test("A parameter value other than charset compares exactly")
    func otherValuesCaseSensitive() throws {
        let lowercase = try MediaType("multipart/form-data; boundary=abc")
        let uppercase = try MediaType("multipart/form-data; boundary=ABC")

        let actual = lowercase == uppercase

        #expect(!actual)
    }

    @Test("A charset value compares case-insensitively only in ASCII")
    func charsetCaseInsensitiveInASCII() throws {
        let lowercase = try MediaType("text/plain; charset=\"é-a\"")
        let uppercase = try MediaType("text/plain; charset=\"É-A\"")

        let actual = lowercase == uppercase

        #expect(!actual)
    }

    @Test("Parameter order doesn't matter to equality or the hash")
    func orderInsensitive() throws {
        let expected = try MediaType("text/plain; a=1; b=2; c=3")

        let actual = try MediaType("text/plain; c=3; a=1; b=2")

        #expect(actual == expected)
        #expect(actual.hashValue == expected.hashValue)
        #expect(Set([actual, expected]).count == 1)
    }

    @Test("A missing, extra or different parameter, type or subtype makes media types unequal", arguments: [
        "text/plain", "text/plain; charset=utf-8; format=flowed", "text/plain; charset=latin1", "text/html; charset=utf-8",
        "image/plain; charset=utf-8", "text/plain; encoding=utf-8",
    ])
    func unequal(fieldValue: String) throws {
        let other = try MediaType("text/plain; charset=utf-8")
        let sut = try MediaType(fieldValue)

        let actual = sut == other

        #expect(!actual)
    }

    // MARK: Serializing

    @Test("A media type serializes as type/subtype, then ;name=value for each parameter, in order", arguments: [
        ("text/html; charset=utf-8", "text/html;charset=utf-8"), ("Text/HTML", "Text/HTML"), ("a/b; c=d;e=f ; g=h", "a/b;c=d;e=f;g=h"),
        (#"text/plain; charset="utf-8""#, "text/plain;charset=utf-8"), ("text/plain;;", "text/plain"),
    ])
    func serializes(fieldValue: String, expected: String) throws {
        let sut = try MediaType(fieldValue)

        let actual = sut.fieldValue

        #expect(actual == expected)
    }

    @Test("A value that is not a token is quoted, escaping only \" and \\", arguments: [
        ("", #""""#), ("a b", #""a b""#), (#"say "hi""#, #""say \"hi\"""#), (#"a\b"#, #""a\\b""#), ("a;b", #""a;b""#), ("é", #""é""#),
        ("\t", "\"\t\""), ("a=b", #""a=b""#),
    ])
    func quotesNonTokens(value: String, expectedValue: String) throws {
        let expected = "text/plain;x=\(expectedValue)"
        let sut = try MediaType(type: "text", subtype: "plain", parameters: [MediaType.Parameter(name: "x", value: value)])

        let actual = sut.fieldValue

        #expect(actual == expected)
    }

    @Test("A quoted value serializes and parses back to itself")
    func quotedRoundTrip() throws {
        let expected = try MediaType(type: "text", subtype: "plain", parameters: [MediaType.Parameter(name: "title", value: #"\"quoted\" \ ; "#)])

        let actual = try MediaType(expected.fieldValue)

        #expect(actual == expected)
        #expect(actual.parameters.map(\.value) == expected.parameters.map(\.value))
    }

    // MARK: Building

    @Test("A type or subtype that is not a token throws MalformedMediaType", arguments: [("", "plain"), ("text", ""), ("te xt", "plain"), ("text", "pl/ain"), ("té", "plain")])
    func buildingNonTokenTypes(type: String, subtype: String) {
        #expect(throws: MalformedMediaType()) { try MediaType(type: type, subtype: subtype) }
    }

    @Test("Building with two parameters of the same name, in any case, throws MalformedMediaType")
    func buildingDuplicateParameters() throws {
        let parameters = try [MediaType.Parameter(name: "charset", value: "utf-8"), MediaType.Parameter(name: "CHARSET", value: "latin1")]

        #expect(throws: MalformedMediaType()) { try MediaType(type: "text", subtype: "plain", parameters: parameters) }
    }

    @Test("A parameter name that is not a token throws MalformedMediaType", arguments: ["", "char set", "a=b", "a;b", "é"])
    func buildingNonTokenName(name: String) {
        #expect(throws: MalformedMediaType()) { try MediaType.Parameter(name: name, value: "x") }
    }

    @Test("A parameter value with a control character a quoted-string can't carry throws MalformedMediaType", arguments: [
        "\u{00}", "a\u{01}", "\u{0A}", "a\u{0D}\u{0A}b", "\u{1F}", "\u{7F}",
    ])
    func buildingControlValue(value: String) {
        #expect(throws: MalformedMediaType()) { try MediaType.Parameter(name: "x", value: value) }
    }

    @Test("A parameter value may hold a tab, a space, any visible character and obs-text")
    func buildingAnyQuotableValue() throws {
        let value: String = "\t !\"#\\~é"

        let actual = try MediaType.Parameter(name: "x", value: value)

        #expect(actual.value == value)
    }

    // MARK: Reading parameters

    @Test("A parameter's value is found by its name, compared case-insensitively, or nil when there is none")
    func parameterSubscript() throws {
        let expectedCharset: String = "utf-8"
        let expectedFormat: String = "flowed"
        let sut = try MediaType("text/plain; Charset=utf-8; format=flowed")

        let actualCharset = sut[parameter: "charset"]
        let actualFormat = sut[parameter: "FORMAT"]
        let actualMissing = sut[parameter: "boundary"]

        #expect(actualCharset == expectedCharset)
        #expect(actualFormat == expectedFormat)
        #expect(actualMissing == nil)
    }

    // MARK: JSON

    @Test("application/json and any +json subtype are JSON, in any case", arguments: [
        "application/json", "APPLICATION/JSON; charset=utf-8", "application/problem+json", "application/vnd.api+JSON", "text/x+json", "a/b+json",
    ])
    func isJSON(fieldValue: String) throws {
        let sut = try MediaType(fieldValue)

        let actual = sut.isJSON

        #expect(actual)
    }

    @Test("Other media types are not JSON", arguments: [
        "text/json", "application/jsonx", "application/json-seq", "application/+json", "application/json+xml", "text/plain; format=json",
    ])
    func isNotJSON(fieldValue: String) throws {
        let sut = try MediaType(fieldValue)

        let actual = sut.isJSON

        #expect(!actual)
    }

    @Test("applicationJSON is application/json with no parameters, read from Content-Type")
    func applicationJSON() throws {
        let expected = try MediaType("application/json")
        let expectedName = HTTPField.Name.contentType
        let expectedFieldValue: String = "application/json"

        let actual = MediaType.applicationJSON

        #expect(actual == expected)
        #expect(actual.fieldValue == expectedFieldValue)
        #expect(actual.parameters.isEmpty)
        #expect(MediaType.fieldName == expectedName)
    }

    // MARK: Through the client

    @Test("A media type read from a stubbed response, set on a request in a modifier, is sent as its field value")
    func roundTripThroughClient() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/echo")
            let received: String = #"application/vnd.example+json; Charset="UTF-8"; title="a \"b\"""#
            let expectedFieldValue: String = #"application/vnd.example+json;Charset=UTF-8;title="a \"b\"""#
            let session = URLSession.stubbed(
                NetworkStub(url, respond: StubbedResponse(headerFields: [.contentType: received])),
                NetworkStub(url, method: .post, respond: StubbedResponse())
            )
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))
            let expected = try MediaType(received)

            let response = try await sut.get(url).execute().response
            let actual = try #require(try response.headerFields.value(MediaType.self))
            _ = try await sut.post(url, body: Data("{}".utf8)) {
                var request = $0
                request.headerFields.setValue(actual)
                return request
            }
            .execute()
            let sent = try #require(session.receivedRequests.last)

            #expect(actual == expected)
            #expect(actual.isJSON)
            #expect(sent.headerFields[.contentType] == expectedFieldValue)
            #expect(try sent.headerFields.value(MediaType.self) == expected)
        }
    }

    @Test("A response without Content-Type gives nil")
    func absentContentType() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/empty")
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse()))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))

            let response = try await sut.get(url).execute().response
            let actual = try response.headerFields.value(MediaType.self)

            #expect(actual == nil)
        }
    }

    @Test("A response with a malformed Content-Type throws MalformedMediaType when it is read")
    func malformedContentType() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/bad")
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(headerFields: [.contentType: "json"])))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))

            let response = try await sut.get(url).execute().response
            func read() throws -> MediaType? { try response.headerFields.value(MediaType.self) }

            #expect(throws: MalformedMediaType()) { try read() }
        }
    }
}
