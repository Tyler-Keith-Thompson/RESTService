import Afluent
import DependencyInjection
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import HTTPTypes
import Logging
import PropertyBased
import RESTService
import RESTServiceTestSupport
import Testing

@Suite("RESTService: TRACE", .timeLimit(.minutes(1)))
struct RESTServiceTraceTests {
    @Test("A TRACE to the base URL's origin carries none of the configured header fields")
    func traceGetsNoDefaults() async throws {
        try await withTestContainer {
            let baseURL = try #require(URL(string: "https://api.example.com/v1/"))
            let url = try #require(URL(string: "users"))
            let sent = try #require(URL(string: "https://api.example.com/v1/users"))
            let clientName = try #require(HTTPField.Name("X-Client"))
            let expectedMethods: [HTTPRequest.Method] = [.trace]
            let expectedFields: [String?] = [nil, nil, nil]
            let session = URLSession.stubbed(NetworkStub(sent, method: .trace, respond: StubbedResponse()))
            let configuration = RESTServiceConfiguration(
                baseURL: baseURL,
                headerFields: [.authorization: "Bearer secret", .cookie: "session=abc", clientName: "weather/1.0"],
                session: session
            )
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            _ = try await sut.trace(url).execute()

            #expect(session.receivedRequests.map(\.method) == expectedMethods)
            let actual = try #require(session.receivedRequests.first)
            #expect([actual.headerFields[.authorization], actual.headerFields[.cookie], actual.headerFields[clientName]] == expectedFields)
        }
    }

    @Test("A GET to the base URL's origin still carries the configured header fields")
    func getStillGetsDefaults() async throws {
        try await withTestContainer {
            let baseURL = try #require(URL(string: "https://api.example.com/v1/"))
            let url = try #require(URL(string: "users"))
            let sent = try #require(URL(string: "https://api.example.com/v1/users"))
            let clientName = try #require(HTTPField.Name("X-Client"))
            let expectedAuthorization: String = "Bearer secret"
            let expectedCookie: String = "session=abc"
            let expectedClient: String = "weather/1.0"
            let session = URLSession.stubbed(NetworkStub(sent, respond: StubbedResponse()))
            let configuration = RESTServiceConfiguration(
                baseURL: baseURL,
                headerFields: [.authorization: expectedAuthorization, .cookie: expectedCookie, clientName: expectedClient],
                session: session
            )
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            _ = try await sut.get(url).execute()

            let actual = try #require(session.receivedRequests.first)
            #expect(actual.headerFields[.authorization] == expectedAuthorization)
            #expect(actual.headerFields[.cookie] == expectedCookie)
            #expect(actual.headerFields[clientName] == expectedClient)
        }
    }

    @Test("A modifier that turns a GET into a TRACE has the configured header fields it was handed removed")
    func modifierTurningGetIntoTraceDropsDefaults() async throws {
        try await withTestContainer {
            let url = try #require(URL(string: "https://api.example.com/users"))
            let clientName = try #require(HTTPField.Name("X-Client"))
            let expectedMethods: [HTTPRequest.Method] = [.trace]
            let expectedFields: [String?] = [nil, nil, nil]
            let session = URLSession.stubbed(NetworkStub(url, method: .trace, respond: StubbedResponse()))
            let configuration = RESTServiceConfiguration(
                headerFields: [.authorization: "Bearer secret", .cookie: "session=abc", clientName: "weather/1.0"],
                session: session
            )
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            _ = try await sut.get(url) {
                var request = $0
                request.method = .trace
                return request
            }.execute()

            #expect(session.receivedRequests.map(\.method) == expectedMethods)
            let actual = try #require(session.receivedRequests.first)
            #expect([actual.headerFields[.authorization], actual.headerFields[.cookie], actual.headerFields[clientName]] == expectedFields)
        }
    }

