// The examples of the "Decoding and encoding content" article, verbatim, so the article cannot
// drift from the code. PropertyListContent conforms here, outside RESTServiceContent, as a consumer's
// format would.

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Logging
import RESTService
import RESTServiceContent
import RESTServiceTestSupport
import Testing
import URLMacro

// Decoding and encoding content, Decoding a response: from here to the end of `user(at:from:)`.
/// A user, as the API describes one.
struct User: Codable, Equatable, Sendable {
    let id: Int
    let name: String
}

/// The user at `url`.
func user(at url: URL, from client: any RESTService) async throws -> User {
    try await client.get(url)
        .decode(type: User.self, decoder: JSONDecoder())
        .execute()
}

// Decoding and encoding content, When the content isn't decoded: from here to the end of
// `userIfAny(at:from:)`.
/// Why a user couldn't be read.
struct UnreadableUser: Error {
    let reason: DecodingError
}

/// The user at `url`, or `nil` when the server answers with no content.
func userIfAny(at url: URL, from client: any RESTService) async throws -> User? {
    do {
        return try await client.get(url)
            .decode(type: User.self, decoder: JSONDecoder())
            .execute()
    } catch ContentDecodingError.noContent {
        return nil
    } catch ContentDecodingError.decodingFailed(let error as DecodingError) {
        throw UnreadableUser(reason: error)
    }
}

// Decoding and encoding content, Decoding outputs in a map: from here to the end of
// `users(at:from:)`.
/// Every user the API lists at `url`, a page at a time.
func users(at url: URL, from client: any RESTService) -> any AsyncSequence<[User], any Error> {
    Pages(startingAt: url) { page in client.get(page) }
        .map { try JSONDecoder().decode([User].self, from: $0) }
}

// Decoding and encoding content, Encoding a request's body: from here to the end of
// `create(_:at:with:)`.
/// Creates `user` at `url`, giving the user the server stored.
func create(_ user: User, at url: URL, with client: any RESTService) async throws -> User {
    try await client.post(url, body: user, encoder: JSONEncoder())
        .decode(type: User.self, decoder: JSONDecoder())
        .execute()
}

// Decoding and encoding content, Adding a format: from here to the end of `PropertyListContent`.
/// Property lists, labeled `application/x-plist`, read and written by Foundation's coders.
struct PropertyListContent: ContentDecoder, ContentEncoder {
    // A literal that follows the media type grammar, so the force try can't fire.
    let mediaType = try! MediaType(type: "application", subtype: "x-plist")

    func canDecode(_ mediaType: MediaType) -> Bool {
        mediaType.type.lowercased() == "application" && mediaType.subtype.lowercased() == "x-plist"
    }

    func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        try PropertyListDecoder().decode(type, from: data)
    }

    func encode<T: Encodable>(_ value: T) throws -> Data {
        try PropertyListEncoder().encode(value)
    }
}

// Decoding and encoding content, Adding a format: from here to the end of `update(_:at:with:)`.
/// An app's settings, kept as a property list.
struct Settings: Codable, Equatable, Sendable {
    let theme: String
}

/// Replaces the settings at `url` with `settings`, giving the settings the server stored.
func update(_ settings: Settings, at url: URL, with client: any RESTService) async throws -> Settings {
    try await client.put(url, body: settings, encoder: PropertyListContent())
        .decode(type: Settings.self, decoder: PropertyListContent())
        .execute()
}

