// The User-Agent a background session's uploads and downloads carry (RFC 9110 §10.1.5), read from
// the request the stand-in session's URLProtocol stub receives: RESTService by default, the
// configuration's userAgent, the request modifier's, and none with a userAgent of nil or one the
// modifier removes. The stub sees the request as the session is handed it, so the User-Agent the
// system adds to a request without one isn't here.

#if canImport(Darwin)
import DependencyInjection
import Foundation
import HTTPTypes
import Logging
import RESTServiceTestSupport
import RESTServiceURLSession
import Testing
import URLMacro

@Suite("RESTServiceBackgroundSession: User-Agent", .timeLimit(.minutes(1)))
struct RESTServiceBackgroundSessionUserAgentTests {
    @Test("A background upload carries User-Agent: RESTService by default")
    func uploadCarriesDefaultUserAgent() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/uploads")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let file = directory.appendingPathComponent("recording.bin")
            try Data("recording".utf8).write(to: file)
            let expected: [[String]] = [["RESTService"]]
            let stubs = [NetworkStub(url, method: .post, respond: StubbedResponse(status: .created))]
            let (sessions, making) = AsyncStream.makeStream(of: URLSession.self)
            Container.RESTServiceBackgroundSession.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceBackgroundURLSession.register {
                { _, delegate in
                    let session = URLSession.stubbed(stubs, delegate: delegate)
                    making.yield(session)
                    return session
                }
            }
            let sut = Container.RESTServiceBackgroundSession(try BackgroundSessionConfiguration(.background(withIdentifier: UUID().uuidString)))
            var made = sessions.makeAsyncIterator()
            let session = try #require(await made.next())
            defer { session.finishTasksAndInvalidate() }

            _ = try await sut.upload(url, fromFile: file).execute()

