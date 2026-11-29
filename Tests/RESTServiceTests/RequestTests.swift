import Foundation
import HTTPTypes
import RESTService
import RESTServiceTestSupport
import Testing

@Suite("Request")
struct RequestTests {
    @Test("addingValue sets the field on a request that had none")
    func addingValueToEmpty() throws {
        let url = try #require(URL(string: "https://example.com/users"))
        let expected: HTTPFields = [.accept: "application/json"]
        let sut = Request(body: nil, httpRequest: HTTPRequest(method: .get, url: url))

        let actual = sut.addingValue("application/json", forHTTPHeaderField: .accept)

        #expect(actual.httpRequest.headerFields == expected)
    }

    @Test("Chained addingValue calls keep the earlier fields, in the order they were added")
    func chainingKeepsEarlierFields() throws {
        let url = try #require(URL(string: "https://example.com/users"))
        let expected: HTTPFields = [.accept: "application/json", .authorization: "Bearer token", .contentType: "text/plain"]
        let sut = Request(body: nil, httpRequest: HTTPRequest(method: .get, url: url))

        let actual = sut
            .addingValue("application/json", forHTTPHeaderField: .accept)
            .addingValue("Bearer token", forHTTPHeaderField: .authorization)
            .addingValue("text/plain", forHTTPHeaderField: .contentType)

        #expect(actual.httpRequest.headerFields == expected)
    }

    @Test("addingValue for a name already present replaces its value in place")
    func replacingTheSameName() throws {
        let url = try #require(URL(string: "https://example.com/users"))
        let expected: HTTPFields = [.accept: "text/html", .authorization: "Bearer token"]
        let sut = Request(body: nil, httpRequest: HTTPRequest(method: .get, url: url))
            .addingValue("application/json", forHTTPHeaderField: .accept)
            .addingValue("Bearer token", forHTTPHeaderField: .authorization)

        let actual = sut.addingValue("text/html", forHTTPHeaderField: .accept)

        #expect(actual.httpRequest.headerFields == expected)
    }

    @Test("addingValue replaces every field with the name, whatever its case, with one field")
    func replacingRepeatedFields() throws {
        let url = try #require(URL(string: "https://example.com/users"))
        let lowercaseAccept = try #require(HTTPField.Name("accept"))
        let expectedValues: [String] = ["text/html"]
        let expectedNames: [HTTPField.Name] = [.accept, .authorization]
        var httpRequest = HTTPRequest(method: .get, url: url)
        httpRequest.headerFields.append(HTTPField(name: .accept, value: "application/json"))
        httpRequest.headerFields.append(HTTPField(name: .authorization, value: "Bearer token"))
        httpRequest.headerFields.append(HTTPField(name: lowercaseAccept, value: "text/plain"))
        let sut = Request(body: nil, httpRequest: httpRequest)

        let actual = sut.addingValue("text/html", forHTTPHeaderField: lowercaseAccept)

        #expect(actual.httpRequest.headerFields[values: .accept] == expectedValues)
        #expect(actual.httpRequest.headerFields.map(\.name) == expectedNames)
    }

    @Test("addingValue with an empty value sets an empty field")
    func emptyValue() throws {
        let url = try #require(URL(string: "https://example.com/users"))
        let expected: String = ""
        let sut = Request(body: nil, httpRequest: HTTPRequest(method: .get, url: url))

        let actual = sut.addingValue("", forHTTPHeaderField: .accept)

        #expect(actual.httpRequest.headerFields[.accept] == expected)
    }

    @Test("A Cookie value reads back whole")
    func cookieValue() throws {
        let url = try #require(URL(string: "https://example.com/users"))
        let expected: String = "a=1; b=2"
        let sut = Request(body: nil, httpRequest: HTTPRequest(method: .get, url: url))

        let actual = sut.addingValue(expected, forHTTPHeaderField: .cookie)

        #expect(actual.httpRequest.headerFields[.cookie] == expected)
    }

    @Test("addingValue changes nothing but the header fields")
    func addingValueKeepsTheRest() throws {
        let url = try #require(URL(string: "https://example.com/users?page=2"))
        let expectedBody = Data("body".utf8)
        let expectedMethod = HTTPRequest.Method.post
        let expectedPath: String = "/users?page=2"
        let expectedAuthority: String = "example.com"
        let sut = Request(body: expectedBody, httpRequest: HTTPRequest(method: .post, url: url))

        let actual = sut.addingValue("application/json", forHTTPHeaderField: .contentType)

        #expect(actual.body == expectedBody)
        #expect(actual.httpRequest.method == expectedMethod)
        #expect(actual.httpRequest.path == expectedPath)
        #expect(actual.httpRequest.authority == expectedAuthority)
    }

    @Test("addingData sets the body of a request that had none")
    func addingDataToNoBody() throws {
        let url = try #require(URL(string: "https://example.com/users"))
        let expected = Data(#"{"name":"Ada"}"#.utf8)
        let sut = Request(body: nil, httpRequest: HTTPRequest(method: .post, url: url))

        let actual = sut.addingData(expected)

        #expect(actual.body == expected)
    }

    @Test("addingData replaces the body, and keeps the header fields")
    func addingDataReplaces() throws {
        let url = try #require(URL(string: "https://example.com/users"))
        let expected = Data("second".utf8)
        let expectedFields: HTTPFields = [.contentType: "text/plain"]
        let sut = Request(body: Data("first".utf8), httpRequest: HTTPRequest(method: .post, url: url))
            .addingValue("text/plain", forHTTPHeaderField: .contentType)

        let actual = sut.addingData(expected)

        #expect(actual.body == expected)
        #expect(actual.httpRequest.headerFields == expectedFields)
    }

    @Test("addingData with empty data sets an empty body, not none")
    func addingEmptyData() throws {
        let url = try #require(URL(string: "https://example.com/users"))
        let expected: Data? = Data()
        let sut = Request(body: nil, httpRequest: HTTPRequest(method: .post, url: url))

        let actual = sut.addingData(Data())

        #expect(actual.body == expected)
    }

    @Test("Modifiers leave the request they were called on unchanged", .tags(.copyOnWrite))
    func originalUnchanged() throws {
        let url = try #require(URL(string: "https://example.com/users"))
        let expectedFields: HTTPFields = [.accept: "application/json"]
        let expectedBody = Data("original".utf8)
        let sut = Request(body: expectedBody, httpRequest: HTTPRequest(method: .post, url: url, headerFields: expectedFields))

        let changed = sut
            .addingValue("text/html", forHTTPHeaderField: .accept)
            .addingValue("Bearer token", forHTTPHeaderField: .authorization)
            .addingData(Data("changed".utf8))

        #expect(sut.httpRequest.headerFields == expectedFields)
        #expect(sut.body == expectedBody)
        #expect(changed != sut)
    }
}
