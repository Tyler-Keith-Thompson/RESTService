#if canImport(Darwin)
import DependencyInjection
import Foundation
import Logging
import RESTServiceTestSupport
import RESTServiceURLSession
import Testing

@Suite("BackgroundSessionConfiguration", .timeLimit(.minutes(1)))
struct BackgroundSessionConfigurationTests {
    @Test("A configuration with no identifier throws NotBackgroundConfiguration", arguments: [URLSessionConfiguration.default, .ephemeral])
    func configurationWithoutIdentifierThrows(configuration: URLSessionConfiguration) {
        let expected = NotBackgroundConfiguration()

        let actual = #expect(throws: NotBackgroundConfiguration.self) {
            try BackgroundSessionConfiguration(configuration)
        }

        #expect(actual == expected)
    }

    @Test("A background configuration keeps its identifier and the configuration it was made from")
    func keepsIdentifierAndConfiguration() throws {
        let expectedIdentifier: String = "com.example.uploads"
        let configuration = URLSessionConfiguration.background(withIdentifier: expectedIdentifier)

        let sut = try BackgroundSessionConfiguration(configuration)

        #expect(sut.identifier == expectedIdentifier)
        #expect(sut.sessionConfiguration === configuration)
    }

    @Test("Configurations are equal, and hash alike, exactly when their identifiers are, whatever else they set")
    func equalByIdentifier() throws {
        let cellular = URLSessionConfiguration.background(withIdentifier: "com.example.uploads")
        cellular.allowsCellularAccess = true
        let wifiOnly = URLSessionConfiguration.background(withIdentifier: "com.example.uploads")
        wifiOnly.allowsCellularAccess = false
        let other = URLSessionConfiguration.background(withIdentifier: "com.example.downloads")

        let sut = try BackgroundSessionConfiguration(cellular)
        let same = try BackgroundSessionConfiguration(wifiOnly)
        let different = try BackgroundSessionConfiguration(other)

        #expect(sut == same)
        #expect(sut.hashValue == same.hashValue)
        #expect(sut != different)
    }

    @Test("Resolving the session twice for an identifier makes one URLSession, and another identifier makes its own")
    func oneSessionPerIdentifier() async throws {
        try await withTestContainer {
            let (made, making) = AsyncStream.makeStream(of: (identifier: String?, session: URLSession).self)
            Container.RESTServiceBackgroundSession.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceBackgroundURLSession.register {
                { configuration, delegate in
                    let session = URLSession.stubbed([], delegate: delegate)
                    making.yield((configuration.identifier, session))
                    return session
                }
            }
            let identifier = UUID().uuidString
            let first = try BackgroundSessionConfiguration(.background(withIdentifier: identifier))
            let second = try BackgroundSessionConfiguration(.background(withIdentifier: identifier))
            let other = try BackgroundSessionConfiguration(.background(withIdentifier: UUID().uuidString))
            let expected: [String?] = [identifier, other.identifier]

            _ = Container.RESTServiceBackgroundSession(first)
            _ = Container.RESTServiceBackgroundSession(second)
            _ = Container.RESTServiceBackgroundSession(other)
            making.finish()

            var actual: [String?] = []
            for await (identifier, session) in made {
                actual.append(identifier)
                session.finishTasksAndInvalidate()
            }
            #expect(actual == expected)
        }
    }
}
#endif
