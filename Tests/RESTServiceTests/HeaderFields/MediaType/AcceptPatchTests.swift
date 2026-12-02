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

@Suite("AcceptPatch", .timeLimit(.minutes(1)))
struct AcceptPatchTests {
    // MARK: From a response

    @Test("A 415 to a PATCH carries an Accept-Patch, read from the thrown HTTPClientError (RFC 5789 §2.2)")
    func unsupportedMediaTypeCarriesAcceptPatch() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/items/1")
            let body = Data(#"{"name":"Grace"}"#.utf8)
            let acceptPatch = try #require(HTTPField.Name("Accept-Patch"))
            let expected = try [
                MediaType("application/json-patch+json"),
                MediaType(type: "application", subtype: "merge-patch+json", parameters: [MediaType.Parameter(name: "charset", value: "utf-8")]),
            ]
            let session = URLSession.stubbed(NetworkStub(
                url,
                method: .patch,
                respond: StubbedResponse(status: .unsupportedMediaType, headerFields: [acceptPatch: "application/json-patch+json, application/merge-patch+json;charset=utf-8"])
            ))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))

            func patch() async throws {
                _ = try await sut.patch(url, body: body).execute()
            }
            let error = await #expect(throws: HTTPClientError.unsupportedMediaType) { try await patch() }

            let actual = try #require(try error?.response?.headerFields.value(AcceptPatch.self))
            #expect(actual.mediaTypes == expected)
        }
    }

    // MARK: Parsing

    @Test("RFC 5789 §3.1's example parses to one media type with its charset parameter")
    func rfcExample() throws {
        let expectedType: String = "text"
        let expectedSubtype: String = "example"
        let expectedParameters = try [MediaType.Parameter(name: "charset", value: "utf-8")]

        let actual = try AcceptPatch("text/example;charset=utf-8")

        #expect(actual.mediaTypes.count == 1)
        #expect(actual.mediaTypes.first?.type == expectedType)
        #expect(actual.mediaTypes.first?.subtype == expectedSubtype)
        #expect(actual.mediaTypes.first?.parameters == expectedParameters)
    }

    @Test("RFC 5789 §3.2's example parses in order")
    func rfcOptionsExample() throws {
        let expected = try [MediaType("application/example"), MediaType("text/example")]

        let actual = try AcceptPatch("application/example, text/example")

        #expect(actual.mediaTypes == expected)
    }

    @Test("Media types keep their order, parameters and case as written, a media type listed twice kept twice")
    func orderParametersAndDuplicates() throws {
        let expectedTypes: [String] = ["Text", "application", "Text"]
        let expectedSubtypes: [String] = ["Example", "json", "Example"]
        let expectedNames: [[String]] = [["a", "B"], [], ["a", "B"]]
        let expectedValues: [[String]] = [["1", "x y"], [], ["1", "x y"]]

        let actual = try AcceptPatch(#"Text/Example;a=1; B="x y", application/json, Text/Example;a=1; B="x y""#)

        #expect(actual.mediaTypes.map(\.type) == expectedTypes)
        #expect(actual.mediaTypes.map(\.subtype) == expectedSubtypes)
        #expect(actual.mediaTypes.map { $0.parameters.map(\.name) } == expectedNames)
        #expect(actual.mediaTypes.map { $0.parameters.map(\.value) } == expectedValues)
    }

    @Test("A comma inside a quoted parameter value belongs to the value")
    func commaInQuotedValue() throws {
        let expected = try [
            MediaType(type: "text", subtype: "a", parameters: [MediaType.Parameter(name: "p", value: "x, y")]),
            MediaType("text/b"),
        ]

        let actual = try AcceptPatch(#"text/a;p="x, y", text/b"#)

        #expect(actual.mediaTypes == expected)
    }

    @Test("Optional whitespace around commas and semicolons, and empty elements, are skipped (RFC 9110 §5.6.1.2)", arguments: [
        "text/a;q=1,text/b", "text/a;q=1 , text/b", "text/a ; q=1\t,\ttext/b", "text/a;q=1,,text/b", ", text/a;q=1, , text/b, ",
        ",,text/a;q=1,,,text/b,,", " text/a;q=1 ,\t, text/b ", "\ttext/a;q=1;,text/b;\t", "text/a;;q=1;;,text/b",
    ])
    func listWhitespaceAndEmptyElements(fieldValue: String) throws {
        let expected = try [MediaType("text/a;q=1"), MediaType("text/b")]

        let actual = try AcceptPatch(fieldValue)

        #expect(actual.mediaTypes == expected)
    }

    @Test("A field on two lines reads as one list")
    func repeatedField() throws {
        let acceptPatch = try #require(HTTPField.Name("Accept-Patch"))
        var fields = HTTPFields()
        fields.append(HTTPField(name: acceptPatch, value: "text/a"))
        fields.append(HTTPField(name: acceptPatch, value: "text/b;charset=utf-8"))
        let expected = try [MediaType("text/a"), MediaType("text/b;charset=utf-8")]

        let actual = try fields.value(AcceptPatch.self)

        #expect(actual?.mediaTypes == expected)
    }

    @Test("An absent field reads as nil")
    func absentField() throws {
        let fields: HTTPFields = [.contentType: "text/plain"]

        let actual = try fields.value(AcceptPatch.self)

        #expect(actual == nil)
    }

    @Test("Equality compares the media types in order, each as MediaType does")
    func equality() throws {
        let sut = try AcceptPatch("text/a;charset=utf-8, text/b")
        let recased = try AcceptPatch("TEXT/A;Charset=UTF-8, text/B")
        let reordered = try AcceptPatch("text/b, text/a;charset=utf-8")

        #expect(sut == recased)
        #expect(sut.hashValue == recased.hashValue)
        #expect(sut != reordered)
    }

    // MARK: Errors

    @Test("A value with no media type throws MalformedMediaType, as 1#media-type needs one (RFC 9110 §5.6.1.2)", arguments: [
        "", " ", "\t", ",", ",   ,", " , ,\t", ",,,",
    ])
    func emptyList(fieldValue: String) {
        #expect(throws: MalformedMediaType()) { try AcceptPatch(fieldValue) }
    }

    @Test("An element that is not a media type, or two media types with no comma between them, throws MalformedMediaType", arguments: [
        "text", "text/", "/plain", "text/a text/b", "text/a;text/b", "text/a, b", "text/a, /b", "text/a;p", "text/a;p=", "text/a;p =1",
        "text/a;p= 1", #"text/a;p="x"#, #"text/a;p="x\"#, "text/a;p=1;P=2", "text/a, text/b;p=1;p=2", "téxt/a", "text/a, (b)", "text/a\u{01}",
        "text/a\u{7F}", "text/a\n", "text/a, text/b x", "\"text/a\"", "text/a/b", "text/a;p=x y",
    ])
    func malformed(fieldValue: String) {
        #expect(throws: MalformedMediaType()) { try AcceptPatch(fieldValue) }
    }

    @Test("Building from no media types throws MalformedMediaType, as 1#media-type needs one")
    func emptyArray() {
        let mediaTypes: [MediaType] = []

        #expect(throws: MalformedMediaType()) { try AcceptPatch(mediaTypes) }
    }

    // MARK: Serializing

    @Test("Media types are sent in order, each as MediaType sends it, separated by a comma and a space")
    func fieldValue() throws {
        let mediaTypes = try [
            MediaType(type: "text", subtype: "example", parameters: [MediaType.Parameter(name: "charset", value: "utf-8")]),
            MediaType(type: "application", subtype: "x", parameters: [MediaType.Parameter(name: "p", value: "a, b")]),
            MediaType.applicationJSON,
        ]
        let expected: String = #"text/example;charset=utf-8, application/x;p="a, b", application/json"#

        let actual = try AcceptPatch(mediaTypes).fieldValue

        #expect(actual == expected)
    }

    @Test("One media type is sent alone, as RFC 5789 §3.1's example is")
    func oneFieldValue() throws {
        let expected: String = "text/example;charset=utf-8"

        let actual = try AcceptPatch([MediaType("text/example; charset=utf-8")]).fieldValue

        #expect(actual == expected)
    }

    @Test("setValue writes the field, and value reads it back")
    func setValue() throws {
        let acceptPatch = try #require(HTTPField.Name("Accept-Patch"))
        let expected = try AcceptPatch([MediaType("application/merge-patch+json"), MediaType.applicationJSON])
        var fields = HTTPFields()

        fields.setValue(expected)

        #expect(fields[acceptPatch] == "application/merge-patch+json, application/json")
        #expect(try fields.value(AcceptPatch.self) == expected)
    }

    @Test("The value names its field, Accept-Patch")
    func fieldName() throws {
        let expected = try #require(HTTPField.Name("Accept-Patch"))

        #expect(AcceptPatch.fieldName == expected)
    }
}
