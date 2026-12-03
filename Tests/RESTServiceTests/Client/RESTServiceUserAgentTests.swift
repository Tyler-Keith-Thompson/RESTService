// The User-Agent the client sends (RFC 9110 §10.1.5), over the production client and a mocked
// transport: the configuration's userAgent goes with every request, to any origin and with any
// method, unless the configuration's header fields give one or the request modifier changes it,
// and no User-Agent goes when it is nil. Buffered, streamed, file and event-stream requests are
// built alike. The transports' own suites pin what reaches a server.

import Afluent
import DependencyInjection
import Foundation
import HTTPTypes
import Logging
import Mockable
import RESTService
import Synchronization
import Testing
import URLMacro

@Suite("RESTService: User-Agent", .timeLimit(.minutes(1)))
struct RESTServiceUserAgentTests {
    @Test("The library's User-Agent is the product RESTService with no version")
    func restServiceUserAgent() throws {
        let expectedProduct = try Product(name: "RESTService")
        let expectedRest: [ProductOrComment] = []
        let expectedFieldValue: String = "RESTService"

        let actual = UserAgent.restService

        #expect(actual.product == expectedProduct)
        #expect(actual.rest == expectedRest)
        #expect(actual.fieldValue == expectedFieldValue)
    }

    @Test("A configuration's userAgent is the library's unless it is given one")
    func configurationDefaultsToLibraryUserAgent() throws {
        let expectedDefault: UserAgent? = .restService
        let expectedGiven: UserAgent? = try UserAgent(Product(name: "Weather", version: "2.4"))
        let expectedNone: UserAgent? = nil
        let transport = MockRESTServiceTransport()

        let actualDefault = RESTServiceConfiguration(transport: transport).userAgent
        let actualGiven = RESTServiceConfiguration(userAgent: expectedGiven, transport: transport).userAgent
        let actualNone = RESTServiceConfiguration(userAgent: nil, transport: transport).userAgent

        #expect(actualDefault == expectedDefault)
        #expect(actualGiven == expectedGiven)
        #expect(actualNone == expectedNone)
    }

    @Test("A request carries User-Agent: RESTService by default")
    func defaultUserAgentIsSent() async throws {
        try await withTestContainer {
            let url = #URL("https://api.example.com/users")
            let expected: String = "RESTService"
            let transport = MockRESTServiceTransport()
            given(transport)
                .send(.any, body: .any)
                .willReturn(RESTServiceResponse(data: Data(), response: HTTPResponse(status: .ok), url: url))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

            _ = try await sut.get(url).execute()

            verify(transport).send(.matching { $0.headerFields[.userAgent] == expected }, body: .any).called(.once)
        }
    }

    @Test("A request to another origin than the base URL's, which gets none of the configured header fields, still carries the User-Agent")
    func userAgentGoesToAnotherOrigin() async throws {
        try await withTestContainer {
            let baseURL = #URL("https://api.example.com/v1/")
            let url = #URL("https://cdn.example.com/avatar.png")
            let expectedUserAgent: String = "RESTService"
            let transport = MockRESTServiceTransport()
            given(transport)
                .send(.any, body: .any)
                .willReturn(RESTServiceResponse(data: Data(), response: HTTPResponse(status: .ok), url: url))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let configuration = RESTServiceConfiguration(baseURL: baseURL, headerFields: [.authorization: "Bearer secret"], transport: transport)
            let sut = Container.RESTService(configuration)

            _ = try await sut.get(url).execute()

            verify(transport)
                .send(.matching { $0.headerFields[.userAgent] == expectedUserAgent && $0.headerFields[.authorization] == nil }, body: .any)
                .called(.once)
        }
    }

