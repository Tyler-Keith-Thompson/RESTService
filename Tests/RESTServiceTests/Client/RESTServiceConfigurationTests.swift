import Afluent
import DependencyInjection
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import HTTPTypes
import Logging
import Mockable
import RESTService
import RESTServiceTestSupport
import RESTServiceURLSession
import Testing
import URLMacro

@Suite("RESTService: configuration", .timeLimit(.minutes(1)))
struct RESTServiceConfigurationTests {
    @Test("A configuration made with only a transport has no base URL, no header fields and that transport")
    func transportOnlyConfiguration() {
        let expectedHeaderFields: HTTPFields = [:]
        let expectedTransport = MockRESTServiceTransport()

        let actual = RESTServiceConfiguration(transport: expectedTransport)

        #expect(actual.baseURL == nil)
        #expect(actual.headerFields == expectedHeaderFields)
        #expect(actual.transport as? MockRESTServiceTransport === expectedTransport)
    }

    @Test("A client sends through the transport in its configuration")
    func clientSendsThroughConfiguredTransport() async throws {
        try await withTestContainer {
            let url = #URL("https://api.example.com/users")
            let response = RESTServiceResponse(data: Data(), response: HTTPResponse(status: .ok), url: url)
            let transport = MockRESTServiceTransport()
            given(transport)
                .send(.any, body: .any)
                .willReturn(response)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

            _ = try await sut.get(url).execute()

            verify(transport).send(.any, body: .any).called(.once)
        }
    }

    @Test("A relative path resolves against the configured base URL")
    func relativePathResolvesAgainstBase() async throws {
        try await withTestContainer {
            let baseURL = #URL("https://api.example.com/v1/")
            let url = #URL("users")
            let expected = #URL("https://api.example.com/v1/users")
            let expectedURLs: [String] = [expected.absoluteString]
            let session = URLSession.stubbed(NetworkStub(expected, respond: StubbedResponse()))
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(baseURL: baseURL, session: session)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            _ = try await sut.get(url).execute()

            let actual: [String] = session.receivedRequests.map { "\($0.scheme ?? "")://\($0.authority ?? "")\($0.path ?? "")" }
            #expect(actual == expectedURLs)
        }
    }

    @Test("A nested relative path resolves below a base URL that ends in a slash")
    func nestedPathResolvesBelowBase() async throws {
        try await withTestContainer {
            let baseURL = #URL("https://api.example.com/v1/")
            let url = #URL("users/42/posts")
            let expected = #URL("https://api.example.com/v1/users/42/posts")
            let expectedURLs: [String] = [expected.absoluteString]
            let session = URLSession.stubbed(NetworkStub(expected, respond: StubbedResponse()))
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(baseURL: baseURL, session: session)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            _ = try await sut.get(url).execute()

            let actual: [String] = session.receivedRequests.map { "\($0.scheme ?? "")://\($0.authority ?? "")\($0.path ?? "")" }
            #expect(actual == expectedURLs)
        }
    }

    @Test("A base URL without a trailing slash loses its last path segment, as RFC 3986 resolves it")
    func baseWithoutTrailingSlashDropsLastSegment() async throws {
        try await withTestContainer {
            let baseURL = #URL("https://api.example.com/v1")
            let url = #URL("users")
            let expected = #URL("https://api.example.com/users")
            let expectedURLs: [String] = [expected.absoluteString]
            let session = URLSession.stubbed(NetworkStub(expected, respond: StubbedResponse()))
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(baseURL: baseURL, session: session)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            _ = try await sut.get(url).execute()

            let actual: [String] = session.receivedRequests.map { "\($0.scheme ?? "")://\($0.authority ?? "")\($0.path ?? "")" }
            #expect(actual == expectedURLs)
        }
    }

