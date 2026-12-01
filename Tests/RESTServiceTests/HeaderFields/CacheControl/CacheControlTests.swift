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

@Suite("CacheControl", .timeLimit(.minutes(1)))
struct CacheControlTests {
    // MARK: Parsing

    @Test("max-age=60, must-revalidate parses to those two directives, in order")
    func maxAgeAndMustRevalidate() throws {
        let expected: [CacheControl.Directive] = [.maxAge(60), .mustRevalidate]

        let actual = try CacheControl("max-age=60, must-revalidate")

        #expect(actual.directives == expected)
    }

    @Test("Every request directive of RFC 9111 §5.2.1 parses to its case", arguments: [
        ("max-age=5", CacheControl.Directive.maxAge(5)),
        ("max-stale", .maxStale(nil)),
        ("max-stale=10", .maxStale(10)),
        ("min-fresh=20", .minFresh(20)),
        ("no-cache", .noCache()),
        ("no-store", .noStore),
        ("no-transform", .noTransform),
        ("only-if-cached", .onlyIfCached),
    ])
    func requestDirectives(fieldValue: String, expected: CacheControl.Directive) throws {
        let actual = try CacheControl(fieldValue)

        #expect(actual.directives == [expected])
    }

    @Test("Every response directive of RFC 9111 §5.2.2 parses to its case", arguments: [
        ("max-age=0", CacheControl.Directive.maxAge(0)),
        ("must-revalidate", .mustRevalidate),
        ("must-understand", .mustUnderstand),
        ("no-cache", .noCache()),
        ("no-store", .noStore),
        ("no-transform", .noTransform),
        ("private", .private()),
        ("proxy-revalidate", .proxyRevalidate),
        ("public", .public),
        ("s-maxage=10", .sMaxAge(10)),
    ])
    func responseDirectives(fieldValue: String, expected: CacheControl.Directive) throws {
        let actual = try CacheControl(fieldValue)

        #expect(actual.directives == [expected])
    }

    @Test("Directive names compare case-insensitively")
    func caseInsensitiveNames() throws {
        let expected: [CacheControl.Directive] = [.maxAge(5), .noStore, .private(), .sMaxAge(7), .maxStale(nil), .onlyIfCached]

        let actual = try CacheControl("MAX-AGE=5, No-Store, PRIVATE, S-MaxAge=7, Max-Stale, oNLY-iF-cACHED")

        #expect(actual.directives == expected)
    }

    @Test("Delta-seconds in the quoted-string form parses as in the token form", arguments: [
        ("max-age=\"5\"", CacheControl.Directive.maxAge(5)),
        ("max-stale=\"10\"", .maxStale(10)),
        ("min-fresh=\"20\"", .minFresh(20)),
        ("s-maxage=\"30\"", .sMaxAge(30)),
        ("max-age=\"\\5\"", .maxAge(5)),
    ])
    func quotedDeltaSeconds(fieldValue: String, expected: CacheControl.Directive) throws {
        let actual = try CacheControl(fieldValue)

        #expect(actual.directives == [expected])
    }

    @Test("Delta-seconds past 2^31 reads as 2^31, and up to it as written", arguments: [
        ("0", UInt64(0)),
        ("007", 7),
        ("2147483647", 2_147_483_647),
        ("2147483648", 2_147_483_648),
        ("2147483649", 2_147_483_648),
        ("99999999999999999999999999999", 2_147_483_648),
    ])
    func clampedDeltaSeconds(argument: String, expected: UInt64) throws {
        let actual = try CacheControl("max-age=\(argument), max-stale=\(argument), min-fresh=\(argument), s-maxage=\(argument)")

        #expect(actual.directives == [.maxAge(expected), .maxStale(expected), .minFresh(expected), .sMaxAge(expected)])
    }

