// RFC 9110 §9.3.7: "A client that generates an OPTIONS request containing content MUST send a
// valid Content-Type header field describing the representation media type." Checked on the
// request the modifier returns, over a mocked transport, so a refused request never reaches it.

import Afluent
import DependencyInjection
import Foundation
import Generators
import HTTPTypes
import Logging
import Mockable
import PropertyBased
import RESTService
import Sampling
import Testing
import URLMacro

@Suite("RESTService: OPTIONS", .timeLimit(.minutes(1)))
struct RESTServiceOptionsTests {
    @Test("An OPTIONS with content and no Content-Type throws invalidRequest and reaches no transport")
    func optionsWithContentAndNoContentTypeThrows() async throws {
        await withTestContainer {
            let url = #URL("https://example.com/users")
            let body = Data("content".utf8)
            let expected: RESTServiceError = .invalidRequest
            let transport = MockRESTServiceTransport()
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

            func send() async throws {
                _ = try await sut.request(url, method: .options, body: body).execute()
            }

            await #expect(throws: expected) { try await send() }
            verify(transport).send(.any, body: .any).called(.never)
        }
    }

    @Test("An OPTIONS with content and a Content-Type that isn't a media type throws invalidRequest and reaches no transport", arguments: [
        "not a media type", "text/", "/plain", "", "text/plain; charset",
    ])
    func optionsWithContentAndMalformedContentTypeThrows(contentType: String) async throws {
        await withTestContainer {
            let url = #URL("https://example.com/users")
            let body = Data("content".utf8)
            let expected: RESTServiceError = .invalidRequest
            let transport = MockRESTServiceTransport()
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

            func send() async throws {
                _ = try await sut.request(url, method: .options, body: body) {
                    var request = $0
                    request.headerFields[.contentType] = contentType
                    return request
                }.execute()
            }

            await #expect(throws: expected) { try await send() }
            verify(transport).send(.any, body: .any).called(.never)
        }
    }

    @Test("An OPTIONS with content and two Content-Type lines throws invalidRequest and reaches no transport, as Content-Type isn't a list")
    func optionsWithContentAndTwoContentTypesThrows() async throws {
        await withTestContainer {
            let url = #URL("https://example.com/users")
            let body = Data("content".utf8)
            let expected: RESTServiceError = .invalidRequest
            let transport = MockRESTServiceTransport()
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

            func send() async throws {
                _ = try await sut.request(url, method: .options, body: body) {
                    var request = $0
                    request.headerFields.append(HTTPField(name: .contentType, value: "application/json"))
                    request.headerFields.append(HTTPField(name: .contentType, value: "application/json"))
                    return request
                }.execute()
            }

            await #expect(throws: expected) { try await send() }
            verify(transport).send(.any, body: .any).called(.never)
        }
    }

    @Test("A request with content that the modifier turns into an OPTIONS without a Content-Type throws invalidRequest and reaches no transport")
    func modifierTurningPostIntoOptionsThrows() async throws {
        await withTestContainer {
            let url = #URL("https://example.com/users")
            let body = Data("content".utf8)
            let expected: RESTServiceError = .invalidRequest
            let transport = MockRESTServiceTransport()
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

            func send() async throws {
                _ = try await sut.request(url, method: .post, body: body) {
                    var request = $0
                    request.method = .options
                    return request
                }.execute()
            }

            await #expect(throws: expected) { try await send() }
            verify(transport).send(.any, body: .any).called(.never)
        }
    }

    @Test("An OPTIONS with no body, or an empty one, and no Content-Type is sent, as an empty body is no content", arguments: [Data?.none, Data()])
    func optionsWithoutContentIsSent(body: Data?) async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let expectedRequest = HTTPRequest(method: .options, scheme: "https", authority: "example.com", path: "/users", headerFields: [.userAgent: "RESTService"])
            let response = RESTServiceResponse(data: Data(), response: HTTPResponse(status: .noContent), url: url)
            let transport = MockRESTServiceTransport()
            given(transport)
                .send(.any, body: .any)
                .willReturn(response)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

            _ = try await sut.request(url, method: .options, body: body).execute()