    @Test("A relative path starting with a slash replaces the base URL's whole path")
    func absolutePathReplacesBasePath() async throws {
        try await withTestContainer {
            let baseURL = #URL("https://api.example.com/v1/")
            let url = #URL("/status")
            let expected = #URL("https://api.example.com/status")
            let expectedURLs: [String] = [expected.absoluteString]
            let session = URLSession.stubbed(NetworkStub(expected, respond: StubbedResponse()))
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(baseURL: baseURL, session: session)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            _ = try await sut.get(url).execute()

            let actual: [String] = session.receivedRequests.map { "\($0.scheme ?? "")://\($0.authority ?? "")\($0.path ?? "")" }
            #expect(actual == expectedURLs)
        }
    }

    @Test("A relative URL's query is kept when it resolves against the base URL")
    func relativeQueryIsKept() async throws {
        try await withTestContainer {
            let baseURL = #URL("https://api.example.com/v1/")
            let url = #URL("users?page=2&sort=name")
            let expected = #URL("https://api.example.com/v1/users?page=2&sort=name")
            let expectedURLs: [String] = [expected.absoluteString]
            let session = URLSession.stubbed(NetworkStub(expected, respond: StubbedResponse()))
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(baseURL: baseURL, session: session)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            _ = try await sut.get(url).execute()

            let actual: [String] = session.receivedRequests.map { "\($0.scheme ?? "")://\($0.authority ?? "")\($0.path ?? "")" }
            #expect(actual == expectedURLs)
        }
    }

    @Test("A URL with a scheme is sent as it is, whatever the base URL")
    func absoluteURLIgnoresBase() async throws {
        try await withTestContainer {
            let baseURL = #URL("https://api.example.com/v1/")
            let url = #URL("https://other.example.com/users")
            let expectedURLs: [String] = [url.absoluteString]
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse()))
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(baseURL: baseURL, session: session)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            _ = try await sut.get(url).execute()

