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

@Suite("Allow", .timeLimit(.minutes(1)))
struct AllowTests {
    // MARK: From a response

    @Test("A 405's Allow parses into its methods, read from the thrown HTTPClientError")
    func methodNotAllowedCarriesAllow() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/items/1")
            let expected: [HTTPRequest.Method] = [.get, .head, .put]
            let session = URLSession.stubbed(NetworkStub(url, method: .delete, respond: StubbedResponse(status: .methodNotAllowed, headerFields: [.allow: "GET, HEAD, PUT"])))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))

            func delete() async throws {
                _ = try await sut.delete(url).execute()
            }
            let error = await #expect(throws: HTTPClientError.methodNotAllowed) { try await delete() }

            let actual = try #require(try error?.response?.headerFields.value(Allow.self))
            #expect(actual.methods == expected)
        }
    }

    @Test("A 405 with an empty Allow reads as a resource that allows no methods")
    func methodNotAllowedWithEmptyAllow() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/items/1")
            let expected: [HTTPRequest.Method] = []
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(status: .methodNotAllowed, headerFields: [.allow: ""])))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))

            func get() async throws {
                _ = try await sut.get(url).execute()
            }
            let error = await #expect(throws: HTTPClientError.methodNotAllowed) { try await get() }

            let actual = try #require(try error?.response?.headerFields.value(Allow.self))
            #expect(actual.methods == expected)
        }
    }

    // MARK: Parsing

    @Test("RFC 9110 §10.2.1's example parses in order")
    func rfcExample() throws {
        let expected: [HTTPRequest.Method] = [.get, .head, .put]

        let actual = try Allow("GET, HEAD, PUT")

        #expect(actual.methods == expected)
    }

    @Test("One method is a list of one")
    func oneMethod() throws {
        let expected: [HTTPRequest.Method] = [.options]

        let actual = try Allow("OPTIONS")

        #expect(actual.methods == expected)
    }

    @Test("A method no specification defines parses as written")
    func extensionMethod() throws {
        let expected = try [#require(HTTPRequest.Method("PROPFIND")), #require(HTTPRequest.Method("MKCOL"))]

        let actual = try Allow("PROPFIND, MKCOL")

        #expect(actual.methods == expected)
    }

    @Test("Methods compare case-sensitively: get is not GET (RFC 9110 §9.1)")
    func caseSensitive() throws {
        let lowercaseGet = try #require(HTTPRequest.Method("get"))
        let expected: [HTTPRequest.Method] = [lowercaseGet, .get]
        let uppercaseAllow = try Allow("GET")

        let actual = try Allow("get, GET")
        let actualLowercaseAllow = try Allow("get")

        #expect(actual.methods == expected)
        #expect(actual.methods[0] != .get)
        #expect(actualLowercaseAllow != uppercaseAllow)
    }

    @Test("A method listed twice is kept twice, in order")
    func duplicates() throws {
        let expected: [HTTPRequest.Method] = [.get, .post, .get]

        let actual = try Allow("GET, POST, GET")

        #expect(actual.methods == expected)
    }

    @Test("Every tchar a token allows reads as part of a method")
    func everyTokenCharacter() throws {
        let token: String = "!#$%&'*+-.^_`|~09AZaz"
        let expected = try [#require(HTTPRequest.Method(token))]

        let actual = try Allow(token)

        #expect(actual.methods == expected)
    }

    @Test("Optional whitespace around commas, and empty elements, are skipped (RFC 9110 §5.6.1.2)", arguments: [
        "GET,HEAD", "GET , HEAD", "GET\t,\tHEAD", "GET,,HEAD", ", GET, , HEAD, ", ",,GET,,,HEAD,,", " GET ,\t, HEAD ", "\tGET,HEAD\t",
    ])
    func listWhitespaceAndEmptyElements(fieldValue: String) throws {
        let expected: [HTTPRequest.Method] = [.get, .head]

        let actual = try Allow(fieldValue)

        #expect(actual.methods == expected)
    }

    @Test("A value with no methods is the empty list (RFC 9110 §10.2.1)", arguments: ["", " ", "\t", ",", " , ,\t", ",,,"])
    func emptyList(fieldValue: String) throws {
        let expected: [HTTPRequest.Method] = []

        let actual = try Allow(fieldValue)

        #expect(actual.methods == expected)
    }

    @Test("A field on two lines reads as one list")
    func repeatedField() throws {
        var fields = HTTPFields()
        fields.append(HTTPField(name: .allow, value: "GET, HEAD"))
        fields.append(HTTPField(name: .allow, value: "PUT"))
        let expected: [HTTPRequest.Method] = [.get, .head, .put]

        let actual = try fields.value(Allow.self)

        #expect(actual?.methods == expected)
    }

    @Test("An absent field reads as nil")
    func absentField() throws {
        let fields: HTTPFields = [.contentType: "text/plain"]

        let actual = try fields.value(Allow.self)

        #expect(actual == nil)
    }

    // MARK: Errors

    @Test("An element that is not a token, or two methods with no comma between them, throws MalformedAllow", arguments: [
        "GET POST", "GET\tPOST", "GET;POST", "GET, (POST)", "\"GET\"", "GET, \"POST\"", "GET/1", "GET, P@ST", "GÉT", "GET, \u{01}",
        "GET\u{7F}", "GET, POST x", "[GET]", "GET:", "GET\n", "=", "GET, =POST",
    ])
    func malformed(fieldValue: String) {
        #expect(throws: MalformedAllow()) { try Allow(fieldValue) }
    }

    // MARK: Serializing

    @Test("Methods are sent in order, separated by a comma and a space")
    func fieldValue() throws {
        let propfind = try #require(HTTPRequest.Method("PROPFIND"))
        let expected: String = "GET, HEAD, PROPFIND, GET"

        let actual = Allow([.get, .head, propfind, .get]).fieldValue

        #expect(actual == expected)
    }

    @Test("No methods are sent as an empty value, which parses back to no methods")
    func emptyFieldValue() throws {
        let expectedFieldValue: String = ""
        let expectedMethods: [HTTPRequest.Method] = []

        let actual = Allow([]).fieldValue

        #expect(actual == expectedFieldValue)
        #expect(try Allow(actual).methods == expectedMethods)
    }

    @Test("setValue writes the field, and value reads it back")
    func setValue() throws {
        let expected = Allow([.get, .options])
        var fields = HTTPFields()

        fields.setValue(expected)

        #expect(fields[.allow] == "GET, OPTIONS")
        #expect(try fields.value(Allow.self) == expected)
    }

    @Test("The value names its field")
    func fieldName() {
        let expected: HTTPField.Name = .allow

        #expect(Allow.fieldName == expected)
    }
}
