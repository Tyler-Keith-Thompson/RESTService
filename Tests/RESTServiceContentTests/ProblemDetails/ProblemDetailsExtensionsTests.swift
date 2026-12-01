import DependencyInjection
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import HTTPTypes
import Logging
import RESTService
import RESTServiceContent
import RESTServiceTestSupport
import Testing
import URLMacro

@Suite("ProblemDetails.extensions(as:decoder:)", .timeLimit(.minutes(1)))
struct ProblemDetailsExtensionsTests {
    // MARK: Extension members (RFC 9457 §3.2)

    @Test("RFC 9457 §3's out-of-credit example decodes its balance and accounts into a caller's type")
    func outOfCreditExtensions() throws {
        struct OutOfCredit: Decodable, Equatable {
            let balance: Int
            let accounts: [String]
        }
        let url = #URL("https://store.example.com/purchase")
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
        let url = #URL("https://account.example.com/details")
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
        let expectedType = #URL("https://example.net/validation-error")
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
        let url = #URL("https://api.example.com/x")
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
        let url = #URL("https://api.example.com/x")
        let response = HTTPResponse(status: .forbidden, headerFields: [.contentType: "application/problem+json"])
        let sut = try #require(try ProblemDetails(data: Data(#"{"balance":"thirty"}"#.utf8), response: response, context: url))

        #expect(throws: DecodingError.self) { try sut.extensions(as: OutOfCredit.self) }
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
        await withTestContainer {
            let url = #URL("https://store.example.com/purchase")
            let payload = Data(#"{"item":123456,"quantity":2}"#.utf8)
            let body = Data(#"{"type":"https://example.com/probs/out-of-credit","title":"You do not have enough credit.","balance":30}"#.utf8)
            let stubbed = StubbedResponse(status: .forbidden, headerFields: [.contentType: "application/problem+json"], body: body)
            let session = URLSession.stubbed(NetworkStub(url, method: .post, respond: stubbed))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let client = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))
            let outOfCredit = #URL("https://example.com/probs/out-of-credit")

            func purchase() async throws -> RESTServiceResponse {
                do {
                    return try await client.post(url, body: payload).execute()
                } catch let error as HTTPClientError {
                    guard let problem = try error.problemDetails() else { throw error }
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
