import Afluent
import DependencyInjection
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import HTTPTypes
import Logging
import RESTService
import RESTServiceTestSupport
import Testing
import URLMacro

@Suite("RESTService: methods", .timeLimit(.minutes(1)))
struct RESTServiceMethodTests {
    @Test("get sends a GET with no body")
    func get() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let expectedMethods: [HTTPRequest.Method] = [.get]
            let expectedBodies: [Data] = [Data()]
            let session = URLSession.stubbed(NetworkStub(url, method: .get, respond: StubbedResponse()))
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            _ = try await sut.get(url).execute()

            #expect(session.receivedRequests.map(\.method) == expectedMethods)
            #expect(session.receivedBodies == expectedBodies)
        }
    }

    @Test("head sends a HEAD")
    func head() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let expectedMethods: [HTTPRequest.Method] = [.head]
            let session = URLSession.stubbed(NetworkStub(url, method: .head, respond: StubbedResponse()))
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            _ = try await sut.head(url).execute()

            #expect(session.receivedRequests.map(\.method) == expectedMethods)
        }
    }

    @Test("A HEAD response has an empty body, even when the transport delivers one, and keeps its status and header fields")
    func headResponseHasNoBody() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/report.pdf")
            let expectedContentType: String = "application/pdf"
            let expectedContentLength: String = "1024"
            let fields: HTTPFields = [.contentType: expectedContentType, .contentLength: expectedContentLength]
            let expected = RESTServiceResponse(data: Data(), response: HTTPResponse(status: .ok), url: url)
            let session = URLSession.stubbed(
                NetworkStub(url, method: .head, respond: StubbedResponse(status: .ok, headerFields: fields, body: Data("not content".utf8)))
            )
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            let actual = try await sut.head(url).execute()

            #expect(actual.data == expected.data)
            #expect(actual.response.status == expected.response.status)
            #expect(actual.response.headerFields[.contentType] == expectedContentType)
            #expect(actual.response.headerFields[.contentLength] == expectedContentLength)
        }
    }

    @Test("A request modifier's method is the one sent, and a HEAD it makes has an empty body")
    func requestModifierMethod() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let expectedMethods: [HTTPRequest.Method] = [.head]
            let expectedBody = Data()
            let session = URLSession.stubbed(NetworkStub(url, method: .head, respond: StubbedResponse(body: Data("not content".utf8))))
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            let actual = try await sut.get(url) { request in
                var request = request
                request.method = .head
                return request
            }.execute()

            #expect(actual.data == expectedBody)
            #expect(session.receivedRequests.map(\.method) == expectedMethods)
        }
    }

    @Test("post sends a POST carrying the body")
    func post() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let body = Data(#"{"name":"Ada"}"#.utf8)
            let expectedMethods: [HTTPRequest.Method] = [.post]
            let expectedBodies: [Data] = [body]
            let session = URLSession.stubbed(NetworkStub(url, method: .post, respond: StubbedResponse(status: .created)))
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            _ = try await sut.post(url, body: body).execute()

            #expect(session.receivedRequests.map(\.method) == expectedMethods)
            #expect(session.receivedBodies == expectedBodies)
        }
    }

    @Test("put sends a PUT carrying the body")
    func put() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users/1")
            let body = Data(#"{"name":"Ada"}"#.utf8)
            let expectedMethods: [HTTPRequest.Method] = [.put]
            let expectedBodies: [Data] = [body]
            let session = URLSession.stubbed(NetworkStub(url, method: .put, respond: StubbedResponse()))
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            _ = try await sut.put(url, body: body).execute()

            #expect(session.receivedRequests.map(\.method) == expectedMethods)
            #expect(session.receivedBodies == expectedBodies)
        }
    }

    @Test("patch sends a PATCH carrying the body")
    func patch() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users/1")
            let body = Data(#"{"name":"Grace"}"#.utf8)
            let expectedMethods: [HTTPRequest.Method] = [.patch]
            let expectedBodies: [Data] = [body]
            let session = URLSession.stubbed(NetworkStub(url, method: .patch, respond: StubbedResponse()))
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            _ = try await sut.patch(url, body: body).execute()

            #expect(session.receivedRequests.map(\.method) == expectedMethods)
            #expect(session.receivedBodies == expectedBodies)
        }
    }

    @Test("delete sends a DELETE")
    func delete() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users/1")
            let expectedMethods: [HTTPRequest.Method] = [.delete]
            let session = URLSession.stubbed(NetworkStub(url, method: .delete, respond: StubbedResponse(status: .noContent)))
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            _ = try await sut.delete(url).execute()

            #expect(session.receivedRequests.map(\.method) == expectedMethods)
        }
    }

    @Test("options sends an OPTIONS")
    func options() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let expectedMethods: [HTTPRequest.Method] = [.options]
            let expectedAllow: String = "GET, POST"
            let session = URLSession.stubbed(
                NetworkStub(url, method: .options, respond: StubbedResponse(status: .noContent, headerFields: [.allow: expectedAllow]))
            )
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            let actual = try await sut.options(url).execute()

            #expect(session.receivedRequests.map(\.method) == expectedMethods)
            #expect(actual.response.headerFields[.allow] == expectedAllow)
        }
    }

    @Test("trace sends a TRACE")
    func trace() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let expectedMethods: [HTTPRequest.Method] = [.trace]
            let session = URLSession.stubbed(NetworkStub(url, method: .trace, respond: StubbedResponse()))
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            _ = try await sut.trace(url).execute()

            #expect(session.receivedRequests.map(\.method) == expectedMethods)
        }
    }

    @Test("A request with the CONNECT method throws invalidRequest, and nothing is sent")
    func requestWithConnectMethod() async throws {
        await withTestContainer {
            let url = #URL("https://proxy.example.com:8443/tunnel")
            let expected: RESTServiceError = .invalidRequest
            let expectedSent: Int = 0
            let session = URLSession.stubbed(NetworkStub(url, method: .connect, respond: StubbedResponse()))
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            func requestConnect() async throws {
                _ = try await sut.request(url, method: .connect, body: nil).execute()
            }

            await #expect(throws: expected) { try await requestConnect() }

            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("A request modifier that turns a GET into a CONNECT throws invalidRequest, and nothing is sent")
    func requestModifierMakesConnect() async throws {
        await withTestContainer {
            let url = #URL("https://proxy.example.com:8443/tunnel")
            let expected: RESTServiceError = .invalidRequest
            let expectedSent: Int = 0
            let session = URLSession.stubbed(
                NetworkStub(url, method: .get, respond: StubbedResponse()),
                NetworkStub(url, method: .connect, respond: StubbedResponse())
            )
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            func getMadeConnect() async throws {
                _ = try await sut.get(url) { request in
                    var request = request
                    request.method = .connect
                    return request
                }.execute()
            }

            await #expect(throws: expected) { try await getMadeConnect() }

            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("A CONNECT request runs the request modifier, whose error arrives unchanged")
    func connectRequestModifierError() async throws {
        struct ModifierFailure: Error, Equatable {}
        await withTestContainer {
            let url = #URL("https://proxy.example.com:8443/tunnel")
            let expected = ModifierFailure()
            let expectedSent: Int = 0
            let session = URLSession.stubbed()
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            func connectFailingModifier() async throws {
                _ = try await sut.request(url, method: .connect, body: nil) { _ in throw ModifierFailure() }.execute()
            }

            await #expect(throws: expected) { try await connectFailingModifier() }

            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("An extension method reaches the server unchanged")
    func extensionMethod() async throws {
        try await withTestContainer {
            let url = #URL("https://cdn.example.com/assets/logo.png")
            let purge = try #require(HTTPRequest.Method("PURGE"))
            let expectedMethods: [String] = ["PURGE"]
            let session = URLSession.stubbed(NetworkStub(url, method: purge, respond: StubbedResponse()))
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            _ = try await sut.request(url, method: purge).execute()

            #expect(session.receivedRequests.map(\.method.rawValue) == expectedMethods)
        }
    }

    @Test("request sends its method carrying its body")
    func requestWithBody() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/calendars/work")
            let report = try #require(HTTPRequest.Method("REPORT"))
            let body = Data("<calendar-query/>".utf8)
            let expectedMethods: [HTTPRequest.Method] = [report]
            let expectedBodies: [Data] = [body]
            let session = URLSession.stubbed(NetworkStub(url, method: report, respond: StubbedResponse(status: .init(code: 207))))
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            _ = try await sut.request(url, method: report, body: body).execute()

            #expect(session.receivedRequests.map(\.method) == expectedMethods)
            #expect(session.receivedBodies == expectedBodies)
        }
    }

    @Test("A body-carrying method sends both the body and the request modifier's header fields")
    func bodyWithRequestModifier() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let body = Data(#"{"name":"Ada"}"#.utf8)
            let expectedContentType: String = "application/json"
            let expectedBodies: [Data] = [body]
            let session = URLSession.stubbed(NetworkStub(url, method: .post, respond: StubbedResponse(status: .created)))
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            _ = try await sut.post(url, body: body) {
                var request = $0
                request.headerFields[.contentType] = expectedContentType
                return request
            }.execute()

            #expect(session.receivedRequests.first?.headerFields[.contentType] == expectedContentType)
            #expect(session.receivedBodies == expectedBodies)
        }
    }

    @Test("A nil body and an empty body both send an empty body", arguments: [nil, Data()] as [Data?])
    func nilAndEmptyBody(body: Data?) async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let expectedMethods: [HTTPRequest.Method] = [.post]
            let expectedBodies: [Data] = [Data()]
            let session = URLSession.stubbed(NetworkStub(url, method: .post, respond: StubbedResponse()))
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            _ = try await sut.post(url, body: body).execute()

            #expect(session.receivedRequests.map(\.method) == expectedMethods)
            #expect(session.receivedBodies == expectedBodies)
        }
    }

    @Test("A one-byte body is sent whole")
    func oneByteBody() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let body = Data([0])
            let expectedBodies: [Data] = [body]
            let session = URLSession.stubbed(NetworkStub(url, method: .put, respond: StubbedResponse()))
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            _ = try await sut.put(url, body: body).execute()

            #expect(session.receivedBodies == expectedBodies)
        }
    }

    @Test("Each execution sends the body again")
    func bodyResentPerExecution() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/events")
            let body = Data("event".utf8)
            let expectedBodies: [Data] = [body, body]
            let session = URLSession.stubbed(NetworkStub(url, method: .post, respond: StubbedResponse()))
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)
            let work = sut.post(url, body: body)

            _ = try await work.execute()
            _ = try await work.execute()

            #expect(session.receivedBodies == expectedBodies)
        }
    }

    @Test("An OPTIONS request for * throws invalidRequest, and nothing is sent")
    func optionsAsterisk() async throws {
        await withTestContainer {
            let url = #URL("https://example.com")
            let expected: RESTServiceError = .invalidRequest
            let expectedSent: Int = 0
            let session = URLSession.stubbed()
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            func optionsForServer() async throws {
                _ = try await sut.options(url) { request in
                    var request = request
                    request.path = "*"
                    return request
                }.execute()
            }

            await #expect(throws: expected) { try await optionsForServer() }

            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("A request modifier that removes the path throws invalidRequest, and nothing is sent", arguments: [
        HTTPRequest.Method.get, .delete,
    ])
    func requestModifierRemovesPath(method: HTTPRequest.Method) async throws {
        await withTestContainer {
            let url = #URL("https://example.com/users")
            let expected: RESTServiceError = .invalidRequest
            let expectedSent: Int = 0
            let session = URLSession.stubbed()
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            func requestWithoutPath() async throws {
                _ = try await sut.request(url, method: method, body: nil) { request in
                    var request = request
                    request.path = nil
                    return request
                }.execute()
            }

            await #expect(throws: expected) { try await requestWithoutPath() }

            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("A request modifier that removes the authority throws invalidRequest, and nothing is sent", arguments: [
        HTTPRequest.Method.post, .delete,
    ])
    func requestModifierRemovesAuthority(method: HTTPRequest.Method) async throws {
        await withTestContainer {
            let url = #URL("https://example.com/users")
            let expected: RESTServiceError = .invalidRequest
            let expectedSent: Int = 0
            let session = URLSession.stubbed()
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            func requestWithoutAuthority() async throws {
                _ = try await sut.request(url, method: method, body: nil) { request in
                    var request = request
                    request.authority = nil
                    return request
                }.execute()
            }

            await #expect(throws: expected) { try await requestWithoutAuthority() }

            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("An extended CONNECT throws invalidRequest, and nothing is sent", arguments: ["websocket", "connect-udp"])
    func extendedConnect(extendedConnectProtocol: String) async throws {
        await withTestContainer {
            let url = #URL("https://example.com/chat")
            let expected: RESTServiceError = .invalidRequest
            let expectedSent: Int = 0
            let session = URLSession.stubbed(
                NetworkStub(url, method: .connect, respond: StubbedResponse()),
                NetworkStub(#URL("wss://example.com/chat"), method: .get, respond: StubbedResponse())
            )
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            func connectExtended() async throws {
                _ = try await sut.request(url, method: .connect, body: nil) { request in
                    var request = request
                    request.extendedConnectProtocol = extendedConnectProtocol
                    return request
                }.execute()
            }

            await #expect(throws: expected) { try await connectExtended() }

            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("A URL without a scheme throws invalidRequest for every method, and nothing is sent", arguments: [
        HTTPRequest.Method.get, .head, .post, .put, .patch, .delete, .options, .trace, .connect,
    ])
    func urlWithoutScheme(method: HTTPRequest.Method) async throws {
        await withTestContainer {
            let url = #URL("example.com/users")
            let expected: RESTServiceError = .invalidRequest
            let expectedSent: Int = 0
            let session = URLSession.stubbed()
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            func send() async throws {
                _ = try await sut.request(url, method: method, body: Data("body".utf8)).execute()
            }

            await #expect(throws: expected) { try await send() }

            #expect(session.receivedRequests.count == expectedSent)
        }
    }
}