    @Test("no-cache and private read a quoted list of field names, in order")
    func fieldNameLists() throws {
        let setCookie = try #require(HTTPField.Name("Set-Cookie"))
        let example = try #require(HTTPField.Name("X-Example"))
        let expected: [CacheControl.Directive] = [.noCache(fieldNames: [setCookie, example]), .private(fieldNames: [example])]

        let actual = try CacheControl(#"no-cache="Set-Cookie, X-Example", private="X-Example""#)

        #expect(actual.directives == expected)
    }

    @Test("A field-name list skips optional whitespace and empty elements inside its quotes")
    func fieldNameListWhitespace() throws {
        let first = try #require(HTTPField.Name("a"))
        let second = try #require(HTTPField.Name("b"))
        let expected: [CacheControl.Directive] = [.noCache(fieldNames: [first, second])]

        let actual = try CacheControl("no-cache=\" , a ,,\tb , \"")

        #expect(actual.directives == expected)
    }

    @Test("A field name in the token form is a list of one")
    func fieldNameToken() throws {
        let setCookie = try #require(HTTPField.Name("Set-Cookie"))
        let expected: [CacheControl.Directive] = [.private(fieldNames: [setCookie]), .noCache(fieldNames: [setCookie])]

        let actual = try CacheControl("private=Set-Cookie, no-cache=Set-Cookie")

        #expect(actual.directives == expected)
    }

    @Test("An empty field-name list is the unqualified directive", arguments: [#"no-cache="""#, #"no-cache=" , ""#])
    func emptyFieldNameList(fieldValue: String) throws {
        let expected: [CacheControl.Directive] = [.noCache()]

        let actual = try CacheControl(fieldValue)

        #expect(actual.directives == expected)
    }

    @Test("Field names compare case-insensitively and keep the case they were written in")
    func fieldNamesCaseInsensitive() throws {
        let expected = try CacheControl(#"no-cache="set-cookie""#)
        let expectedFieldValue: String = #"no-cache="SET-COOKIE""#

        let actual = try CacheControl(#"no-cache="SET-COOKIE""#)

        #expect(actual == expected)
        #expect(actual.hashValue == expected.hashValue)
        #expect(actual.fieldValue == expectedFieldValue)
    }

    @Test("A defined directive with an argument its definition doesn't allow is kept as an extension, as written", arguments: [
        ("max-age=soon", "max-age", "soon"),
        ("max-age=-1", "max-age", "-1"),
        ("max-age=1.5", "max-age", "1.5"),
        ("Max-Age=\"\"", "Max-Age", ""),
        ("min-fresh=x", "min-fresh", "x"),
        ("s-maxage=\"1 2\"", "s-maxage", "1 2"),
        ("max-stale=never", "max-stale", "never"),
        ("no-store=1", "no-store", "1"),
        ("public=\"\"", "public", ""),
        ("must-revalidate=yes", "must-revalidate", "yes"),
        ("no-cache=\"a b\"", "no-cache", "a b"),
        ("private=\"é\"", "private", "é"),
        ("no-cache=\"a;b\"", "no-cache", "a;b"),
    ])
    func invalidArgument(fieldValue: String, name: String, argument: String) throws {
        let expected = try CacheControl([.extension(CacheControl.Extension(name: name, argument: argument))])

        let actual = try CacheControl(fieldValue)

        #expect(actual == expected)
        #expect(actual.fieldValue == fieldValue)
    }

    @Test("A defined directive missing the argument its definition requires is kept as an extension", arguments: ["max-age", "min-fresh", "S-MAXAGE"])
    func missingArgument(name: String) throws {
        let expected = try CacheControl([.extension(CacheControl.Extension(name: name))])

        let actual = try CacheControl(name)

        #expect(actual == expected)
        #expect(actual.fieldValue == name)
    }

    @Test("Unknown directives, with no argument or one in either form, survive a round trip as written")
    func unknownDirectivesRoundTrip() throws {
        let fieldValue: String = #"community="UCI", immutable, stale-while-revalidate=60, X-Flag, note="a \"b\" \\ c", empty="""#
        let expected = try CacheControl([
            .extension(CacheControl.Extension(name: "community", argument: "UCI")),
            .extension(CacheControl.Extension(name: "immutable")),
            .extension(CacheControl.Extension(name: "stale-while-revalidate", argument: "60")),
            .extension(CacheControl.Extension(name: "X-Flag")),
            .extension(CacheControl.Extension(name: "note", argument: #"a "b" \ c"#)),
            .extension(CacheControl.Extension(name: "empty", argument: "")),
        ])

        let actual = try CacheControl(fieldValue)
        let reparsed = try CacheControl(actual.fieldValue)

        #expect(actual == expected)
        #expect(actual.fieldValue == fieldValue)
        #expect(reparsed == actual)
        #expect(reparsed.fieldValue == fieldValue)
    }

    @Test("A quoted extension argument that is a token stays quoted, and a token one stays a token")
    func extensionKeepsForm() throws {
        let quoted: String = #"community="UCI""#
        let token: String = "community=UCI"

        let actualQuoted = try CacheControl(quoted)
        let actualToken = try CacheControl(token)

        #expect(actualQuoted.fieldValue == quoted)
        #expect(actualToken.fieldValue == token)
        #expect(actualQuoted == actualToken)
        #expect(actualQuoted.hashValue == actualToken.hashValue)
    }

    @Test("A directive given more than once is kept every time, in order")
    func duplicatesKept() throws {
        let expected: [CacheControl.Directive] = [.maxAge(5), .noStore, .maxAge(10), .noStore]

        let actual = try CacheControl("max-age=5, no-store, max-age=10, no-store")

        #expect(actual.directives == expected)
    }

    @Test("Optional whitespace around each directive and empty list elements are skipped")
    func whitespaceAndEmptyElements() throws {
        let expected: [CacheControl.Directive] = [.maxAge(5), .noStore]

        let actual = try CacheControl(" , max-age=5 ,, ,\tno-store , ")

        #expect(actual.directives == expected)
    }

    @Test("A value with no directives is the empty list", arguments: ["", " ", ",", " , ,\t,"])
    func emptyList(fieldValue: String) throws {
        let expected: [CacheControl.Directive] = []

        let actual = try CacheControl(fieldValue)

        #expect(actual.directives == expected)
    }

    @Test("Empty list elements between, before and after directives are skipped", arguments: [
        ("x-a,,x-b", ["x-a", "x-b"]),
        (",x-a", ["x-a"]),
        ("x-a,", ["x-a"]),
        (", ,", []),
        ("x-a , ,\t, x-b", ["x-a", "x-b"]),
        (",,,x-a,,,x-b,,,", ["x-a", "x-b"]),
    ])
    func emptyElements(fieldValue: String, names: [String]) throws {
        let expected: [CacheControl.Directive] = try names.map { .extension(try CacheControl.Extension(name: $0)) }

        let actual = try CacheControl(fieldValue)

        #expect(actual.directives == expected)
    }

    @Test("Two directives with only whitespace between them are malformed, wherever empty elements sit", arguments: ["x-a x-b", ",x-a x-b", "x-a,, x-b x-c"])
    func missingComma(fieldValue: String) {
        #expect(throws: MalformedCacheControl()) { try CacheControl(fieldValue) }
    }

    @Test("A Cache-Control field on two lines reads as one list")
    func twoLines() throws {
        var fields = HTTPFields()
        fields.append(HTTPField(name: .cacheControl, value: "max-age=5"))
        fields.append(HTTPField(name: .cacheControl, value: "no-store"))
        let expected: [CacheControl.Directive] = [.maxAge(5), .noStore]

        let actual = try #require(try fields.value(CacheControl.self))

        #expect(actual.directives == expected)
    }

    @Test("A value that breaks the list grammar throws MalformedCacheControl", arguments: [
        "max-age = 5", "max-age =5", "max-age= 5", "max-age=", "=5", "max-age=5 no-store", "no-store;", "no-store public",
        "\"quoted\"", "community=\"UCI", "a=\"b\\", "a=\"\u{01}\"", "a=\"b\\\u{01}\"", "max-age=5\"", "é", "a=b=c", "a=é",
        "a=\"b\"c", "max-age=5;", "a\u{7F}", "a=(b)", "a=b c",
    ])
    func malformed(fieldValue: String) {
        #expect(throws: MalformedCacheControl()) { try CacheControl(fieldValue) }
    }

    // MARK: Serialization

    @Test("Each directive serializes in lowercase, delta-seconds as a token, field names quoted, joined by a comma and a space")
    func serializesEveryDirective() throws {
        let setCookie = try #require(HTTPField.Name("Set-Cookie"))
        let example = try #require(HTTPField.Name("x-example"))
        let sut = try CacheControl([
            .maxAge(60), .maxStale(nil), .maxStale(10), .minFresh(20), .noCache(), .noCache(fieldNames: [setCookie]),
            .noStore, .noTransform, .onlyIfCached, .mustRevalidate, .mustUnderstand, .private(),
            .private(fieldNames: [setCookie, example]), .proxyRevalidate, .public, .sMaxAge(30),
            .extension(CacheControl.Extension(name: "community", argument: "UCI")),
        ])
        let expected: String = #"max-age=60, max-stale, max-stale=10, min-fresh=20, no-cache, no-cache="Set-Cookie", no-store, no-transform, only-if-cached, must-revalidate, must-understand, private, private="Set-Cookie, x-example", proxy-revalidate, public, s-maxage=30, community=UCI"#

        let actual = sut.fieldValue

        #expect(actual == expected)
        #expect(try CacheControl(actual) == sut)
    }

    @Test("No directives serialize as an empty value")
    func serializesEmpty() {
        let expected: String = ""

        let actual = CacheControl([]).fieldValue

        #expect(actual == expected)
    }

    @Test("Delta-seconds past 2^31 built here is sent as it is")
    func largeDeltaSecondsSent() {
        let expected: String = "max-age=5000000000"

        let actual = CacheControl([.maxAge(5_000_000_000)]).fieldValue

        #expect(actual == expected)
    }

    @Test("A built extension sends its argument as a token when it is one, and quoted otherwise, escaping only \" and \\", arguments: [
        ("UCI", "community=UCI"),
        ("a b", #"community="a b""#),
        ("", #"community="""#),
        (#"a"b\c"#, #"community="a\"b\\c""#),
        ("é\t;", "community=\"é\t;\""),
    ])
    func builtExtensionForm(argument: String, expected: String) throws {
        let sut = try CacheControl([.extension(CacheControl.Extension(name: "community", argument: argument))])

        let actual = sut.fieldValue

        #expect(actual == expected)
        #expect(try CacheControl(actual) == sut)
    }

    // MARK: Building extensions

    @Test("An extension name that is not a token throws MalformedCacheControl", arguments: ["", "a b", "a=b", "a,b", "é", "\"a\""])
    func extensionNonTokenName(name: String) {
        #expect(throws: MalformedCacheControl()) { try CacheControl.Extension(name: name) }
    }

    @Test("An extension argument with a control character a quoted-string can't carry throws MalformedCacheControl", arguments: ["\u{00}", "a\nb", "\u{1F}", "\u{7F}"])
    func extensionControlArgument(argument: String) {
        #expect(throws: MalformedCacheControl()) { try CacheControl.Extension(name: "community", argument: argument) }
    }

    @Test("An extension that is a directive with a case throws MalformedCacheControl", arguments: [
        ("max-age", "5"), ("MAX-AGE", "007"), ("max-stale", nil), ("no-store", nil), ("Public", nil), ("no-cache", "a, b"), ("private", ""),
        ("s-maxage", "99999999999"),
    ] as [(String, String?)])
    func extensionThatIsDefined(name: String, argument: String?) {
        #expect(throws: MalformedCacheControl()) { try CacheControl.Extension(name: name, argument: argument) }
    }

    @Test("An extension may hold a defined name with an argument its definition doesn't allow")
    func extensionWithInvalidArgument() throws {
        let expectedName: String = "max-age"
        let expectedArgument: String = "soon"

        let actual = try CacheControl.Extension(name: "max-age", argument: "soon")

        #expect(actual.name == expectedName)
        #expect(actual.argument == expectedArgument)
    }

    // MARK: Equality

    @Test("Extension names compare case-insensitively and arguments exactly")
    func extensionEquality() throws {
        let lower = try CacheControl.Extension(name: "community", argument: "UCI")
        let upper = try CacheControl.Extension(name: "COMMUNITY", argument: "UCI")
        let otherArgument = try CacheControl.Extension(name: "community", argument: "uci")
        let noArgument = try CacheControl.Extension(name: "community")
        let emptyArgument = try CacheControl.Extension(name: "community", argument: "")

        #expect(lower == upper)
        #expect(lower.hashValue == upper.hashValue)
        #expect(lower != otherArgument)
        #expect(noArgument != emptyArgument)
    }

    @Test("Directive order matters to equality")
    func orderMatters() throws {
        let first = try CacheControl("max-age=5, no-store")
        let second = try CacheControl("no-store, max-age=5")

        #expect(first != second)
    }

    // MARK: max-age

    @Test("maxAge is the first max-age directive's seconds")
    func maxAgeFirst() throws {
        let expected: UInt64 = 10

        let actual = try CacheControl("max-age=soon, no-store, max-age=10, max-age=20").maxAge

        #expect(actual == expected)
    }

    @Test("maxAge is nil without a max-age directive, or with only an invalid one", arguments: ["", "no-store, s-maxage=5", "max-age=soon", "max-age"])
    func maxAgeAbsent(fieldValue: String) throws {
        let actual = try CacheControl(fieldValue).maxAge

        #expect(actual == nil)
    }

    // MARK: Through the client

    @Test("Cache-Control read from a stubbed response, set on a request in a modifier, is sent as its field value")
    func roundTripThroughClient() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/cached")
            let received: String = #"Max-Age=60 ,  must-revalidate, private="Set-Cookie", community="UCI""#
            let expectedFieldValue: String = #"max-age=60, must-revalidate, private="Set-Cookie", community="UCI""#
            let session = URLSession.stubbed(
                NetworkStub(url, respond: StubbedResponse(headerFields: [.cacheControl: received])),
                NetworkStub(url, method: .put, respond: StubbedResponse())
            )
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))
            let expected = try CacheControl(received)
            let expectedMaxAge: UInt64 = 60

            let response = try await sut.get(url).execute().response
            let actual = try #require(try response.headerFields.value(CacheControl.self))
            _ = try await sut.put(url, body: Data("{}".utf8)) {
                var request = $0
                request.headerFields.setValue(actual)
                return request
            }
            .execute()
            let sent = try #require(session.receivedRequests.last)

            #expect(actual == expected)
            #expect(actual.maxAge == expectedMaxAge)
            #expect(sent.headerFields[.cacheControl] == expectedFieldValue)
            #expect(try sent.headerFields.value(CacheControl.self) == expected)
        }
    }

    @Test("A request directive set in a modifier is sent")
    func requestDirectiveSent() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/fresh")
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse()))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))
            let expected: String = "no-cache, max-stale=30"

            _ = try await sut.get(url) {
                var request = $0
                request.headerFields.setValue(CacheControl([.noCache(), .maxStale(30)]))
                return request
            }
            .execute()
            let actual = try #require(session.receivedRequests.last).headerFields[.cacheControl]

            #expect(actual == expected)
        }
    }

    @Test("A response without Cache-Control gives nil")
    func absentCacheControl() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/empty")
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse()))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            let response = try await sut.get(url).execute().response
            let actual = try response.headerFields.value(CacheControl.self)

            #expect(actual == nil)
        }
    }

    @Test("A response with a malformed Cache-Control throws MalformedCacheControl when it is read")
    func malformedCacheControl() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/bad")
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(headerFields: [.cacheControl: "max-age = 5"])))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            let response = try await sut.get(url).execute().response
            func read() throws -> CacheControl? { try response.headerFields.value(CacheControl.self) }

            #expect(throws: MalformedCacheControl()) { try read() }
        }
    }
}
