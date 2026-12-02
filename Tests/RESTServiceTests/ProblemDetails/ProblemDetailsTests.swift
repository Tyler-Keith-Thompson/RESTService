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

@Suite("ProblemDetails", .timeLimit(.minutes(1)))
struct ProblemDetailsTests {
    // MARK: From the client

    @Test("A 403's problem+json body reads into every standard member, from the thrown HTTPClientError")
    func clientErrorCarriesProblemDetails() async throws {
        try await withTestContainer {
            let url = #URL("https://store.example.com/purchase")
            let body = Data("""
            {
             "type": "https://example.com/probs/out-of-credit",
             "title": "You do not have enough credit.",
             "status": 403,
             "detail": "Your current balance is 30, but that costs 50.",
             "instance": "/account/12345/msgs/abc",
             "balance": 30,
             "accounts": ["/account/12345", "/account/67890"]
            }
            """.utf8)
            let stubbed = StubbedResponse(status: .forbidden, headerFields: [.contentType: "application/problem+json"], body: body)
            let session = URLSession.stubbed(NetworkStub(url, method: .post, respond: stubbed))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))
            let expectedType = #URL("https://example.com/probs/out-of-credit")
            let expectedInstance = #URL("https://store.example.com/account/12345/msgs/abc")
            let expectedStatus: HTTPResponse.Status = .forbidden

            func post() async throws {
                _ = try await sut.post(url, body: Data("{}".utf8)).execute()
            }
            let error = await #expect(throws: HTTPClientError.forbidden) { try await post() }