            verify(transport).send(.value(expectedRequest), body: .value(body)).called(.once)
        }
    }

    @Test("An OPTIONS with content and a Content-Type the modifier sets to a media type is sent with its body")
    func optionsWithContentAndContentTypeIsSent() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let body = Data(#"{"probe":true}"#.utf8)
            let expectedRequest = HTTPRequest(
                method: .options,
                scheme: "https",
                authority: "example.com",
                path: "/users",
                headerFields: [.userAgent: "RESTService", .contentType: "application/json; charset=utf-8"]
            )
            let response = RESTServiceResponse(data: Data(), response: HTTPResponse(status: .noContent), url: url)
            let transport = MockRESTServiceTransport()
            given(transport)
                .send(.any, body: .any)
                .willReturn(response)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

            _ = try await sut.request(url, method: .options, body: body) {
                var request = $0
                request.headerFields[.contentType] = "application/json; charset=utf-8"
                return request
            }.execute()

            verify(transport).send(.value(expectedRequest), body: .value(body)).called(.once)
        }
    }

    @Test("A streamed OPTIONS whose body isn't known to be empty and that has no Content-Type throws invalidRequest and reaches no transport")
    func streamedOptionsWithBodyAndNoContentTypeThrows() async throws {
        await withTestContainer {
            let url = #URL("https://example.com/users")
            let expected: RESTServiceError = .invalidRequest
            let transport = MockRESTServiceTransport()
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))
            let body = HTTPBody(AsyncStream<ArraySlice<UInt8>> { $0.finish() }, length: .unknown)

            func execute() async throws {
                try await sut.streamRequest(url, method: .options, body: body) { _ in () }.execute()
            }

            await #expect(throws: expected) { try await execute() }
            verify(transport).stream(.any, body: .any).called(.never)
        }
    }

    @Test("A request reaches the transport unless it is an OPTIONS with content and no valid Content-Type, or a TRACE with content, whatever the method, body and Content-Type", .tags(.randomized))
    func contentRulesProperty() async throws {
        let methods: [HTTPRequest.Method] = [.options, .trace, .get, .post]
        let bodies: [Data?] = [nil, Data(), Data("a".utf8), Data("content".utf8)]
        // Each Content-Type the case may send, as its lines, beside whether it is a valid media type.
        let contentTypes: [(lines: [String], isValid: Bool)] = [
            ([], false),
            (["application/json"], true),
            (["text/plain; charset=utf-8"], true),
            (["application/problem+json"], true),
            (["not a media type"], false),
            (["text/"], false),
            ([""], false),
            (["text/plain", "text/html"], false),
        ]
        // propertyCheck draws only each case's seed, which a failure reports; the case's values come
        // from a SwiftPRNG generator with that seed, so the seed reproduces it on every platform, with
        // `seeds` set to `Gen<UInt64>.always(<seed>)`.
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })
        let url = #URL("https://example.com/users")
        await withTestContainer {
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }

            await propertyCheck(count: 200, input: seeds) { seed in
                var generator = Xoshiro256StarStar(seed: seed)
                let method = methods[generator.integer(in: 0 ..< methods.count)]
                let body = bodies[generator.integer(in: 0 ..< bodies.count)]
                let contentType = contentTypes[generator.integer(in: 0 ..< contentTypes.count)]
                // The naive reference: content is a non-empty body, and only TRACE and OPTIONS
                // restrict it.
                let hasContent = !(body ?? Data()).isEmpty
                let expectedSent = !hasContent || (method != .trace && (method != .options || contentType.isValid))
                let response = RESTServiceResponse(data: Data(), response: HTTPResponse(status: .noContent), url: url)
                let transport = MockRESTServiceTransport()
                given(transport)
                    .send(.any, body: .any)
                    .willReturn(response)
                let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

                let expectedError: RESTServiceError? = expectedSent ? nil : .invalidRequest

                var actual: RESTServiceError?
                do {
                    _ = try await sut.request(url, method: method, body: body) {
                        var request = $0
                        for line in contentType.lines {
                            request.headerFields.append(HTTPField(name: .contentType, value: line))
                        }
                        return request
                    }.execute()
                } catch let error as RESTServiceError {
                    actual = error
                }

                #expect(actual == expectedError)
                verify(transport).send(.any, body: .any).called(expectedSent ? .once : .never)
            }
        }
    }
}