@Suite("Article examples: decoding and encoding content", .timeLimit(.minutes(1)))
struct DecodingAndEncodingContentExamplesTests {
    @Test("user decodes a 200's JSON, labeled with a charset")
    func userDecodes() async throws {
        try await withTestContainer {
            let url = #URL("https://api.example.com/users/1")
            let body = Data(#"{"id":1,"name":"Ada"}"#.utf8)
            let expected = User(id: 1, name: "Ada")
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(headerFields: [.contentType: "application/json; charset=utf-8"], body: body)))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let client = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            let actual = try await user(at: url, from: client)

            #expect(actual == expected)
        }
    }

    @Test("userIfAny gives nil for a 204")
    func userIfAnyGivesNilForNoContent() async throws {
        try await withTestContainer {
            let url = #URL("https://api.example.com/users/2")
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(status: .noContent)))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let client = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            let actual = try await userIfAny(at: url, from: client)

            #expect(actual == nil)
        }
    }

    @Test("userIfAny throws UnreadableUser, carrying the DecodingError, for a member of the wrong type")
    func userIfAnyThrowsUnreadableUser() async throws {
        await withTestContainer {
            let url = #URL("https://api.example.com/users/3")
            let body = Data(#"{"id":3,"name":null}"#.utf8)
            let expectedKey: String = "name"
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(headerFields: [.contentType: "application/json"], body: body)))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let client = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            let actual = await #expect(throws: UnreadableUser.self) { try await userIfAny(at: url, from: client) }

            guard case .valueNotFound(_, let context) = actual?.reason else {
                Issue.record("Expected valueNotFound, got \(String(describing: actual?.reason))")
                return
            }
            #expect(context.codingPath.map(\.stringValue) == [expectedKey])
        }
    }

    @Test("users decodes every page's JSON, following the Link field's next page")
    func usersDecodesPages() async throws {
        try await withTestContainer {
            let first = #URL("https://api.example.com/users")
            let second = #URL("https://api.example.com/users?page=2")
            let link: String = #"<https://api.example.com/users?page=2>; rel="next""#
            let expected: [[User]] = [[User(id: 1, name: "Ada")], [User(id: 2, name: "Grace")]]
            let session = URLSession.stubbed(
                NetworkStub(first, respond: StubbedResponse(headerFields: [.contentType: "application/json", WebLinks.fieldName: link], body: Data(#"[{"id":1,"name":"Ada"}]"#.utf8))),
                NetworkStub(second, respond: StubbedResponse(headerFields: [.contentType: "application/json"], body: Data(#"[{"id":2,"name":"Grace"}]"#.utf8)))
            )
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let client = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            var actual: [[User]] = []
            for try await page in users(at: first, from: client) {
                actual.append(page)
            }

            #expect(actual == expected)
        }
    }

    @Test("users throws unsupportedMediaType for a page labeled text/html, as the operator would")
    func usersRefusesHTMLPage() async throws {
        try await withTestContainer {
            let url = #URL("https://api.example.com/users-html")
            let expectedMediaType = try MediaType("text/html")
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(headerFields: [.contentType: "text/html"], body: Data("<html></html>".utf8))))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let client = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            let actual = await #expect(throws: ContentDecodingError.self) {
                for try await _ in users(at: url, from: client) {}
            }

            guard case .unsupportedMediaType(let mediaType) = actual else {
                Issue.record("Expected unsupportedMediaType, got \(String(describing: actual))")
                return
            }
            #expect(mediaType == expectedMediaType)
        }
    }

    @Test("create posts the user as JSON, labeled application/json, and decodes the server's answer")
    func createPostsJSON() async throws {
        try await withTestContainer {
            let url = #URL("https://api.example.com/users")
            let newUser = User(id: 0, name: "Grace")
            let stored = Data(#"{"id":7,"name":"Grace"}"#.utf8)
            let expected = User(id: 7, name: "Grace")
            let expectedSent: [User] = [newUser]
            let expectedContentTypes: [String?] = ["application/json"]
            let session = URLSession.stubbed(
                NetworkStub(url, method: .post, respond: StubbedResponse(status: .created, headerFields: [.contentType: "application/json"], body: stored))
            )
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let client = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            let actual = try await create(newUser, at: url, with: client)

            #expect(actual == expected)
            #expect(try session.receivedBodies.map { try JSONDecoder().decode(User.self, from: $0) } == expectedSent)
            #expect(session.receivedRequests.map { $0.headerFields[.contentType] } == expectedContentTypes)
        }
    }

    @Test("update puts a property list, labeled application/x-plist, and decodes the server's property list")
    func updatePutsPropertyList() async throws {
        try await withTestContainer {
            let url = #URL("https://api.example.com/settings")
            let settings = Settings(theme: "dark")
            let storedSettings = Settings(theme: "dark-high-contrast")
            let stored = try PropertyListEncoder().encode(storedSettings)
            let expectedSent: [Settings] = [settings]
            let expectedContentTypes: [String?] = ["application/x-plist"]
            let session = URLSession.stubbed(
                NetworkStub(url, method: .put, respond: StubbedResponse(headerFields: [.contentType: "application/x-plist"], body: stored))
            )
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let client = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            let actual = try await update(settings, at: url, with: client)

            #expect(actual == storedSettings)
            #expect(try session.receivedBodies.map { try PropertyListDecoder().decode(Settings.self, from: $0) } == expectedSent)
            #expect(session.receivedRequests.map { $0.headerFields[.contentType] } == expectedContentTypes)
        }
    }

    @Test("update throws unsupportedMediaType for a JSON answer, as the property list format doesn't read JSON")
    func updateRefusesJSON() async throws {
        await withTestContainer {
            let url = #URL("https://api.example.com/settings")
            let settings = Settings(theme: "dark")
            let expectedMediaType: MediaType = .applicationJSON
            let session = URLSession.stubbed(
                NetworkStub(url, method: .put, respond: StubbedResponse(headerFields: [.contentType: "application/json"], body: Data(#"{"theme":"dark"}"#.utf8)))
            )
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let client = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            let actual = await #expect(throws: ContentDecodingError.self) { try await update(settings, at: url, with: client) }

            guard case .unsupportedMediaType(let mediaType) = actual else {
                Issue.record("Expected unsupportedMediaType, got \(String(describing: actual))")
                return
            }
            #expect(mediaType == expectedMediaType)
        }
    }
}