    @Test("A modifier that turns a GET into a TRACE keeps the fields it set itself, a configured name given a value of its own included")
    func modifierTurningGetIntoTraceKeepsItsOwnFields() async throws {
        try await withTestContainer {
            let url = try #require(URL(string: "https://api.example.com/users"))
            let traceName = try #require(HTTPField.Name("X-Trace"))
            let expectedAuthorization: String = "Bearer chosen"
            let expectedTrace: String = "probe"
            let session = URLSession.stubbed(NetworkStub(url, method: .trace, respond: StubbedResponse()))
            let configuration = RESTServiceConfiguration(
                headerFields: [.authorization: "Bearer secret", .cookie: "session=abc"],
                session: session
            )
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            _ = try await sut.get(url) {
                var request = $0
                request.method = .trace
                request.headerFields[.authorization] = expectedAuthorization
                request.headerFields[traceName] = expectedTrace
                return request
            }.execute()

            let actual = try #require(session.receivedRequests.first)
            #expect(actual.headerFields[.authorization] == expectedAuthorization)
            #expect(actual.headerFields[traceName] == expectedTrace)
            #expect(actual.headerFields[.cookie] == nil)
        }
    }

    @Test("A field the modifier of a TRACE sets is sent")
    func traceModifierFieldIsSent() async throws {
        try await withTestContainer {
            let url = try #require(URL(string: "https://api.example.com/users"))
            let traceName = try #require(HTTPField.Name("X-Trace"))
            let expectedTrace: String = "probe"
            let session = URLSession.stubbed(NetworkStub(url, method: .trace, respond: StubbedResponse()))
            let configuration = RESTServiceConfiguration(headerFields: [.authorization: "Bearer secret"], session: session)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            _ = try await sut.trace(url) {
                var request = $0
                request.headerFields[traceName] = expectedTrace
                return request
            }.execute()

            let actual = try #require(session.receivedRequests.first)
            #expect(actual.headerFields[traceName] == expectedTrace)
            #expect(actual.headerFields[.authorization] == nil)
        }
    }

