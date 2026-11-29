import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import HTTPTypes
import RESTServiceTestSupport
import Testing

@Suite("Stubbed sessions", .timeLimit(.minutes(1)))
struct StubbedSessionTests {
    @Test("A stubbed request receives the stub's status, header fields and body")
    func stubbedResponse() async throws {
        let url = try #require(URL(string: "https://example.com/users"))
        let expectedStatus: Int = 201
        let expectedContentType: String = "application/json"
        let expectedBody = Data(#"{"id":1}"#.utf8)
        let sut = URLSession.stubbed(
            NetworkStub(url, method: .post, respond: StubbedResponse(status: .created, headerFields: [.contentType: expectedContentType], body: expectedBody))
        )
        var request = URLRequest(url: url)
        request.httpMethod = "POST"

        let (actualBody, response) = try await sut.data(for: request)

        let actual = try #require(response as? HTTPURLResponse)
        #expect(actual.statusCode == expectedStatus)
        #expect(actual.value(forHTTPHeaderField: "Content-Type") == expectedContentType)
        #expect(actualBody == expectedBody)
    }

    @Test("A request no stub matches fails with a resourceUnavailable URLError naming it")
    func unstubbedRequest() async throws {
        let stubbedURL = try #require(URL(string: "https://example.com/users"))
        let unstubbedURL = try #require(URL(string: "https://example.com/teams"))
        let expectedCode = URLError.Code.resourceUnavailable
        let expectedDescription: String = "No stub matches GET https://example.com/teams"
        let sut = URLSession.stubbed(NetworkStub(stubbedURL, respond: StubbedResponse()))

        let actual = await #expect(throws: URLError.self) {
            try await sut.data(from: unstubbedURL)
        }

        #expect(actual?.code == expectedCode)
        #expect(actual?.localizedDescription == expectedDescription)
    }

    @Test("A request whose method differs from the stub's is unstubbed")
    func methodMismatch() async throws {
        let url = try #require(URL(string: "https://example.com/users"))
        let expectedCode = URLError.Code.resourceUnavailable
        let sut = URLSession.stubbed(NetworkStub(url, method: .delete, respond: StubbedResponse()))

        let actual = await #expect(throws: URLError.self) {
            try await sut.data(from: url)
        }

        #expect(actual?.code == expectedCode)
    }

    @Test("Stubs for the same request answer in order, and the last answers every request after it")
    func stubsAnswerInOrder() async throws {
        let url = try #require(URL(string: "https://example.com/users"))
        let expected: [Int] = [503, 200, 200]
        let sut = URLSession.stubbed(
            NetworkStub(url, respond: StubbedResponse(status: .serviceUnavailable)),
            NetworkStub(url, respond: StubbedResponse(status: .ok))
        )

        var actual: [Int] = []
        for _ in expected {
            let (_, response) = try await sut.data(from: url)
            actual.append(try #require(response as? HTTPURLResponse).statusCode)
        }

        #expect(actual == expected)
    }

    @Test("Sessions stubbing the same URL concurrently each see only their own stubs")
    func sessionsAreIsolated() async throws {
        let url = try #require(URL(string: "https://example.com/users"))
        let expectedFirst = Data("first".utf8)
        let expectedSecond = Data("second".utf8)
        let first = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(body: expectedFirst)))
        let second = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(body: expectedSecond)))

        async let firstResult = first.data(from: url)
        async let secondResult = second.data(from: url)
        let (actualFirst, _) = try await firstResult
        let (actualSecond, _) = try await secondResult

        #expect(actualFirst == expectedFirst)
        #expect(actualSecond == expectedSecond)
    }
}

// Two suites stubbing the same URL with different bodies; Swift Testing runs suites in parallel, so
// a stub leaking between sessions would hand one of them the other's body.
@Suite("Stubbed sessions in parallel suites: first", .timeLimit(.minutes(1)))
struct StubbedSessionFirstParallelSuiteTests {
    @Test("A session sees its own stub while another suite stubs the same URL", arguments: 0..<20)
    func ownStub(iteration: Int) async throws {
        let url = try #require(URL(string: "https://example.com/shared"))
        let expected = Data("first suite".utf8)
        let sut = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(body: expected)))

        let (actual, _) = try await sut.data(from: url)

        #expect(actual == expected)
    }
}

@Suite("Stubbed sessions in parallel suites: second", .timeLimit(.minutes(1)))
struct StubbedSessionSecondParallelSuiteTests {
    @Test("A session sees its own stub while another suite stubs the same URL", arguments: 0..<20)
    func ownStub(iteration: Int) async throws {
        let url = try #require(URL(string: "https://example.com/shared"))
        let expected = Data("second suite".utf8)
        let sut = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(body: expected)))

        let (actual, _) = try await sut.data(from: url)

        #expect(actual == expected)
    }
}