            let actual = session.receivedRequests.map { $0.headerFields[values: .userAgent] }
            #expect(actual == expected)
        }
    }

    @Test("A background download carries User-Agent: RESTService by default")
    func downloadCarriesDefaultUserAgent() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/export")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let destination = directory.appendingPathComponent("export.csv")
            let expected: [[String]] = [["RESTService"]]
            let stubs = [NetworkStub(url, respond: StubbedResponse(body: Data("first,second".utf8)))]
            let (sessions, making) = AsyncStream.makeStream(of: URLSession.self)
            Container.RESTServiceBackgroundSession.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceBackgroundURLSession.register {
                { _, delegate in
                    let session = URLSession.stubbed(stubs, delegate: delegate)
                    making.yield(session)
                    return session
                }
            }
            let sut = Container.RESTServiceBackgroundSession(try BackgroundSessionConfiguration(.background(withIdentifier: UUID().uuidString)))
            var made = sessions.makeAsyncIterator()
            let session = try #require(await made.next())
            defer { session.finishTasksAndInvalidate() }

            _ = try await sut.download(url, to: destination).execute()

            let actual = session.receivedRequests.map { $0.headerFields[values: .userAgent] }
            #expect(actual == expected)
        }
    }

    @Test("A configuration's userAgent is sent with a background upload in place of the library's")
    func uploadCarriesConfiguredUserAgent() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/uploads")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let file = directory.appendingPathComponent("recording.bin")
            try Data("recording".utf8).write(to: file)
            let userAgent = try UserAgent(Product(name: "Recorder", version: "3.1"), [.comment("iOS 18.1")])
            let expected: [[String]] = [["Recorder/3.1 (iOS 18.1)"]]
            let stubs = [NetworkStub(url, method: .post, respond: StubbedResponse(status: .created))]
            let (sessions, making) = AsyncStream.makeStream(of: URLSession.self)
            Container.RESTServiceBackgroundSession.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceBackgroundURLSession.register {
                { _, delegate in
                    let session = URLSession.stubbed(stubs, delegate: delegate)
                    making.yield(session)
                    return session
                }
            }
            let configuration = try BackgroundSessionConfiguration(.background(withIdentifier: UUID().uuidString), userAgent: userAgent)
            let sut = Container.RESTServiceBackgroundSession(configuration)
            var made = sessions.makeAsyncIterator()
            let session = try #require(await made.next())
            defer { session.finishTasksAndInvalidate() }

            _ = try await sut.upload(url, fromFile: file).execute()

            let actual = session.receivedRequests.map { $0.headerFields[values: .userAgent] }
            #expect(actual == expected)
        }
    }

    @Test("A configuration's userAgent is sent with a background download in place of the library's")
    func downloadCarriesConfiguredUserAgent() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/export")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let destination = directory.appendingPathComponent("export.csv")
            let userAgent = try UserAgent(Product(name: "Recorder", version: "3.1"), [.comment("iOS 18.1")])
            let expected: [[String]] = [["Recorder/3.1 (iOS 18.1)"]]
            let stubs = [NetworkStub(url, respond: StubbedResponse(body: Data("first,second".utf8)))]
            let (sessions, making) = AsyncStream.makeStream(of: URLSession.self)
            Container.RESTServiceBackgroundSession.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceBackgroundURLSession.register {
                { _, delegate in
                    let session = URLSession.stubbed(stubs, delegate: delegate)
                    making.yield(session)
                    return session
                }
            }
            let configuration = try BackgroundSessionConfiguration(.background(withIdentifier: UUID().uuidString), userAgent: userAgent)
            let sut = Container.RESTServiceBackgroundSession(configuration)
            var made = sessions.makeAsyncIterator()
            let session = try #require(await made.next())
            defer { session.finishTasksAndInvalidate() }

            _ = try await sut.download(url, to: destination).execute()

            let actual = session.receivedRequests.map { $0.headerFields[values: .userAgent] }
            #expect(actual == expected)
        }
    }

    @Test("A User-Agent the request modifier sets is sent with a background upload in place of the configuration's")
    func uploadModifierUserAgentReplacesDefault() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/uploads")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let file = directory.appendingPathComponent("recording.bin")
            try Data("recording".utf8).write(to: file)
            let userAgent = try UserAgent(Product(name: "Recorder", version: "3.1"))
            let expected: [[String]] = [["Recorder/3.1"]]
            let stubs = [NetworkStub(url, method: .post, respond: StubbedResponse(status: .created))]
            let (sessions, making) = AsyncStream.makeStream(of: URLSession.self)
            Container.RESTServiceBackgroundSession.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceBackgroundURLSession.register {
                { _, delegate in
                    let session = URLSession.stubbed(stubs, delegate: delegate)
                    making.yield(session)
                    return session
                }
            }
            let sut = Container.RESTServiceBackgroundSession(try BackgroundSessionConfiguration(.background(withIdentifier: UUID().uuidString)))
            var made = sessions.makeAsyncIterator()
            let session = try #require(await made.next())
            defer { session.finishTasksAndInvalidate() }

            _ = try await sut.upload(url, method: .post, fromFile: file) { request in
                var request = request
                request.headerFields.setValue(userAgent)
                return request
            }.execute()

            let actual = session.receivedRequests.map { $0.headerFields[values: .userAgent] }
            #expect(actual == expected)
        }
    }

    @Test("A User-Agent the request modifier sets is sent with a background download in place of the configuration's")
    func downloadModifierUserAgentReplacesDefault() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/export")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let destination = directory.appendingPathComponent("export.csv")
            let userAgent = try UserAgent(Product(name: "Recorder", version: "3.1"))
            let expected: [[String]] = [["Recorder/3.1"]]
            let stubs = [NetworkStub(url, respond: StubbedResponse(body: Data("first,second".utf8)))]
            let (sessions, making) = AsyncStream.makeStream(of: URLSession.self)
            Container.RESTServiceBackgroundSession.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceBackgroundURLSession.register {
                { _, delegate in
                    let session = URLSession.stubbed(stubs, delegate: delegate)
                    making.yield(session)
                    return session
                }
            }
            let sut = Container.RESTServiceBackgroundSession(try BackgroundSessionConfiguration(.background(withIdentifier: UUID().uuidString)))
            var made = sessions.makeAsyncIterator()
            let session = try #require(await made.next())
            defer { session.finishTasksAndInvalidate() }

            _ = try await sut.download(url, method: .get, to: destination) { request in
                var request = request
                request.headerFields.setValue(userAgent)
                return request
            }.execute()

            let actual = session.receivedRequests.map { $0.headerFields[values: .userAgent] }
            #expect(actual == expected)
        }
    }

    @Test("A User-Agent the request modifier removes isn't sent with a background upload")
    func uploadModifierRemovesUserAgent() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/uploads")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let file = directory.appendingPathComponent("recording.bin")
            try Data("recording".utf8).write(to: file)
            let expected: [[String]] = [[]]
            let stubs = [NetworkStub(url, method: .post, respond: StubbedResponse(status: .created))]
            let (sessions, making) = AsyncStream.makeStream(of: URLSession.self)
            Container.RESTServiceBackgroundSession.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceBackgroundURLSession.register {
                { _, delegate in
                    let session = URLSession.stubbed(stubs, delegate: delegate)
                    making.yield(session)
                    return session
                }
            }
            let sut = Container.RESTServiceBackgroundSession(try BackgroundSessionConfiguration(.background(withIdentifier: UUID().uuidString)))
            var made = sessions.makeAsyncIterator()
            let session = try #require(await made.next())
            defer { session.finishTasksAndInvalidate() }

            _ = try await sut.upload(url, method: .post, fromFile: file) { request in
                var request = request
                request.headerFields[.userAgent] = nil
                return request
            }.execute()

            let actual = session.receivedRequests.map { $0.headerFields[values: .userAgent] }
            #expect(actual == expected)
        }
    }

    @Test("A User-Agent the request modifier removes isn't sent with a background download")
    func downloadModifierRemovesUserAgent() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/export")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let destination = directory.appendingPathComponent("export.csv")
            let expected: [[String]] = [[]]
            let stubs = [NetworkStub(url, respond: StubbedResponse(body: Data("first,second".utf8)))]
            let (sessions, making) = AsyncStream.makeStream(of: URLSession.self)
            Container.RESTServiceBackgroundSession.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceBackgroundURLSession.register {
                { _, delegate in
                    let session = URLSession.stubbed(stubs, delegate: delegate)
                    making.yield(session)
                    return session
                }
            }
            let sut = Container.RESTServiceBackgroundSession(try BackgroundSessionConfiguration(.background(withIdentifier: UUID().uuidString)))
            var made = sessions.makeAsyncIterator()
            let session = try #require(await made.next())
            defer { session.finishTasksAndInvalidate() }

            _ = try await sut.download(url, method: .get, to: destination) { request in
                var request = request
                request.headerFields[.userAgent] = nil
                return request
            }.execute()

            let actual = session.receivedRequests.map { $0.headerFields[values: .userAgent] }
            #expect(actual == expected)
        }
    }

    @Test("With no userAgent, a background upload hands the session a request with no User-Agent")
    func uploadWithoutUserAgentSendsNone() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/uploads")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let file = directory.appendingPathComponent("recording.bin")
            try Data("recording".utf8).write(to: file)
            let expected: [[String]] = [[]]
            let stubs = [NetworkStub(url, method: .post, respond: StubbedResponse(status: .created))]
            let (sessions, making) = AsyncStream.makeStream(of: URLSession.self)
            Container.RESTServiceBackgroundSession.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceBackgroundURLSession.register {
                { _, delegate in
                    let session = URLSession.stubbed(stubs, delegate: delegate)
                    making.yield(session)
                    return session
                }
            }
            let configuration = try BackgroundSessionConfiguration(.background(withIdentifier: UUID().uuidString), userAgent: nil)
            let sut = Container.RESTServiceBackgroundSession(configuration)
            var made = sessions.makeAsyncIterator()
            let session = try #require(await made.next())
            defer { session.finishTasksAndInvalidate() }

            _ = try await sut.upload(url, fromFile: file).execute()

            let actual = session.receivedRequests.map { $0.headerFields[values: .userAgent] }
            #expect(actual == expected)
        }
    }

    @Test("With no userAgent, a background download hands the session a request with no User-Agent")
    func downloadWithoutUserAgentSendsNone() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/export")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let destination = directory.appendingPathComponent("export.csv")
            let expected: [[String]] = [[]]
            let stubs = [NetworkStub(url, respond: StubbedResponse(body: Data("first,second".utf8)))]
            let (sessions, making) = AsyncStream.makeStream(of: URLSession.self)
            Container.RESTServiceBackgroundSession.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceBackgroundURLSession.register {
                { _, delegate in
                    let session = URLSession.stubbed(stubs, delegate: delegate)
                    making.yield(session)
                    return session
                }
            }
            let configuration = try BackgroundSessionConfiguration(.background(withIdentifier: UUID().uuidString), userAgent: nil)
            let sut = Container.RESTServiceBackgroundSession(configuration)
            var made = sessions.makeAsyncIterator()
            let session = try #require(await made.next())
            defer { session.finishTasksAndInvalidate() }

            _ = try await sut.download(url, to: destination).execute()

            let actual = session.receivedRequests.map { $0.headerFields[values: .userAgent] }
            #expect(actual == expected)
        }
    }
}
#endif