    @Test("A TRACE with a body throws invalidRequest and sends nothing")
    func traceWithBodyThrows() async throws {
        try await withTestContainer {
            let url = try #require(URL(string: "https://api.example.com/users"))
            let body = Data("echo me".utf8)
            let expected: RESTServiceError = .invalidRequest
            let expectedSent: Int = 0
            let session = URLSession.stubbed(NetworkStub(url, method: .trace, respond: StubbedResponse()))
            let configuration = RESTServiceConfiguration(session: session)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            func send() async throws {
                _ = try await sut.request(url, method: .trace, body: body).execute()
            }

            await #expect(throws: expected) { try await send() }

            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("A request with a body that the modifier turns into a TRACE throws invalidRequest and sends nothing")
    func modifierTurningBodyRequestIntoTraceThrows() async throws {
        try await withTestContainer {
            let url = try #require(URL(string: "https://api.example.com/users"))
            let body = Data("echo me".utf8)
            let expected: RESTServiceError = .invalidRequest
            let expectedSent: Int = 0
            let session = URLSession.stubbed(NetworkStub(url, method: .trace, respond: StubbedResponse()))
            let configuration = RESTServiceConfiguration(session: session)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            func send() async throws {
                _ = try await sut.request(url, method: .get, body: body) {
                    var request = $0
                    request.method = .trace
                    return request
                }.execute()
            }

            await #expect(throws: expected) { try await send() }

            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("A TRACE with an empty body is no content, so it is sent")
    func traceWithEmptyBodyIsSent() async throws {
        try await withTestContainer {
            let url = try #require(URL(string: "https://api.example.com/users"))
            let expectedMethods: [HTTPRequest.Method] = [.trace]
            let expectedBodies: [Data] = [Data()]
            let session = URLSession.stubbed(NetworkStub(url, method: .trace, respond: StubbedResponse()))
            let configuration = RESTServiceConfiguration(session: session)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            _ = try await sut.request(url, method: .trace, body: Data()).execute()

            #expect(session.receivedRequests.map(\.method) == expectedMethods)
            #expect(session.receivedBodies == expectedBodies)
        }
    }

    @Test("A TRACE with a body that the modifier turns into a POST is sent with its body")
    func modifierTurningTraceIntoPostSendsBody() async throws {
        try await withTestContainer {
            let url = try #require(URL(string: "https://api.example.com/users"))
            let body = Data("payload".utf8)
            let expectedMethods: [HTTPRequest.Method] = [.post]
            let expectedBodies: [Data] = [body]
            let session = URLSession.stubbed(NetworkStub(url, method: .post, respond: StubbedResponse()))
            let configuration = RESTServiceConfiguration(session: session)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            _ = try await sut.request(url, method: .trace, body: body) {
                var request = $0
                request.method = .post
                return request
            }.execute()

            #expect(session.receivedRequests.map(\.method) == expectedMethods)
            #expect(session.receivedBodies == expectedBodies)
        }
    }

    @Test("The fields a TRACE sends are those the modifier set to values other than the defaults it was handed, whatever the defaults, the changes and the method asked for", .tags(.randomized))
    func traceFieldsProperty() async throws {
        // Two spellings of one name, so a modifier's field matches a default whatever its case.
        let names: [HTTPField.Name] = [
            try #require(HTTPField.Name("X-One")), try #require(HTTPField.Name("x-one")), .authorization, .cookie,
        ]
        let modelKeys: [String] = ["authorization", "cookie", "x-one"]
        // Values from a small alphabet, so a change often repeats its default's value.
        let defaultValues = Gen.letterOrNumber.string(of: 1 ... 1).optional().array(of: names.count)
        let changedNames = Gen.int(in: 0 ... names.count - 1).array(of: 0 ... 6)
        let changedValues = Gen.letterOrNumber.string(of: 1 ... 1).optional().array(of: 6)
        let asksForTrace = Gen.bool()
        let url = try #require(URL(string: "https://example.com/users"))
        await withTestContainer {
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }

            await propertyCheck(count: 200, input: defaultValues, changedNames, changedValues, asksForTrace) { defaultValues, changedNames, changedValues, asksForTrace in
                let method: HTTPRequest.Method = asksForTrace ? .trace : .get
                var defaults = HTTPFields()
                for (name, value) in zip(names, defaultValues) {
                    defaults[name] = value
                }
                // The naive reference: the seed is the defaults unless TRACE was asked for; the
                // modifier's changes apply; then any value still equal to its seed is dropped.
                var seeded: [String: String] = [:]
                if !asksForTrace {
                    for key in modelKeys {
                        seeded[key] = defaults[try #require(HTTPField.Name(key))]
                    }
                }
                var expected = seeded
                // A nil value removes the field.
                let changes: [(name: HTTPField.Name, value: String?)] = zip(changedNames, changedValues).map { (names[$0], $1) }
                for change in changes {
                    expected[change.name.canonicalName] = change.value
                }
                for key in modelKeys where expected[key] != nil && expected[key] == seeded[key] {
                    expected[key] = nil
                }
                let session = URLSession.stubbed(NetworkStub(url, method: .trace, respond: StubbedResponse()))
                let configuration = RESTServiceConfiguration(headerFields: defaults, session: session)
                let sut = Container.RESTService(configuration)

                _ = try await sut.request(url, method: method, body: nil) { request in
                    var request = request
                    request.method = .trace
                    for change in changes {
                        request.headerFields[change.name] = change.value
                    }
                    return request
                }.execute()

                let sent = try #require(session.receivedRequests.first)
                for key in modelKeys {
                    let name = try #require(HTTPField.Name(key))
                    let actual = sent.headerFields[name]
                    #expect(actual == expected[key])
                }
            }
        }
    }
}
