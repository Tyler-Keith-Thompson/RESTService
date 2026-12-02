import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import HTTPTypes
import RESTServiceTestSupport
import Testing
import URLMacro

@Suite("Stubbed sessions", .timeLimit(.minutes(1)))
struct StubbedSessionTests {
    @Test("A stubbed request receives the stub's status, header fields and body")
    func stubbedResponse() async throws {
        let url = #URL("https://example.com/users")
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
        let stubbedURL = #URL("https://example.com/users")
        let unstubbedURL = #URL("https://example.com/teams")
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
        let url = #URL("https://example.com/users")
        let expectedCode = URLError.Code.resourceUnavailable
        let sut = URLSession.stubbed(NetworkStub(url, method: .delete, respond: StubbedResponse()))

        let actual = await #expect(throws: URLError.self) {
            try await sut.data(from: url)
        }

        #expect(actual?.code == expectedCode)
    }

    @Test("Stubs for the same request answer in order, and the last answers every request after it")
    func stubsAnswerInOrder() async throws {
        let url = #URL("https://example.com/users")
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

    @Test("A stub that responds without HTTP answers with a plain URLResponse carrying its body")
    func notHTTPStub() async throws {
        let url = #URL("https://example.com/file")
        let expectedBody = Data("contents".utf8)
        let expectedURL: URL? = url
        let sut = URLSession.stubbed(NetworkStub(url, respondWithoutHTTP: expectedBody))

        let (actualBody, actual) = try await sut.data(from: url)

        #expect(!(actual is HTTPURLResponse))
        #expect(actual.url == expectedURL)
        #expect(actualBody == expectedBody)
    }

    // Values both platforms' HTTPURLResponse keep as given. Apple's leaves out a field whose value
    // holds a CR or LF that isn't obs-fold, which swift-corelibs-foundation's keeps; the transport
    // tests that send one say what each platform's caller sees.
    @Test("A stub with raw header fields answers with its status, its body, and each value exactly as written, NUL and obs-fold included", arguments: [
        "a\u{0}b",
        "a\r\n b",
        "a\r\n\tb",
        "plain",
    ])
    func rawHeaderFieldsStub(value: String) async throws {
        let url = #URL("https://example.com/users")
        let expectedValue: String = value
        let expectedStatus: Int = 202
        let expectedBody = Data("raw".utf8)
        let sut = URLSession.stubbed(
            NetworkStub(url, respondWithRawHeaderFields: ["X-Raw": value], status: .accepted, body: expectedBody)
        )

        let (actualBody, response) = try await sut.data(from: url)

        let actual = try #require(response as? HTTPURLResponse)
        #expect(actual.statusCode == expectedStatus)
        #expect(actual.value(forHTTPHeaderField: "X-Raw") == expectedValue)
        #expect(actualBody == expectedBody)
    }

    @Test("A failing stub fails its request with its URLError's code, and the request is recorded")
    func failingStub() async throws {
        let url = #URL("https://example.com/users")
        let expectedCode = URLError.Code.timedOut
        let expectedSent: Int = 1
        let sut = URLSession.stubbed(NetworkStub(url, fail: URLError(.timedOut)))

        let actual = await #expect(throws: URLError.self) {
            try await sut.data(from: url)
        }

        #expect(actual?.code == expectedCode)
        #expect(sut.receivedRequests.count == expectedSent)
    }

    @Test("A failing stub matches by method like any other")
    func failingStubMethodMismatch() async throws {
        let url = #URL("https://example.com/users")
        let expectedCode = URLError.Code.resourceUnavailable
        let sut = URLSession.stubbed(NetworkStub(url, method: .post, fail: URLError(.timedOut)))

        let actual = await #expect(throws: URLError.self) {
            try await sut.data(from: url)
        }

        #expect(actual?.code == expectedCode)
    }

    @Test("A failing stub and a responding one for the same request answer in order")
    func failingThenRespondingStubs() async throws {
        let url = #URL("https://example.com/users")
        let expectedCode = URLError.Code.badServerResponse
        let expectedStatus: Int = 200
        let sut = URLSession.stubbed(
            NetworkStub(url, fail: URLError(.badServerResponse)),
            NetworkStub(url, respond: StubbedResponse(status: .ok))
        )

        let actualError = await #expect(throws: URLError.self) {
            try await sut.data(from: url)
        }
        let (_, response) = try await sut.data(from: url)

        #expect(actualError?.code == expectedCode)
        #expect(try #require(response as? HTTPURLResponse).statusCode == expectedStatus)
    }

    @Test("A failing stub a gate holds fails only once the gate opens")
    func gatedFailingStub() async throws {
        let url = #URL("https://example.com/users")
        let expectedCode = URLError.Code.networkConnectionLost
        let gate = ResponseGate()
        let sut = URLSession.stubbed(NetworkStub(url, fail: URLError(.networkConnectionLost), heldBy: gate))
        let load = Task { try await sut.data(from: url) }
        try await gate.requestReceived()

        gate.open()

        let actual = await #expect(throws: URLError.self) {
            try await load.value
        }
        #expect(actual?.code == expectedCode)
    }

    @Test("A request a gate holds is recorded on arrival and answered once the gate opens")
    func gatedRequest() async throws {
        let url = #URL("https://example.com/users")
        let expectedSent: Int = 1
        let expectedBody = Data("users".utf8)
        let gate = ResponseGate()
        let sut = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(body: expectedBody), heldBy: gate))
        let load = Task { try await sut.data(from: url).0 }
        try await gate.requestReceived()
        let actualSentWhileHeld = sut.receivedRequests.count

        gate.open()

        let actual = try await load.value
        #expect(actualSentWhileHeld == expectedSent)
        #expect(actual == expectedBody)
    }

    @Test("A stubbed session records every request it receives, matched or not, in order")
    func recordsReceivedRequests() async throws {
        let stubbedURL = #URL("https://example.com/users")
        let unstubbedURL = #URL("https://example.com/teams")
        let expectedAccept: String = "application/json"
        let expectedURLs: [URL?] = [stubbedURL, unstubbedURL]
        let expectedMethods: [HTTPRequest.Method] = [.get, .get]
        let expectedBefore: [HTTPRequest] = []
        let sut = URLSession.stubbed(NetworkStub(stubbedURL, respond: StubbedResponse()))
        var request = URLRequest(url: stubbedURL)
        request.setValue(expectedAccept, forHTTPHeaderField: "Accept")
        let actualBefore = sut.receivedRequests

        _ = try await sut.data(for: request)
        _ = try? await sut.data(from: unstubbedURL)

        let actual = sut.receivedRequests
        #expect(actualBefore == expectedBefore)
        #expect(actual.map(\.url) == expectedURLs)
        #expect(actual.map(\.method) == expectedMethods)
        #expect(actual.first?.headerFields[.accept] == expectedAccept)
    }

    @Test("A stubbed session records each request's body beside it, empty when it has none")
    func recordsReceivedBodies() async throws {
        let url = #URL("https://example.com/users")
        let expectedBody = Data(#"{"id":1}"#.utf8)
        let expected: [Data] = [expectedBody, Data(), Data()]
        let expectedBefore: [Data] = []
        let sut = URLSession.stubbed(
            NetworkStub(url, method: .post, respond: StubbedResponse()),
            NetworkStub(url, respond: StubbedResponse())
        )
        var post = URLRequest(url: url)
        post.httpMethod = "POST"
        post.httpBody = expectedBody
        var emptyPost = URLRequest(url: url)
        emptyPost.httpMethod = "POST"
        emptyPost.httpBody = Data()
        let actualBefore = sut.receivedBodies

        _ = try await sut.data(for: post)
        _ = try await sut.data(for: emptyPost)
        _ = try await sut.data(from: url)

        let actual = sut.receivedBodies
        #expect(actualBefore == expectedBefore)
        #expect(actual == expected)
        #expect(sut.receivedRequests.count == expected.count)
    }

    @Test("A session that isn't stubbed has recorded no bodies")
    func unstubbedSessionRecordsNoBodies() {
        let sut = URLSession(configuration: .ephemeral)
        let expected: [Data] = []

        let actual = sut.receivedBodies

        #expect(actual == expected)
    }

    @Test("Sessions record only their own requests")
    func recordingIsPerSession() async throws {
        let url = #URL("https://example.com/users")
        let expectedCount: Int = 1
        let expectedOtherCount: Int = 0
        let sut = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse()))
        let other = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse()))

        _ = try await sut.data(from: url)

        #expect(sut.receivedRequests.count == expectedCount)
        #expect(other.receivedRequests.count == expectedOtherCount)
    }

    @Test("A session that isn't stubbed has recorded no requests")
    func unstubbedSessionRecordsNothing() {
        let sut = URLSession(configuration: .ephemeral)
        let expected: [HTTPRequest] = []

        let actual = sut.receivedRequests

        #expect(actual == expected)
    }

    @Test("Sessions stubbing the same URL concurrently each see only their own stubs")
    func sessionsAreIsolated() async throws {
        let url = #URL("https://example.com/users")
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
        let url = #URL("https://example.com/shared")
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
        let url = #URL("https://example.com/shared")
        let expected = Data("second suite".utf8)
        let sut = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(body: expected)))

        let (actual, _) = try await sut.data(from: url)

        #expect(actual == expected)
    }

    @Test("A streamed answer delivers its status, then its pieces in order, then finishes")
    func streamedAnswerDeliversPieces() async throws {
        let url = #URL("https://example.com/export")
        let expectedStatus: Int = 200
        let expectedBody = Data("first,second".utf8)
        let sut = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(), inChunks: [StubbedChunk(Data("first,".utf8)), StubbedChunk(Data("second".utf8))]))

        let (actualBody, response) = try await sut.data(from: url)

        let actual = try #require(response as? HTTPURLResponse)
        #expect(actual.statusCode == expectedStatus)
        #expect(actualBody == expectedBody)
    }

    @Test("A streamed answer that fails after its pieces fails with the error's code")
    func streamedAnswerFails() async throws {
        let url = #URL("https://example.com/export")
        let expectedCode = URLError.Code.networkConnectionLost
        let sut = URLSession.stubbed(
            NetworkStub(url, respond: StubbedResponse(), inChunks: [StubbedChunk(Data("first,".utf8))], thenFail: URLError(.networkConnectionLost))
        )

        let actual = await #expect(throws: URLError.self) {
            try await sut.data(from: url)
        }

        #expect(actual?.code == expectedCode)
    }

    @Test("A piece behind a gate waits for it, and the gate says when the session stopped loading the request instead")
    func gatedPieceStopsWithTheRequest() async throws {
        let url = #URL("https://example.com/export")
        let gate = ResponseGate()
        let sut = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(), inChunks: [StubbedChunk(Data("first,".utf8)), StubbedChunk(Data("second".utf8), heldBy: gate)]))
        let loading = Task { try await sut.data(from: url) }
        try await gate.requestReceived()

        loading.cancel()

        try await gate.requestStopped()
        func awaitLoading() async throws {
            _ = try await loading.value
        }
        await #expect(throws: (any Error).self) { try await awaitLoading() }
    }
}
