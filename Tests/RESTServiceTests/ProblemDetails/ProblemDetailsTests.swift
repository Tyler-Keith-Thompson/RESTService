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

@Suite("ProblemDetails", .timeLimit(.minutes(1)))
struct ProblemDetailsTests {
    // MARK: From the client

    @Test("A 403's problem+json body reads into every standard member, from the thrown HTTPClientError")
    func clientErrorCarriesProblemDetails() async throws {
        try await withTestContainer {
            let url = try #require(URL(string: "https://store.example.com/purchase"))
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
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))
            let expectedType = try #require(URL(string: "https://example.com/probs/out-of-credit"))
            let expectedInstance = try #require(URL(string: "https://store.example.com/account/12345/msgs/abc"))
            let expectedStatus: HTTPResponse.Status = .forbidden

            func post() async throws {
                _ = try await sut.post(url, body: Data("{}".utf8)).execute()
            }
            let error = await #expect(throws: HTTPClientError.forbidden) { try await post() }

            let actual = try #require(try error?.problemDetails(context: url))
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
            let url = try #require(URL(string: "https://api.example.com/reports"))
            let body = Data(#"{"title":"Service Unavailable","status":503}"#.utf8)
            let stubbed = StubbedResponse(status: .serviceUnavailable, headerFields: [.contentType: "application/problem+json"], body: body)
            let session = URLSession.stubbed(NetworkStub(url, respond: stubbed))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))
            let expectedType = try #require(URL(string: "about:blank"))
            let expectedStatus: HTTPResponse.Status = .serviceUnavailable

            func get() async throws {
                _ = try await sut.get(url).execute()
            }
            let error = await #expect(throws: HTTPServerError.serviceUnavailable) { try await get() }

            let actual = try #require(try error?.problemDetails(context: url))
            #expect(actual.type == expectedType)
            #expect(actual.title == "Service Unavailable")
            #expect(actual.status == expectedStatus)
        }
    }

    @Test("A 404 with an HTML body reads as no problem details, from the thrown HTTPClientError")
    func clientErrorWithoutProblemDetails() async throws {
        try await withTestContainer {
            let url = try #require(URL(string: "https://api.example.com/missing"))
            let stubbed = StubbedResponse(status: .notFound, headerFields: [.contentType: "text/html"], body: Data("<h1>Not Found</h1>".utf8))
            let session = URLSession.stubbed(NetworkStub(url, respond: stubbed))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))

            func get() async throws {
                _ = try await sut.get(url).execute()
            }
            let error = await #expect(throws: HTTPClientError.notFound) { try await get() }

            let actual = try error?.problemDetails(context: url)
            #expect(actual == nil)
        }
    }

    @Test("A 422's problem+json body that isn't JSON throws MalformedProblemDetails, from the thrown HTTPClientError")
    func clientErrorWithMalformedProblemDetails() async throws {
        try await withTestContainer {
            let url = try #require(URL(string: "https://api.example.com/details"))
            let stubbed = StubbedResponse(status: .unprocessableContent, headerFields: [.contentType: "application/problem+json"], body: Data("oops".utf8))
            let session = URLSession.stubbed(NetworkStub(url, method: .post, respond: stubbed))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))

            func post() async throws {
                _ = try await sut.post(url, body: Data("{}".utf8)).execute()
            }
            let error = try #require(await #expect(throws: HTTPClientError.unprocessableContent) { try await post() })

            #expect(throws: MalformedProblemDetails()) { try error.problemDetails(context: url) }
        }
    }

    @Test("A constant error carries no response, so it reads as no problem details")
    func constantHasNone() throws {
        let url = try #require(URL(string: "https://api.example.com/x"))
        let sut = HTTPClientError.notFound

        let actual = try sut.problemDetails(context: url)

        #expect(actual == nil)
    }

    // MARK: Standard members

    @Test("An absolute type is read as it is")
    func absoluteType() throws {
        let url = try #require(URL(string: "https://api.example.org/widget/456"))
        let response = HTTPResponse(status: .forbidden, headerFields: [.contentType: "application/problem+json"])
        let data = Data(#"{"type":"https://example.com/probs/out-of-credit"}"#.utf8)
        let expected = try #require(URL(string: "https://example.com/probs/out-of-credit"))

        let actual = try #require(try ProblemDetails(data: data, response: response, context: url))

        #expect(actual.type == expected)
    }

    @Test("RFC 9457 §3.1.1's tag URI is read as a type")
    func tagURIType() throws {
        let url = try #require(URL(string: "https://api.example.org/widget/456"))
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
        let url = try #require(URL(string: "https://api.example.com/x"))
        let response = HTTPResponse(status: .notFound, headerFields: [.contentType: "application/problem+json"])
        let absent = Data(#"{"title":"Not Found"}"#.utf8)
        let named = Data(#"{"type":"about:blank","title":"Not Found"}"#.utf8)
        let expected = try #require(URL(string: "about:blank"))

        let actualAbsent = try #require(try ProblemDetails(data: absent, response: response, context: url))
        let actualNamed = try #require(try ProblemDetails(data: named, response: response, context: url))

        #expect(actualAbsent.type == expected)
        #expect(actualNamed.type == expected)
    }

    @Test("An empty object has the type about:blank and no other member")
    func emptyObject() throws {
        let url = try #require(URL(string: "https://api.example.com/x"))
        let response = HTTPResponse(status: .badRequest, headerFields: [.contentType: "application/problem+json"])
        let data = Data("{}".utf8)
        let expected = try #require(URL(string: "about:blank"))

        let actual = try #require(try ProblemDetails(data: data, response: response, context: url))

        #expect(actual.type == expected)
        #expect(actual.title == nil)
        #expect(actual.status == nil)
        #expect(actual.detail == nil)
        #expect(actual.instance == nil)
    }

    @Test("A status that is a whole JSON number from 100 through 599 is read, however it is written", arguments: [
        ("100", 100), ("404", 404), ("599", 599), ("404.0", 404), ("4.04e2", 404),
    ])
    func statusRead(json: String, expectedCode: Int) throws {
        let url = try #require(URL(string: "https://api.example.com/x"))
        let response = HTTPResponse(status: .notFound, headerFields: [.contentType: "application/problem+json"])
        let data = Data(#"{"status":\#(json)}"#.utf8)
        let expected = HTTPResponse.Status(code: expectedCode)

        let actual = try #require(try ProblemDetails(data: data, response: response, context: url))

        #expect(actual.status == expected)
        #expect(actual.status?.code == expectedCode)
    }

    @Test("A status outside 100 through 599, or not a whole number, is ignored", arguments: ["99", "600", "0", "-404", "404.5", "1e400", "99999999999999999999"])
    func statusIgnored(json: String) throws {
        let url = try #require(URL(string: "https://api.example.com/x"))
        let response = HTTPResponse(status: .notFound, headerFields: [.contentType: "application/problem+json"])
        let data = Data(#"{"status":\#(json),"title":"kept"}"#.utf8)

        let actual = try #require(try ProblemDetails(data: data, response: response, context: url))

        #expect(actual.status == nil)
        #expect(actual.title == "kept")
    }

    @Test("A status that disagrees with the response's is read as the body gives it")
    func statusMayDisagree() throws {
        let url = try #require(URL(string: "https://api.example.com/x"))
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
        let url = try #require(URL(string: "https://api.example.com/x"))
        let response = HTTPResponse(status: .notFound, headerFields: [.contentType: "application/problem+json"])

        let actual = try #require(try ProblemDetails(data: Data(json.utf8), response: response, context: url))

        #expect(actual.status == nil)
        #expect(actual.title == "kept")
    }

    @Test("A title, detail or instance that isn't a string is ignored", arguments: ["5", "true", "null", "[]", "{}", "1.5"])
    func wrongTypedStrings(json: String) throws {
        let url = try #require(URL(string: "https://api.example.com/x"))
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
        let url = try #require(URL(string: "https://api.example.com/x"))
        let response = HTTPResponse(status: .badRequest, headerFields: [.contentType: "application/problem+json"])
        let data = Data(#"{"type":\#(json)}"#.utf8)
        let expected = try #require(URL(string: "about:blank"))

        let actual = try #require(try ProblemDetails(data: data, response: response, context: url))

        #expect(actual.type == expected)
    }

    @Test("A type or instance string that isn't a URI-reference, or gives an https URL a userinfo, is ignored", arguments: [
        "a b", "http://[x]/", ":x", "%zz", "https://bank.example@evil.example/", "é",
    ])
    func notAURIReference(reference: String) throws {
        let url = try #require(URL(string: "https://api.example.com/x"))
        let response = HTTPResponse(status: .badRequest, headerFields: [.contentType: "application/problem+json"])
        let data = Data(#"{"type":"\#(reference)","instance":"\#(reference)","title":"kept"}"#.utf8)
        let expected = try #require(URL(string: "about:blank"))

        let actual = try #require(try ProblemDetails(data: data, response: response, context: url))

        #expect(actual.type == expected)
        #expect(actual.instance == nil)
        #expect(actual.title == "kept")
    }

    @Test("A name given twice is read from its first member")
    func duplicateNames() throws {
        let url = try #require(URL(string: "https://api.example.com/x"))
        let response = HTTPResponse(status: .badRequest, headerFields: [.contentType: "application/problem+json"])
        let data = Data(#"{"title":"first","title":"second","status":"400","status":401}"#.utf8)

        let actual = try #require(try ProblemDetails(data: data, response: response, context: url))

        #expect(actual.title == "first")
        #expect(actual.status == nil)
    }

    @Test("Escapes in strings decode, a surrogate pair included")
    func escapedStrings() throws {
        let url = try #require(URL(string: "https://api.example.com/x"))
        let response = HTTPResponse(status: .badRequest, headerFields: [.contentType: "application/problem+json"])
        let data = Data(#"{"title":"\"Café\" 😀\n","detail":"a\/b\\c"}"#.utf8)

        let actual = try #require(try ProblemDetails(data: data, response: response, context: url))

        #expect(actual.title == "\"Café\" 😀\n")
        #expect(actual.detail == #"a/b\c"#)
    }

    // MARK: Content-Type

    @Test("A Content-Type other than application/problem+json, a malformed one or none gives nil", arguments: [
        "application/json", "text/html", "application/problem+xml", "application/problem", "text/problem+json", "application/problem+json/x", "",
    ])
    func otherMediaTypes(contentType: String) throws {
        let url = try #require(URL(string: "https://api.example.com/x"))
        let response = HTTPResponse(status: .badRequest, headerFields: [.contentType: contentType])
        let data = Data(#"{"title":"Bad Request"}"#.utf8)

        let actual = try ProblemDetails(data: data, response: response, context: url)

        #expect(actual == nil)
    }

    @Test("A response with no Content-Type gives nil, even with a problem details body")
    func noContentType() throws {
        let url = try #require(URL(string: "https://api.example.com/x"))
        let response = HTTPResponse(status: .badRequest)
        let data = Data(#"{"title":"Bad Request"}"#.utf8)

        let actual = try ProblemDetails(data: data, response: response, context: url)

        #expect(actual == nil)
    }

    @Test("application/problem+json is read in any case and with parameters", arguments: [
        "application/problem+json; charset=utf-8", "APPLICATION/PROBLEM+JSON", "Application/Problem+Json;charset=\"UTF-8\"", "application/problem+json ;a=b",
    ])
    func mediaTypeSpellings(contentType: String) throws {
        let url = try #require(URL(string: "https://api.example.com/x"))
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
        let url = try #require(URL(string: "https://api.example.com/x"))
        let response = HTTPResponse(status: .badRequest, headerFields: [.contentType: "application/problem+json"])

        #expect(throws: MalformedProblemDetails()) { try ProblemDetails(data: Data(body.utf8), response: response, context: url) }
    }

    @Test("A body that isn't JSON under another Content-Type gives nil rather than throwing")
    func malformedBodyOtherMediaType() throws {
        let url = try #require(URL(string: "https://api.example.com/x"))
        let response = HTTPResponse(status: .badRequest, headerFields: [.contentType: "text/plain"])

        let actual = try ProblemDetails(data: Data("not json".utf8), response: response, context: url)

        #expect(actual == nil)
    }

    // MARK: Extension members (RFC 9457 §3.2)

    @Test("RFC 9457 §3's out-of-credit example decodes its balance and accounts into a caller's type")
    func outOfCreditExtensions() throws {
        struct OutOfCredit: Decodable, Equatable {
            let balance: Int
            let accounts: [String]
        }
        let url = try #require(URL(string: "https://store.example.com/purchase"))
        let response = HTTPResponse(status: .forbidden, headerFields: [.contentType: "application/problem+json", .contentLanguage: "en"])
        let data = Data("""
        {
         "type": "https://example.com/probs/out-of-credit",
         "title": "You do not have enough credit.",
         "detail": "Your current balance is 30, but that costs 50.",
         "instance": "/account/12345/msgs/abc",
         "balance": 30,
         "accounts": ["/account/12345",
                      "/account/67890"]
        }
        """.utf8)
        let expected = OutOfCredit(balance: 30, accounts: ["/account/12345", "/account/67890"])
        let sut = try #require(try ProblemDetails(data: data, response: response, context: url))

        let actual = try sut.extensions(as: OutOfCredit.self)

        #expect(actual == expected)
    }

    @Test("RFC 9457 §3's validation example decodes its errors into a caller's type")
    func validationErrorExtensions() throws {
        struct ValidationProblem: Decodable, Equatable {
            struct Failure: Decodable, Equatable {
                let detail: String
                let pointer: String
            }

            let errors: [Failure]
        }
        let url = try #require(URL(string: "https://account.example.com/details"))
        let response = HTTPResponse(status: .unprocessableContent, headerFields: [.contentType: "application/problem+json", .contentLanguage: "en"])
        let data = Data("""
        {
         "type": "https://example.net/validation-error",
         "title": "Your request is not valid.",
         "errors": [
                     {
                       "detail": "must be a positive integer",
                       "pointer": "#/age"
                     },
                     {
                       "detail": "must be 'green', 'red' or 'blue'",
                       "pointer": "#/profile/color"
                     }
                  ]
        }
        """.utf8)
        let expected = ValidationProblem(errors: [
            ValidationProblem.Failure(detail: "must be a positive integer", pointer: "#/age"),
            ValidationProblem.Failure(detail: "must be 'green', 'red' or 'blue'", pointer: "#/profile/color"),
        ])
        let expectedType = try #require(URL(string: "https://example.net/validation-error"))
        let sut = try #require(try ProblemDetails(data: data, response: response, context: url))

        let actual = try sut.extensions(as: ValidationProblem.self)

        #expect(actual == expected)
        #expect(sut.type == expectedType)
        #expect(sut.title == "Your request is not valid.")
        #expect(sut.detail == nil)
    }

    @Test("Extensions decode with the decoder given")
    func extensionsWithDecoder() throws {
        struct Retry: Decodable, Equatable {
            let retryAfterSeconds: Int
        }
        let url = try #require(URL(string: "https://api.example.com/x"))
        let response = HTTPResponse(status: .tooManyRequests, headerFields: [.contentType: "application/problem+json"])
        let data = Data(#"{"retry_after_seconds":5}"#.utf8)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let expected = Retry(retryAfterSeconds: 5)
        let sut = try #require(try ProblemDetails(data: data, response: response, context: url))

        let actual = try sut.extensions(as: Retry.self, decoder: decoder)

        #expect(actual == expected)
    }

    @Test("Extensions a caller's type requires but the problem lacks throw a DecodingError")
    func missingExtensionThrows() throws {
        struct OutOfCredit: Decodable {
            let balance: Int
        }
        let url = try #require(URL(string: "https://api.example.com/x"))
        let response = HTTPResponse(status: .forbidden, headerFields: [.contentType: "application/problem+json"])
        let sut = try #require(try ProblemDetails(data: Data(#"{"balance":"thirty"}"#.utf8), response: response, context: url))

        #expect(throws: DecodingError.self) { try sut.extensions(as: OutOfCredit.self) }
    }

    // MARK: Equality

    @Test("Problems read from the same body are equal, with equal hashes; ones whose extensions differ are not")
    func equality() throws {
        let url = try #require(URL(string: "https://api.example.com/x"))
        let response = HTTPResponse(status: .forbidden, headerFields: [.contentType: "application/problem+json"])
        let first = try #require(try ProblemDetails(data: Data(#"{"title":"t","balance":30}"#.utf8), response: response, context: url))
        let same = try #require(try ProblemDetails(data: Data(#"{"title":"t","balance":30}"#.utf8), response: response, context: url))
        let other = try #require(try ProblemDetails(data: Data(#"{"title":"t","balance":40}"#.utf8), response: response, context: url))

        #expect(first == same)
        #expect(first.hashValue == same.hashValue)
        #expect(first != other)
    }

    // MARK: The landing page's example

    @Test("The landing page's problem details example reads the out-of-credit extensions from the thrown error")
    func landingPageExample() async throws {
        struct OutOfCredit: Decodable {
            let balance: Int
        }
        enum PurchaseFailure: Error, Equatable {
            case outOfCredit(balance: Int)
        }
        try await withTestContainer {
            let url = try #require(URL(string: "https://store.example.com/purchase"))
            let payload = Data(#"{"item":123456,"quantity":2}"#.utf8)
            let body = Data(#"{"type":"https://example.com/probs/out-of-credit","title":"You do not have enough credit.","balance":30}"#.utf8)
            let stubbed = StubbedResponse(status: .forbidden, headerFields: [.contentType: "application/problem+json"], body: body)
            let session = URLSession.stubbed(NetworkStub(url, method: .post, respond: stubbed))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let client = Container.RESTService(RESTServiceConfiguration(session: session))
            let outOfCredit = try #require(URL(string: "https://example.com/probs/out-of-credit"))

            func purchase() async throws -> RESTService.Output {
                do {
                    return try await client.post(url, body: payload).execute()
                } catch let error as HTTPClientError {
                    guard let problem = try error.problemDetails(context: url) else { throw error }
                    if problem.type == outOfCredit {
                        let credit = try problem.extensions(as: OutOfCredit.self)
                        throw PurchaseFailure.outOfCredit(balance: credit.balance)
                    }
                    throw error
                }
            }

            await #expect(throws: PurchaseFailure.outOfCredit(balance: 30)) { _ = try await purchase() }
        }
    }
}
