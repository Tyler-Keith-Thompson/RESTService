// RFC 6750 §5.3 over the production client and a mocked transport: bearer credentials, in either
// authorization field, typed or set as text, in any case, aren't sent to an http URL unless its
// host is a loopback host, and go to https, a loopback host and a Unix domain socket as before.

import Afluent
import DependencyInjection
import Foundation
import HTTPTypes
import Logging
import Mockable
import RESTService
import Testing
import URLMacro

@Suite("RESTService: bearer credentials need transport security", .timeLimit(.minutes(1)))
struct RESTServiceBearerTransportSecurityTests {
    @Test("Bearer credentials to an http URL that isn't a loopback host throw invalidRequest, and nothing is sent (RFC 6750 §5.3)", arguments: [
        (#URL("http://example.com/users"), "Authorization", "Bearer mF_9.B5f-4.1JqM"),
        (#URL("http://example.com/users"), "Authorization", "bearer mF_9.B5f-4.1JqM"),
        (#URL("http://example.com/users"), "Authorization", "BEARER mF_9.B5f-4.1JqM"),
        (#URL("HTTP://example.com/users"), "Authorization", "Bearer mF_9.B5f-4.1JqM"),
        (#URL("http://example.com/users"), "Proxy-Authorization", "Bearer mF_9.B5f-4.1JqM"),
        (#URL("http://10.0.0.1/users"), "Authorization", "Bearer mF_9.B5f-4.1JqM"),
        (#URL("http://127.example.com/users"), "Authorization", "Bearer mF_9.B5f-4.1JqM"),
        (#URL("http://localhost.example.com/users"), "Authorization", "Bearer mF_9.B5f-4.1JqM"),
        (#URL("http://[::2]/users"), "Authorization", "Bearer mF_9.B5f-4.1JqM"),
    ])
    func bearerOverHTTPThrows(url: URL, fieldName: String, value: String) async throws {
        try await withTestContainer {
            let name = try #require(HTTPField.Name(fieldName))
            let expected = RESTServiceError.invalidRequest
            let transport = MockRESTServiceTransport()
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

            func execute() async throws {
                _ = try await sut.get(url) { request in
                    var request = request
                    request.headerFields[name] = value
                    return request
                }.execute()
            }

            await #expect(throws: expected) { try await execute() }
            verify(transport).send(.any, body: .any).called(.never)
        }
    }

    @Test("Typed bearer credentials in the configuration's header fields to an http URL throw invalidRequest, and nothing is sent (RFC 6750 §5.3)")
    func typedBearerInConfigurationOverHTTPThrows() async throws {
        try await withTestContainer {
            let url = #URL("http://example.com/users")
            let expected = RESTServiceError.invalidRequest
            var headerFields = HTTPFields()
            headerFields.setValue(Authorization(try .bearer("mF_9.B5f-4.1JqM")))
            let transport = MockRESTServiceTransport()
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(headerFields: headerFields, transport: transport))

            func execute() async throws {
                _ = try await sut.get(url).execute()
            }

            await #expect(throws: expected) { try await execute() }
            verify(transport).send(.any, body: .any).called(.never)
        }
    }

    @Test("Bearer credentials go to https, a loopback host and a Unix domain socket (RFC 6750 §5.3)", arguments: [
        #URL("https://example.com/users"),
        #URL("http://localhost:8080/users"),
        #URL("http://LocalHost./users"),
        #URL("http://api.localhost/users"),
        #URL("http://127.0.0.1/users"),
        #URL("http://127.1.2.3:9/users"),
        #URL("http://[::1]:8080/users"),
        #URL("http://user@127.0.0.1/users"),
        #URL("http+unix://%2Ftmp%2Fservice.sock/users"),
    ])
    func bearerWithTransportSecurityIsSent(url: URL) async throws {
        try await withTestContainer {
            let response = RESTServiceResponse(data: Data(), response: HTTPResponse(status: .noContent), url: url)
            let transport = MockRESTServiceTransport()
            given(transport)
                .send(.any, body: .any)
                .willReturn(response)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

            _ = try await sut.get(url) { request in
                var request = request
                request.headerFields.setValue(Authorization(try .bearer("mF_9.B5f-4.1JqM")))
                return request
            }.execute()

            verify(transport).send(.any, body: .any).called(.once)
        }
    }

    @Test("Other credentials, and a scheme that only starts with Bearer, still go to an http URL")
    func otherCredentialsOverHTTPAreSent() async throws {
        try await withTestContainer {
            let url = #URL("http://example.com/users")
            let response = RESTServiceResponse(data: Data(), response: HTTPResponse(status: .noContent), url: url)
            let transport = MockRESTServiceTransport()
            given(transport)
                .send(.any, body: .any)
                .willReturn(response)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

            _ = try await sut.get(url) { request in
                var request = request
                request.headerFields[.authorization] = "Basic QWxhZGRpbjpvcGVuIHNlc2FtZQ=="
                request.headerFields[.proxyAuthorization] = "BearerToken abc"
                return request
            }.execute()

            verify(transport).send(.any, body: .any).called(.once)
        }
    }
}