            let actual: [String] = session.receivedRequests.map { "\($0.scheme ?? "")://\($0.authority ?? "")\($0.path ?? "")" }
            #expect(actual == expectedURLs)
        }
    }

    @Test("A relative URL starting with two slashes takes the base URL's scheme alone")
    func networkPathTakesBaseScheme() async throws {
        try await withTestContainer {
            let baseURL = #URL("https://api.example.com/v1/")
            let url = #URL("//cdn.example.com/logo.png")
            let expected = #URL("https://cdn.example.com/logo.png")
            let expectedURLs: [String] = [expected.absoluteString]
            let session = URLSession.stubbed(NetworkStub(expected, respond: StubbedResponse()))
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(baseURL: baseURL, session: session)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            _ = try await sut.get(url).execute()

            let actual: [String] = session.receivedRequests.map { "\($0.scheme ?? "")://\($0.authority ?? "")\($0.path ?? "")" }
            #expect(actual == expectedURLs)
        }
    }

    @Test("A URL with a scheme or two slashes has its dot segments removed before it is sent, as RFC 3986 §5.2.2 says", arguments: [
        (#URL("https://other.example.com/a/../users"), #URL("https://other.example.com/users")),
        (#URL("//cdn.example.com/x/./y/../logo.png"), #URL("https://cdn.example.com/x/logo.png")),
    ])
    func dotSegmentsRemovedWithSchemeOrAuthority(url: URL, expected: URL) async throws {
        try await withTestContainer {
            let baseURL = #URL("https://api.example.com/v1/")
            let expectedURLs: [String] = [expected.absoluteString]
            let session = URLSession.stubbed(NetworkStub(expected, respond: StubbedResponse()))
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(baseURL: baseURL, session: session)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            _ = try await sut.get(url).execute()

            let actual: [String] = session.receivedRequests.map { "\($0.scheme ?? "")://\($0.authority ?? "")\($0.path ?? "")" }
            #expect(actual == expectedURLs)
        }
    }

    @Test("A relative URL with no base URL configured throws invalidRequest and sends nothing")
    func relativeURLWithoutBaseThrows() async throws {
        await withTestContainer {
            let url = #URL("users")
            let anyURL = #URL("https://api.example.com/users")
            let expectedReceived: [HTTPRequest] = []
            let session = URLSession.stubbed(NetworkStub(anyURL, respond: StubbedResponse()))
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(session: session)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            func get() async throws {
                _ = try await sut.get(url).execute()
            }

            await #expect(throws: RESTServiceError.invalidRequest) { try await get() }

            #expect(session.receivedRequests == expectedReceived)
        }
    }

    @Test("The configured header fields are sent with a request")
    func defaultHeaderFieldsAreSent() async throws {
        try await withTestContainer {
            let url = #URL("https://api.example.com/users")
            let clientName = try #require(HTTPField.Name("X-Client"))
            let expectedAccept: String = "application/json"
            let expectedClient: String = "weather/1.0"
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse()))
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(
                headerFields: [.accept: expectedAccept, clientName: expectedClient],
                session: session
            )
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            _ = try await sut.get(url).execute()

            let actual = try #require(session.receivedRequests.first)
            #expect(actual.headerFields[.accept] == expectedAccept)
            #expect(actual.headerFields[clientName] == expectedClient)
        }
    }

    @Test("A per-request header field with a configured field's name replaces it")
    func perRequestFieldOverridesDefault() async throws {
        try await withTestContainer {
            let url = #URL("https://api.example.com/users")
            let expectedAccept: [String] = ["text/plain"]
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse()))
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(headerFields: [.accept: "application/json"], session: session)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            _ = try await sut.get(url) {
                var request = $0
                request.headerFields[.accept] = "text/plain"
                return request
            }.execute()

            let actual = try #require(session.receivedRequests.first)
            #expect(actual.headerFields[values: .accept] == expectedAccept)
        }
    }

    @Test("A configured header field the request modifier removes isn't sent")
    func removedDefaultIsNotSent() async throws {
        try await withTestContainer {
            let url = #URL("https://api.example.com/users")
            let clientName = try #require(HTTPField.Name("X-Client"))
            let expectedAccept: String = "application/json"
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse()))
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(
                headerFields: [.accept: expectedAccept, clientName: "weather/1.0"],
                session: session
            )
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            _ = try await sut.get(url) { request in
                var request = request
                request.headerFields[clientName] = nil
                return request
            }.execute()

            let actual = try #require(session.receivedRequests.first)
            #expect(actual.headerFields[clientName] == nil)
            #expect(actual.headerFields[.accept] == expectedAccept)
        }
    }

    @Test("The configured header fields are sent with every method that can be sent but TRACE")
    func defaultsApplyToEveryMethod() async throws {
        try await withTestContainer {
            let url = #URL("https://api.example.com/users")
            let methods: [HTTPRequest.Method] = [
                .get, .head, .post, .put, .patch, .delete, .options, try #require(HTTPRequest.Method("PURGE")),
            ]
            let expectedAccept: [String?] = methods.map { _ in "application/json" }
            let expectedMethods = methods
            let session = URLSession.stubbed(
                NetworkStub(url, method: methods[0], respond: StubbedResponse()),
                NetworkStub(url, method: methods[1], respond: StubbedResponse()),
                NetworkStub(url, method: methods[2], respond: StubbedResponse()),
                NetworkStub(url, method: methods[3], respond: StubbedResponse()),
                NetworkStub(url, method: methods[4], respond: StubbedResponse()),
                NetworkStub(url, method: methods[5], respond: StubbedResponse()),
                NetworkStub(url, method: methods[6], respond: StubbedResponse()),
                NetworkStub(url, method: methods[7], respond: StubbedResponse())
            )
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(headerFields: [.accept: "application/json"], session: session)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            for method in methods {
                _ = try await sut.request(url, method: method, body: nil).execute()
            }

            #expect(session.receivedRequests.map(\.method) == expectedMethods)
            #expect(session.receivedRequests.map { $0.headerFields[.accept] } == expectedAccept)
        }
    }

    @Test("A retry starts again from the configured header fields, not from the fields the modifier returned before")
    func retryStartsFromDefaults() async throws {
        try await withTestContainer {
            let url = #URL("https://api.example.com/users")
            let traceName = try #require(HTTPField.Name("X-Trace"))
            let expectedTraces: [String?] = ["root.child", "root.child"]
            let session = URLSession.stubbed(
                NetworkStub(url, fail: URLError(.badServerResponse)),
                NetworkStub(url, respond: StubbedResponse())
            )
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(headerFields: [traceName: "root"], session: session)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            _ = try await sut
                .get(url) {
                    var request = $0
                    request.headerFields[traceName] = ($0.headerFields[traceName] ?? "") + ".child"
                    return request
                }
                .retry(1)
                .execute()

            #expect(session.receivedRequests.map { $0.headerFields[traceName] } == expectedTraces)
        }
    }

    @Test("Two clients built side by side with different configurations send to their own sessions with their own defaults")
    func twoClientsKeepTheirConfigurations() async throws {
        try await withTestContainer {
            let weatherURL = #URL("https://weather.example.com/v2/forecast")
            let mapsURL = #URL("https://maps.example.com/tiles/1")
            let clientName = try #require(HTTPField.Name("X-Client"))
            let expectedWeatherURLs: [String] = [weatherURL.absoluteString]
            let expectedMapsURLs: [String] = [mapsURL.absoluteString]
            let expectedWeatherClients: [String?] = ["weather"]
            let expectedMapsClients: [String?] = ["maps"]
            let weatherSession = URLSession.stubbed(NetworkStub(weatherURL, respond: StubbedResponse()))
            let mapsSession = URLSession.stubbed(NetworkStub(mapsURL, respond: StubbedResponse()))
            Container.RESTServiceURLSessionTransport.useProduction()
            let weatherConfiguration = RESTServiceConfiguration(
                baseURL: #URL("https://weather.example.com/v2/"),
                headerFields: [clientName: "weather"],
                session: weatherSession
            )
            let mapsConfiguration = RESTServiceConfiguration(
                baseURL: #URL("https://maps.example.com/tiles/"),
                headerFields: [clientName: "maps"],
                session: mapsSession
            )
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let weatherClient = Container.RESTService(weatherConfiguration)
            let mapsClient = Container.RESTService(mapsConfiguration)
            let forecast = #URL("forecast")
            let tile = #URL("1")

            _ = try await weatherClient.get(forecast).execute()
            _ = try await mapsClient.get(tile).execute()

            let actualWeatherURLs: [String] = weatherSession.receivedRequests.map { "\($0.scheme ?? "")://\($0.authority ?? "")\($0.path ?? "")" }
            #expect(actualWeatherURLs == expectedWeatherURLs)
            #expect(weatherSession.receivedRequests.map { $0.headerFields[clientName] } == expectedWeatherClients)
            let actualMapsURLs: [String] = mapsSession.receivedRequests.map { "\($0.scheme ?? "")://\($0.authority ?? "")\($0.path ?? "")" }
            #expect(actualMapsURLs == expectedMapsURLs)
            #expect(mapsSession.receivedRequests.map { $0.headerFields[clientName] } == expectedMapsClients)
        }
    }

    @Test("An absolute URL to another origin than the base URL's gets none of the configured header fields")
    func crossOriginAbsoluteURLGetsNoDefaults() async throws {
        try await withTestContainer {
            let baseURL = #URL("https://api.example.com/v1/")
            let url = #URL("https://evil.example.com/x")
            let expectedAuthorization: [String?] = [nil]
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse()))
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(baseURL: baseURL, headerFields: [.authorization: "Bearer secret"], session: session)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            _ = try await sut.get(url).execute()

            #expect(session.receivedRequests.map { $0.headerFields[.authorization] } == expectedAuthorization)
        }
    }

    @Test("A // reference to another host gets none of the configured header fields")
    func networkPathToAnotherHostGetsNoDefaults() async throws {
        try await withTestContainer {
            let baseURL = #URL("https://api.example.com/v1/")
            let url = #URL("//evil.example.com/x")
            let resolved = #URL("https://evil.example.com/x")
            let expectedAuthorization: [String?] = [nil]
            let session = URLSession.stubbed(NetworkStub(resolved, respond: StubbedResponse()))
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(baseURL: baseURL, headerFields: [.authorization: "Bearer secret"], session: session)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            _ = try await sut.get(url).execute()

            #expect(session.receivedRequests.map { $0.headerFields[.authorization] } == expectedAuthorization)
        }
    }

    @Test("An absolute URL to the base URL's origin, its default port written out and its host in capitals, gets the configured header fields")
    func sameOriginAbsoluteURLGetsDefaults() async throws {
        try await withTestContainer {
            let baseURL = #URL("https://api.example.com/v1/")
            let url = #URL("https://API.example.com:443/status")
            let expectedAuthorization: [String?] = ["Bearer secret"]
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse()))
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(baseURL: baseURL, headerFields: [.authorization: "Bearer secret"], session: session)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            _ = try await sut.get(url).execute()

            #expect(session.receivedRequests.map { $0.headerFields[.authorization] } == expectedAuthorization)
        }
    }

    @Test("Another port is another origin, so it gets none of the configured header fields")
    func otherPortGetsNoDefaults() async throws {
        try await withTestContainer {
            let baseURL = #URL("https://api.example.com/v1/")
            let url = #URL("https://api.example.com:8443/status")
            let expectedAuthorization: [String?] = [nil]
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse()))
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(baseURL: baseURL, headerFields: [.authorization: "Bearer secret"], session: session)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            _ = try await sut.get(url).execute()

            #expect(session.receivedRequests.map { $0.headerFields[.authorization] } == expectedAuthorization)
        }
    }

    // RFC 6454 §4: "Let uri-scheme be the scheme component of the URI, converted to lowercase."
    // RFC 3986 §6.2.2.2: URIs that percent-encode unreserved characters "should be normalized by
    // decoding any percent-encoded octet that corresponds to an unreserved character", and
    // §6.2.2.1: "the hexadecimal digits within a percent-encoding triplet (e.g., "%3a" versus
    // "%3A") are case-insensitive". §6.2.3: "an explicit ":port", for which the port is empty or
    // the default for the scheme, is equivalent to one where the port and its ":" delimiter are
    // elided".
    @Test("A URL whose scheme is in capitals, whose host percent-encodes unreserved characters, or whose port is empty has the base URL's origin and gets the configured header fields", arguments: [
        "HTTPS://api.example.com/x",
        "https://%61pi.example.com/x",
        "https://api.exa%6dple.com/x",
        "https://api.exa%6Dple.com/x",
        "https://api.example.com:/x",
    ])
    func equivalentSpellingOfTheBaseOriginGetsDefaults(url: String) async throws {
        try await withTestContainer {
            let baseURL = #URL("https://api.example.com/")
            let url = try #require(URL(string: url))
            let normalized = #URL("https://api.example.com/x")
            let expectedAuthorization: [String?] = ["Bearer secret"]
            // On Linux, swift-http-types rebuilds the request's URL through URLComponents, which
            // drops an empty port's ":", so that request arrives for the normalized URL.
            let session = URLSession.stubbed(
                NetworkStub(url, respond: StubbedResponse()),
                NetworkStub(normalized, respond: StubbedResponse())
            )
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(baseURL: baseURL, headerFields: [.authorization: "Bearer secret"], session: session)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            _ = try await sut.get(url).execute()

            #expect(session.receivedRequests.map { $0.headerFields[.authorization] } == expectedAuthorization)
        }
    }

    // RFC 6454 §5: "the two origins are the same if, and only if, they have identical schemes,
    // hosts, and ports."
    @Test("Another scheme or port than the base URL's is another origin, so it gets none of the configured header fields", arguments: [
        "http://api.example.com/x",
        "https://api.example.com:444/x",
    ])
    func otherSchemeOrPortGetsNoDefaults(url: String) async throws {
        try await withTestContainer {
            let baseURL = #URL("https://api.example.com/")
            let url = try #require(URL(string: url))
            let expectedAuthorization: [String?] = [nil]
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse()))
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(baseURL: baseURL, headerFields: [.authorization: "Bearer secret"], session: session)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            _ = try await sut.get(url).execute()

            #expect(session.receivedRequests.map { $0.headerFields[.authorization] } == expectedAuthorization)
        }
    }

    @Test("With no base URL, the configured header fields go to every host")
    func noBaseSendsDefaultsEverywhere() async throws {
        try await withTestContainer {
            let firstURL = #URL("https://api.example.com/users")
            let secondURL = #URL("https://other.example.org:8080/users")
            let expectedAuthorization: [String?] = ["Bearer secret", "Bearer secret"]
            let session = URLSession.stubbed(
                NetworkStub(firstURL, respond: StubbedResponse()),
                NetworkStub(secondURL, respond: StubbedResponse())
            )
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(headerFields: [.authorization: "Bearer secret"], session: session)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            _ = try await sut.get(firstURL).execute()
            _ = try await sut.get(secondURL).execute()

            #expect(session.receivedRequests.map { $0.headerFields[.authorization] } == expectedAuthorization)
        }
    }

    @Test("A URL made relative to a relative URL of its own keeps that part when it resolves against the base URL")
    func relativeToRelativeKeepsItsOwnBase() async throws {
        try await withTestContainer {
            let baseURL = #URL("https://api.example.com/v1/")
            let url = try #require(URL(string: "b", relativeTo: #URL("a/")))
            let expected = #URL("https://api.example.com/v1/a/b")
            let expectedURLs: [String] = [expected.absoluteString]
            let session = URLSession.stubbed(NetworkStub(expected, respond: StubbedResponse()))
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(baseURL: baseURL, session: session)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            _ = try await sut.get(url).execute()

            let actual: [String] = session.receivedRequests.map { "\($0.scheme ?? "")://\($0.authority ?? "")\($0.path ?? "")" }
            #expect(actual == expectedURLs)
        }
    }

    @Test("The base URL's own query is dropped when a relative path resolves against it")
    func baseQueryIsDropped() async throws {
        try await withTestContainer {
            let baseURL = #URL("https://api.example.com/v1/?key=1")
            let url = #URL("users")
            let expected = #URL("https://api.example.com/v1/users")
            let expectedURLs: [String] = [expected.absoluteString]
            let session = URLSession.stubbed(NetworkStub(expected, respond: StubbedResponse()))
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(baseURL: baseURL, session: session)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            _ = try await sut.get(url).execute()

            let actual: [String] = session.receivedRequests.map { "\($0.scheme ?? "")://\($0.authority ?? "")\($0.path ?? "")" }
            #expect(actual == expectedURLs)
        }
    }

    @Test("A relative path with a query of its own drops the base URL's query for it")
    func referenceQueryReplacesBaseQuery() async throws {
        try await withTestContainer {
            let baseURL = #URL("https://api.example.com/v1/items?page=2")
            let url = #URL("users?q=1")
            let expected = #URL("https://api.example.com/v1/users?q=1")
            let expectedTargets: [String] = ["https://api.example.com/v1/users?q=1"]
            let session = URLSession.stubbed(NetworkStub(expected, respond: StubbedResponse()))
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(baseURL: baseURL, session: session)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            _ = try await sut.get(url).execute()

            let actual: [String] = session.receivedRequests.map { "\($0.scheme ?? "")://\($0.authority ?? "")\($0.path ?? "")" }
            #expect(actual == expectedTargets)
        }
    }

    @Test("A fragment-only reference keeps the base URL's path and query, and its fragment isn't sent")
    func fragmentOnlyKeepsBaseQuery() async throws {
        try await withTestContainer {
            let baseURL = #URL("https://api.example.com/v1/items?page=2")
            let url = #URL("#section")
            let expected = #URL("https://api.example.com/v1/items?page=2")
            let expectedTargets: [String] = ["https://api.example.com/v1/items?page=2"]
            let session = URLSession.stubbed(NetworkStub(expected, respond: StubbedResponse()))
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(baseURL: baseURL, session: session)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            _ = try await sut.get(url).execute()

            let actual: [String] = session.receivedRequests.map { "\($0.scheme ?? "")://\($0.authority ?? "")\($0.path ?? "")" }
            #expect(actual == expectedTargets)
        }
    }

    @Test("A relative path starting with ../ climbs out of the base URL's directory")
    func dotDotClimbsOutOfBase() async throws {
        try await withTestContainer {
            let baseURL = #URL("https://api.example.com/v1/users/")
            let url = #URL("../status")
            let expected = #URL("https://api.example.com/v1/status")
            let expectedURLs: [String] = [expected.absoluteString]
            let session = URLSession.stubbed(NetworkStub(expected, respond: StubbedResponse()))
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(baseURL: baseURL, session: session)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            _ = try await sut.get(url).execute()

            let actual: [String] = session.receivedRequests.map { "\($0.scheme ?? "")://\($0.authority ?? "")\($0.path ?? "")" }
            #expect(actual == expectedURLs)
        }
    }

    @Test("A query-only reference keeps the base URL's whole path")
    func queryOnlyKeepsBasePath() async throws {
        try await withTestContainer {
            let baseURL = #URL("https://api.example.com/v1/users")
            let url = #URL("?q=1")
            let expected = #URL("https://api.example.com/v1/users?q=1")
            let expectedURLs: [String] = [expected.absoluteString]
            let session = URLSession.stubbed(NetworkStub(expected, respond: StubbedResponse()))
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(baseURL: baseURL, session: session)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            _ = try await sut.get(url).execute()

            let actual: [String] = session.receivedRequests.map { "\($0.scheme ?? "")://\($0.authority ?? "")\($0.path ?? "")" }
            #expect(actual == expectedURLs)
        }
    }

    @Test("A relative path resolves below a base URL with an empty path")
    func emptyBasePath() async throws {
        try await withTestContainer {
            let baseURL = #URL("http://localhost:8080")
            let url = #URL("users")
            let expected = #URL("http://localhost:8080/users")
            let expectedURLs: [String] = [expected.absoluteString]
            let session = URLSession.stubbed(NetworkStub(expected, respond: StubbedResponse()))
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(baseURL: baseURL, session: session)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            _ = try await sut.get(url).execute()

            let actual: [String] = session.receivedRequests.map { "\($0.scheme ?? "")://\($0.authority ?? "")\($0.path ?? "")" }
            #expect(actual == expectedURLs)
        }
    }

    @Test("A relative URL resolved against a base URL without a scheme throws invalidRequest and sends nothing")
    func baseWithoutSchemeThrows() async throws {
        await withTestContainer {
            let baseURL = #URL("api.example.com/v1/")
            let url = #URL("users")
            let anyURL = #URL("https://api.example.com/v1/users")
            let expectedReceived: [HTTPRequest] = []
            let session = URLSession.stubbed(NetworkStub(anyURL, respond: StubbedResponse()))
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(baseURL: baseURL, session: session)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            func get() async throws {
                _ = try await sut.get(url).execute()
            }

            await #expect(throws: RESTServiceError.invalidRequest) { try await get() }

            #expect(session.receivedRequests == expectedReceived)
        }
    }

    @Test("A relative URL resolved against a base URL with a scheme but no host throws invalidRequest and sends nothing")
    func baseWithoutHostThrows() async throws {
        await withTestContainer {
            let baseURL = #URL("https:///v1/")
            let url = #URL("users")
            let anyURL = #URL("https://api.example.com/v1/users")
            let expectedReceived: [HTTPRequest] = []
            let session = URLSession.stubbed(NetworkStub(anyURL, respond: StubbedResponse()))
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(baseURL: baseURL, session: session)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            func get() async throws {
                _ = try await sut.get(url).execute()
            }

            await #expect(throws: RESTServiceError.invalidRequest) { try await get() }

            #expect(session.receivedRequests == expectedReceived)
        }
    }

    @Test("A configured field with several values is replaced whole when the modifier sets its name")
    func severalDefaultValuesOverridden() async throws {
        try await withTestContainer {
            let url = #URL("https://api.example.com/users")
            let expectedAccept: [String] = ["text/plain"]
            var defaults = HTTPFields()
            defaults.append(HTTPField(name: .accept, value: "application/json"))
            defaults.append(HTTPField(name: .accept, value: "application/xml"))
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse()))
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(headerFields: defaults, session: session)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            _ = try await sut.get(url) {
                var request = $0
                request.headerFields[.accept] = "text/plain"
                return request
            }.execute()

            let actual = try #require(session.receivedRequests.first)
            #expect(actual.headerFields[values: .accept] == expectedAccept)
        }
    }
}