            let actual = try #require(try error?.problemDetails())
            #expect(actual.type == expectedType)
            #expect(actual.title == "You do not have enough credit.")
            #expect(actual.status == expectedStatus)
            #expect(actual.detail == "Your current balance is 30, but that costs 50.")
            #expect(actual.instance == expectedInstance)
        }
    }

    @Test("A 503's problem+json body reads from the thrown HTTPServerError")
    func serverErrorCarriesProblemDetails() async throws {
        try await withTestContainer {
            let url = #URL("https://api.example.com/reports")
            let body = Data(#"{"title":"Service Unavailable","status":503}"#.utf8)
            let stubbed = StubbedResponse(status: .serviceUnavailable, headerFields: [.contentType: "application/problem+json"], body: body)
            let session = URLSession.stubbed(NetworkStub(url, respond: stubbed))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))
            let expectedType = #URL("about:blank")
            let expectedStatus: HTTPResponse.Status = .serviceUnavailable

            func get() async throws {
                _ = try await sut.get(url).execute()
            }
            let error = await #expect(throws: HTTPServerError.serviceUnavailable) { try await get() }

            let actual = try #require(try error?.problemDetails())
            #expect(actual.type == expectedType)
            #expect(actual.title == "Service Unavailable")
            #expect(actual.status == expectedStatus)
        }
    }

    @Test("A 404 with an HTML body reads as no problem details, from the thrown HTTPClientError")
    func clientErrorWithoutProblemDetails() async throws {
        try await withTestContainer {
            let url = #URL("https://api.example.com/missing")
            let stubbed = StubbedResponse(status: .notFound, headerFields: [.contentType: "text/html"], body: Data("<h1>Not Found</h1>".utf8))
            let session = URLSession.stubbed(NetworkStub(url, respond: stubbed))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))

            func get() async throws {
                _ = try await sut.get(url).execute()
            }
            let error = await #expect(throws: HTTPClientError.notFound) { try await get() }

            let actual = try error?.problemDetails()
            #expect(actual == nil)
        }
    }

    @Test("A 422's problem+json body that isn't JSON throws MalformedProblemDetails, from the thrown HTTPClientError")
    func clientErrorWithMalformedProblemDetails() async throws {
        try await withTestContainer {
            let url = #URL("https://api.example.com/details")
            let stubbed = StubbedResponse(status: .unprocessableContent, headerFields: [.contentType: "application/problem+json"], body: Data("oops".utf8))
            let session = URLSession.stubbed(NetworkStub(url, method: .post, respond: stubbed))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))

            func post() async throws {
                _ = try await sut.post(url, body: Data("{}".utf8)).execute()
            }
            let error = try #require(await #expect(throws: HTTPClientError.unprocessableContent) { try await post() })

            #expect(throws: MalformedProblemDetails()) { try error.problemDetails() }
        }
    }

    @Test("A constant error carries no response, so it reads as no problem details")
    func constantHasNone() throws {
        let sut = HTTPClientError.notFound

        let actual = try sut.problemDetails()

        #expect(actual == nil)
    }

    // MARK: Standard members

    @Test("An absolute type is read as it is")
    func absoluteType() throws {
        let url = #URL("https://api.example.org/widget/456")
        let response = HTTPResponse(status: .forbidden, headerFields: [.contentType: "application/problem+json"])
        let data = Data(#"{"type":"https://example.com/probs/out-of-credit"}"#.utf8)
        let expected = #URL("https://example.com/probs/out-of-credit")

        let actual = try #require(try ProblemDetails(data: data, response: response, context: url))

        #expect(actual.type == expected)
    }

    @Test("RFC 9457 §3.1.1's tag URI is read as a type")
    func tagURIType() throws {
        let url = #URL("https://api.example.org/widget/456")
        let response = HTTPResponse(status: .forbidden, headerFields: [.contentType: "application/problem+json"])
        let data = Data(#"{"type":"tag:example@example.org,2021-09-17:OutOfLuck"}"#.utf8)
        let expected = "tag:example@example.org,2021-09-17:OutOfLuck"

        let actual = try #require(try ProblemDetails(data: data, response: response, context: url))

        #expect(actual.type.absoluteString == expected)
    }

    @Test("A relative type resolves against the URL given, as RFC 9457 §3.1.1's example says", arguments: [
        ("https://api.example.org/foo/bar/123", "example-problem", "https://api.example.org/foo/bar/example-problem"),
        ("https://api.example.org/widget/456", "example-problem", "https://api.example.org/widget/example-problem"),
        ("https://api.example.org/widget/456", "/types/123", "https://api.example.org/types/123"),
    ])
    func relativeType(base: String, reference: String, expectedURL: String) throws {
        let url = try #require(URL(string: base))
        let response = HTTPResponse(status: .badRequest, headerFields: [.contentType: "application/problem+json"])
        let data = Data(#"{"type":"\#(reference)"}"#.utf8)
        let expected = try #require(URL(string: expectedURL))

        let actual = try #require(try ProblemDetails(data: data, response: response, context: url))

        #expect(actual.type == expected)
    }

    @Test("A relative instance resolves against the URL given, as RFC 9457 §3.1.5's example says", arguments: [
        ("https://api.example.org/foo/bar/123", "example-instance", "https://api.example.org/foo/bar/example-instance"),
        ("https://api.example.org/widget/456", "example-instance", "https://api.example.org/widget/example-instance"),
        ("https://api.example.org/widget/456", "/instances/123", "https://api.example.org/instances/123"),
        ("https://api.example.org/widget/456", "https://other.example/i/1", "https://other.example/i/1"),
    ])
    func relativeInstance(base: String, reference: String, expectedURL: String) throws {
        let url = try #require(URL(string: base))
        let response = HTTPResponse(status: .badRequest, headerFields: [.contentType: "application/problem+json"])
        let data = Data(#"{"instance":"\#(reference)"}"#.utf8)
        let expected = try #require(URL(string: expectedURL))

        let actual = try #require(try ProblemDetails(data: data, response: response, context: url))

        #expect(actual.instance == expected)
    }

    @Test("A problem without a type has the type about:blank, as does one that names it")
    func absentTypeIsAboutBlank() throws {
        let url = #URL("https://api.example.com/x")
        let response = HTTPResponse(status: .notFound, headerFields: [.contentType: "application/problem+json"])
        let absent = Data(#"{"title":"Not Found"}"#.utf8)
        let named = Data(#"{"type":"about:blank","title":"Not Found"}"#.utf8)
        let expected = #URL("about:blank")

        let actualAbsent = try #require(try ProblemDetails(data: absent, response: response, context: url))
        let actualNamed = try #require(try ProblemDetails(data: named, response: response, context: url))

        #expect(actualAbsent.type == expected)
        #expect(actualNamed.type == expected)
    }

    @Test("An empty object has the type about:blank and no other member")
    func emptyObject() throws {
        let url = #URL("https://api.example.com/x")
        let response = HTTPResponse(status: .badRequest, headerFields: [.contentType: "application/problem+json"])
        let data = Data("{}".utf8)
        let expected = #URL("about:blank")

        let actual = try #require(try ProblemDetails(data: data, response: response, context: url))

        #expect(actual.type == expected)
        #expect(actual.title == nil)
        #expect(actual.status == nil)
        #expect(actual.detail == nil)
        #expect(actual.instance == nil)
    }

    @Test("A status that is a whole JSON number from 100 through 599 is read, however it is written", arguments: [
        ("100", 100), ("404", 404), ("599", 599), ("404.0", 404), ("4.04e2", 404),
        // RFC 8259 §6: exp = e [ minus / plus ] 1*DIGIT, e = %x65 / %x45.
        ("4.04E2", 404), ("4.04e+2", 404), ("4.04E+2", 404), ("40400e-2", 404), ("4040E-1", 404),
    ])
    func statusRead(json: String, expectedCode: Int) throws {
        let url = #URL("https://api.example.com/x")
        let response = HTTPResponse(status: .notFound, headerFields: [.contentType: "application/problem+json"])
        let data = Data(#"{"status":\#(json)}"#.utf8)
        let expected = HTTPResponse.Status(code: expectedCode)

        let actual = try #require(try ProblemDetails(data: data, response: response, context: url))

        #expect(actual.status == expected)
        #expect(actual.status?.code == expectedCode)
    }

    @Test("A status outside 100 through 599, or not a whole number, is ignored", arguments: ["99", "600", "0", "-404", "404.5", "1e400", "99999999999999999999"])
    func statusIgnored(json: String) throws {
        let url = #URL("https://api.example.com/x")
        let response = HTTPResponse(status: .notFound, headerFields: [.contentType: "application/problem+json"])
        let data = Data(#"{"status":\#(json),"title":"kept"}"#.utf8)

        let actual = try #require(try ProblemDetails(data: data, response: response, context: url))

        #expect(actual.status == nil)
        #expect(actual.title == "kept")
    }

    @Test("A status that disagrees with the response's is read as the body gives it")
    func statusMayDisagree() throws {
        let url = #URL("https://api.example.com/x")
        let response = HTTPResponse(status: .badGateway, headerFields: [.contentType: "application/problem+json"])
        let data = Data(#"{"status":404}"#.utf8)
        let expected: HTTPResponse.Status = .notFound

        let actual = try #require(try ProblemDetails(data: data, response: response, context: url))

        #expect(actual.status == expected)
    }

    // MARK: Members of the wrong type (RFC 9457 §3.1)

    @Test("A member whose JSON value has the wrong type is ignored, the rest read", arguments: [
        #"{"status":"404","title":"kept"}"#, #"{"status":true,"title":"kept"}"#, #"{"status":null,"title":"kept"}"#,
        #"{"status":[404],"title":"kept"}"#, #"{"status":{"code":404},"title":"kept"}"#,
    ])
    func wrongTypedStatus(json: String) throws {
        let url = #URL("https://api.example.com/x")
        let response = HTTPResponse(status: .notFound, headerFields: [.contentType: "application/problem+json"])

        let actual = try #require(try ProblemDetails(data: Data(json.utf8), response: response, context: url))

        #expect(actual.status == nil)
        #expect(actual.title == "kept")
    }

    @Test("A title, detail or instance that isn't a string is ignored", arguments: ["5", "true", "null", "[]", "{}", "1.5"])
    func wrongTypedStrings(json: String) throws {
        let url = #URL("https://api.example.com/x")
        let response = HTTPResponse(status: .badRequest, headerFields: [.contentType: "application/problem+json"])
        let data = Data(#"{"title":\#(json),"detail":\#(json),"instance":\#(json),"status":400}"#.utf8)
        let expectedStatus: HTTPResponse.Status = .badRequest

        let actual = try #require(try ProblemDetails(data: data, response: response, context: url))

        #expect(actual.title == nil)
        #expect(actual.detail == nil)
        #expect(actual.instance == nil)
        #expect(actual.status == expectedStatus)
    }

    @Test("A type that isn't a string gives about:blank", arguments: ["5", "true", "null", "[]", #"{"href":"https://example.com/p"}"#])
    func wrongTypedType(json: String) throws {
        let url = #URL("https://api.example.com/x")
        let response = HTTPResponse(status: .badRequest, headerFields: [.contentType: "application/problem+json"])
        let data = Data(#"{"type":\#(json)}"#.utf8)
        let expected = #URL("about:blank")

        let actual = try #require(try ProblemDetails(data: data, response: response, context: url))

        #expect(actual.type == expected)
    }

    @Test("A type or instance string that isn't a URI-reference, or gives an https URL a userinfo, is ignored", arguments: [
        "a b", "http://[x]/", ":x", "%zz", "https://bank.example@evil.example/", "é",
    ])
    func notAURIReference(reference: String) throws {
        let url = #URL("https://api.example.com/x")
        let response = HTTPResponse(status: .badRequest, headerFields: [.contentType: "application/problem+json"])
        let data = Data(#"{"type":"\#(reference)","instance":"\#(reference)","title":"kept"}"#.utf8)
        let expected = #URL("about:blank")

        let actual = try #require(try ProblemDetails(data: data, response: response, context: url))

        #expect(actual.type == expected)
        #expect(actual.instance == nil)
        #expect(actual.title == "kept")
    }

    @Test("A name given twice is read from its first member")
    func duplicateNames() throws {
        let url = #URL("https://api.example.com/x")
        let response = HTTPResponse(status: .badRequest, headerFields: [.contentType: "application/problem+json"])
        let data = Data(#"{"title":"first","title":"second","status":"400","status":401}"#.utf8)

        let actual = try #require(try ProblemDetails(data: data, response: response, context: url))

        #expect(actual.title == "first")
        #expect(actual.status == nil)
    }

    // RFC 8259 §7: char = unescaped / escape ( %x22 / %x5C / %x2F / %x62 / %x66 / %x6E / %x72 /
    // %x74 / %x75 4HEXDIG ), and a character outside the Basic Multilingual Plane is "a 12-character
    // sequence, encoding the UTF-16 surrogate pair".
    @Test("Every RFC 8259 §7 escape decodes, \\u in either case and a surrogate pair included")
    func escapedStrings() throws {
        let url = #URL("https://api.example.com/x")
        let response = HTTPResponse(status: .badRequest, headerFields: [.contentType: "application/problem+json"])
        let data = Data(#"{"title":"\"Café\" 😀\n","detail":"a\/b\\c\b\f\r\tA"}"#.utf8)
        let expectedTitle: String = "\"Café\" 😀\n"
        let expectedDetail: String = "a/b\\c\u{08}\u{0C}\r\tA"

        let actual = try #require(try ProblemDetails(data: data, response: response, context: url))

        #expect(actual.title == expectedTitle)
        #expect(actual.detail == expectedDetail)
    }

    @Test("Unescaped UTF-8 beyond ASCII decodes as written")
    func unescapedNonASCII() throws {
        let url = #URL("https://api.example.com/x")
        let response = HTTPResponse(status: .badRequest, headerFields: [.contentType: "application/problem+json"])
        let data = Data(#"{"title":"Café 😀"}"#.utf8)
        let expected: String = "Café 😀"

        let actual = try #require(try ProblemDetails(data: data, response: response, context: url))

        #expect(actual.title == expected)
    }

    // RFC 8259 §8.1: "implementations that parse JSON texts MAY ignore the presence of a byte order
    // mark rather than treating it as an error." Foundation's decoder ignores one on macOS and Linux.
    @Test("A body led by a UTF-8 byte order mark decodes as the body without it (RFC 8259 §8.1)")
    func byteOrderMarkIsIgnored() throws {
        let url = #URL("https://api.example.com/x")
        let response = HTTPResponse(status: .badRequest, headerFields: [.contentType: "application/problem+json"])
        let data = Data([0xEF, 0xBB, 0xBF]) + Data(#"{"title":"Out of credit","status":400}"#.utf8)
        let expectedTitle: String = "Out of credit"
        let expectedStatus = HTTPResponse.Status.badRequest

        let actual = try #require(try ProblemDetails(data: data, response: response, context: url))

        #expect(actual.title == expectedTitle)
        #expect(actual.status == expectedStatus)
    }

    // MARK: Content-Type

    @Test("A Content-Type other than application/problem+json, a malformed one or none gives nil", arguments: [
        "application/json", "text/html", "application/problem+xml", "application/problem", "text/problem+json", "application/problem+json/x", "",
    ])
    func otherMediaTypes(contentType: String) throws {
        let url = #URL("https://api.example.com/x")
        let response = HTTPResponse(status: .badRequest, headerFields: [.contentType: contentType])
        let data = Data(#"{"title":"Bad Request"}"#.utf8)

        let actual = try ProblemDetails(data: data, response: response, context: url)

        #expect(actual == nil)
    }

    @Test("A response with no Content-Type gives nil, even with a problem details body")
    func noContentType() throws {
        let url = #URL("https://api.example.com/x")
        let response = HTTPResponse(status: .badRequest)
        let data = Data(#"{"title":"Bad Request"}"#.utf8)

        let actual = try ProblemDetails(data: data, response: response, context: url)

        #expect(actual == nil)
    }

    @Test("application/problem+json is read in any case and with parameters", arguments: [
        "application/problem+json; charset=utf-8", "APPLICATION/PROBLEM+JSON", "Application/Problem+Json;charset=\"UTF-8\"", "application/problem+json ;a=b",
    ])
    func mediaTypeSpellings(contentType: String) throws {
        let url = #URL("https://api.example.com/x")
        let response = HTTPResponse(status: .badRequest, headerFields: [.contentType: contentType])
        let data = Data(#"{"title":"Bad Request"}"#.utf8)

        let actual = try ProblemDetails(data: data, response: response, context: url)

        #expect(actual?.title == "Bad Request")
    }

    // MARK: Malformed bodies

    @Test("A problem+json body that isn't a JSON object throws MalformedProblemDetails", arguments: [
        "", "not json", "[]", #"[{"title":"x"}]"#, #""title""#, "404", "null", "true", "{", #"{"title":"x"} {}"#, #"{"title":tru}"#,
    ])
    func notAnObject(body: String) throws {
        let url = #URL("https://api.example.com/x")
        let response = HTTPResponse(status: .badRequest, headerFields: [.contentType: "application/problem+json"])

        #expect(throws: MalformedProblemDetails()) { try ProblemDetails(data: Data(body.utf8), response: response, context: url) }
    }

    @Test("A body that isn't JSON under another Content-Type gives nil rather than throwing")
    func malformedBodyOtherMediaType() throws {
        let url = #URL("https://api.example.com/x")
        let response = HTTPResponse(status: .badRequest, headerFields: [.contentType: "text/plain"])

        let actual = try ProblemDetails(data: Data("not json".utf8), response: response, context: url)

        #expect(actual == nil)
    }

    // MARK: Equality

    @Test("Problems read from the same body are equal, with equal hashes; ones whose extensions differ are not")
    func equality() throws {
        let url = #URL("https://api.example.com/x")
        let response = HTTPResponse(status: .forbidden, headerFields: [.contentType: "application/problem+json"])
        let first = try #require(try ProblemDetails(data: Data(#"{"title":"t","balance":30}"#.utf8), response: response, context: url))
        let same = try #require(try ProblemDetails(data: Data(#"{"title":"t","balance":30}"#.utf8), response: response, context: url))
        let other = try #require(try ProblemDetails(data: Data(#"{"title":"t","balance":40}"#.utf8), response: response, context: url))

        #expect(first == same)
        #expect(first.hashValue == same.hashValue)
        #expect(first != other)
    }
}