    @Test("A TRACE, which gets none of the configured header fields, still carries the User-Agent")
    func traceCarriesUserAgent() async throws {
        try await withTestContainer {
            let url = #URL("https://api.example.com/users")
            let expectedUserAgent: String = "RESTService"
            let transport = MockRESTServiceTransport()
            given(transport)
                .send(.any, body: .any)
                .willReturn(RESTServiceResponse(data: Data(), response: HTTPResponse(status: .ok), url: url))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(headerFields: [.authorization: "Bearer secret"], transport: transport))

            _ = try await sut.trace(url).execute()

            verify(transport)
                .send(.matching { $0.method == .trace && $0.headerFields[.userAgent] == expectedUserAgent && $0.headerFields[.authorization] == nil }, body: .any)
                .called(.once)
        }
    }

    @Test("A modifier that turns a GET into a TRACE has the configured header fields removed but keeps the User-Agent")
    func modifierTurningGetIntoTraceKeepsUserAgent() async throws {
        try await withTestContainer {
            let url = #URL("https://api.example.com/users")
            let expectedUserAgent: String = "RESTService"
            let transport = MockRESTServiceTransport()
            given(transport)
                .send(.any, body: .any)
                .willReturn(RESTServiceResponse(data: Data(), response: HTTPResponse(status: .ok), url: url))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(headerFields: [.authorization: "Bearer secret"], transport: transport))

            _ = try await sut.get(url) {
                var request = $0
                request.method = .trace
                return request
            }.execute()

            verify(transport)
                .send(.matching { $0.method == .trace && $0.headerFields[.userAgent] == expectedUserAgent && $0.headerFields[.authorization] == nil }, body: .any)
                .called(.once)
        }
    }

    @Test("A configuration's userAgent is sent in place of the library's")
    func configuredUserAgentIsSent() async throws {
        try await withTestContainer {
            let url = #URL("https://api.example.com/users")
            let userAgent = try UserAgent(Product(name: "Weather", version: "2.4"), [.comment("iOS 18.1")])
            let expected: String = "Weather/2.4 (iOS 18.1)"
            let transport = MockRESTServiceTransport()
            given(transport)
                .send(.any, body: .any)
                .willReturn(RESTServiceResponse(data: Data(), response: HTTPResponse(status: .ok), url: url))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(userAgent: userAgent, transport: transport))

            _ = try await sut.get(url).execute()

            verify(transport).send(.matching { $0.headerFields[.userAgent] == expected }, body: .any).called(.once)
        }
    }

    @Test("A User-Agent in the configured header fields wins over the configuration's userAgent")
    func headerFieldsUserAgentWins() async throws {
        try await withTestContainer {
            let url = #URL("https://api.example.com/users")
            let expected: [String] = ["Weather/2.4"]
            let actual = Mutex<[String]>([])
            let transport = MockRESTServiceTransport()
            given(transport)
                .send(.any, body: .any)
                .willProduce { request, _ in
                    actual.withLock { $0 = request.headerFields[values: .userAgent] }
                    return RESTServiceResponse(data: Data(), response: HTTPResponse(status: .ok), url: url)
                }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(headerFields: [.userAgent: "Weather/2.4"], transport: transport))

            _ = try await sut.get(url).execute()

            #expect(actual.withLock { $0 } == expected)
        }
    }

    @Test("A request whose configured header fields give a User-Agent but don't go with it, to another origin, carries the configuration's userAgent")
    func userAgentStandsInForHeaderFieldsElsewhere() async throws {
        try await withTestContainer {
            let baseURL = #URL("https://api.example.com/v1/")
            let url = #URL("https://cdn.example.com/avatar.png")
            let expected: String = "RESTService"
            let transport = MockRESTServiceTransport()
            given(transport)
                .send(.any, body: .any)
                .willReturn(RESTServiceResponse(data: Data(), response: HTTPResponse(status: .ok), url: url))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(baseURL: baseURL, headerFields: [.userAgent: "Weather/2.4"], transport: transport))

            _ = try await sut.get(url).execute()

            verify(transport).send(.matching { $0.headerFields[.userAgent] == expected }, body: .any).called(.once)
        }
    }

    @Test("With no userAgent, a request carries no User-Agent")
    func noUserAgentSendsNone() async throws {
        try await withTestContainer {
            let url = #URL("https://api.example.com/users")
            let transport = MockRESTServiceTransport()
            given(transport)
                .send(.any, body: .any)
                .willReturn(RESTServiceResponse(data: Data(), response: HTTPResponse(status: .ok), url: url))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(userAgent: nil, transport: transport))

            _ = try await sut.get(url).execute()

            verify(transport).send(.matching { $0.headerFields[.userAgent] == nil }, body: .any).called(.once)
        }
    }

    @Test("The request modifier receives the User-Agent, and one it sets replaces it")
    func modifierReplacesUserAgent() async throws {
        try await withTestContainer {
            let url = #URL("https://api.example.com/users")
            let expectedSeen: String? = "RESTService"
            let expected: [String] = ["Weather/2.4"]
            let seen = Mutex<String?>(nil)
            let actual = Mutex<[String]>([])
            let transport = MockRESTServiceTransport()
            given(transport)
                .send(.any, body: .any)
                .willProduce { request, _ in
                    actual.withLock { $0 = request.headerFields[values: .userAgent] }
                    return RESTServiceResponse(data: Data(), response: HTTPResponse(status: .ok), url: url)
                }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

            _ = try await sut.get(url) {
                var request = $0
                seen.withLock { $0 = request.headerFields[.userAgent] }
                request.headerFields.setValue(try UserAgent(Product(name: "Weather", version: "2.4")))
                return request
            }.execute()

            #expect(seen.withLock { $0 } == expectedSeen)
            #expect(actual.withLock { $0 } == expected)
        }
    }

    @Test("A User-Agent the request modifier removes isn't sent")
    func modifierRemovesUserAgent() async throws {
        try await withTestContainer {
            let url = #URL("https://api.example.com/users")
            let transport = MockRESTServiceTransport()
            given(transport)
                .send(.any, body: .any)
                .willReturn(RESTServiceResponse(data: Data(), response: HTTPResponse(status: .ok), url: url))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

            _ = try await sut.get(url) {
                var request = $0
                request.headerFields[.userAgent] = nil
                return request
            }.execute()

            verify(transport).send(.matching { $0.headerFields[.userAgent] == nil }, body: .any).called(.once)
        }
    }

    @Test("A streamed request carries the User-Agent")
    func streamRequestCarriesUserAgent() async throws {
        try await withTestContainer {
            let url = #URL("https://api.example.com/export")
            let expected: String = "RESTService"
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willProduce { _, _ in RESTServiceStreamedResponse(response: HTTPResponse(status: .ok), body: HTTPBody(), url: url) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

            _ = try await sut.streamRequest(url) { _ in }.execute()

            verify(transport).stream(.matching { $0.headerFields[.userAgent] == expected }, body: .any).called(.once)
        }
    }

    @Test("A download carries the User-Agent")
    func downloadCarriesUserAgent() async throws {
        try await withTestContainer {
            let url = #URL("https://api.example.com/export")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let destination = directory.appendingPathComponent("export.csv")
            let expected: String = "RESTService"
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willProduce { _, _ in RESTServiceStreamedResponse(response: HTTPResponse(status: .ok), body: HTTPBody(Data("a,b".utf8)), url: url) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

            _ = try await sut.download(url, to: destination).execute()

            verify(transport).stream(.matching { $0.headerFields[.userAgent] == expected }, body: .any).called(.once)
        }
    }

    @Test("An upload carries the User-Agent")
    func uploadCarriesUserAgent() async throws {
        try await withTestContainer {
            let url = #URL("https://api.example.com/uploads")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let file = directory.appendingPathComponent("recording.bin")
            try Data("recording".utf8).write(to: file)
            let expected: String = "RESTService"
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willProduce { _, _ in RESTServiceStreamedResponse(response: HTTPResponse(status: .created), body: HTTPBody(), url: url) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

            _ = try await sut.upload(url, fromFile: file).execute()

            verify(transport).stream(.matching { $0.headerFields[.userAgent] == expected }, body: .any).called(.once)
        }
    }

    @Test("A server-sent events request carries the User-Agent")
    func serverSentEventsCarryUserAgent() async throws {
        try await withTestContainer {
            let url = #URL("https://api.example.com/events")
            let expected: String = "RESTService"
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willProduce { _, _ in
                    RESTServiceStreamedResponse(response: HTTPResponse(status: .ok, headerFields: [.contentType: "text/event-stream"]), body: HTTPBody(), url: url)
                }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

            try await sut.serverSentEvents(url) { events in
                for try await _ in events {}
            }
            .execute()

            verify(transport).stream(.matching { $0.headerFields[.userAgent] == expected }, body: .any).called(.once)
        }
    }
}
