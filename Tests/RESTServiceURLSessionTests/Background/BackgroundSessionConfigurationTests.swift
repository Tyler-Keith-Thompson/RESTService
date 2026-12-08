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

    @Test("A configuration's userAgent is the library's by default, and the one it was made with otherwise")
    func userAgentDefaultsToLibrarys() throws {
        let configuration = URLSessionConfiguration.background(withIdentifier: "com.example.uploads")
        let userAgent = try UserAgent(Product(name: "Recorder", version: "3.1"))
        let expectedDefault: UserAgent? = .restService
        let expectedGiven: UserAgent? = userAgent
        let expectedNone: UserAgent? = nil

        let actualDefault = try BackgroundSessionConfiguration(configuration).userAgent
        let actualGiven = try BackgroundSessionConfiguration(configuration, userAgent: userAgent).userAgent
        let actualNone = try BackgroundSessionConfiguration(configuration, userAgent: nil).userAgent

        #expect(actualDefault == expectedDefault)
        #expect(actualGiven == expectedGiven)
        #expect(actualNone == expectedNone)
    }

    @Test("Configurations with one identifier are equal, and hash alike, whatever their userAgent")
    func equalWhateverUserAgent() throws {
        let configuration = URLSessionConfiguration.background(withIdentifier: "com.example.uploads")
        let userAgent = try UserAgent(Product(name: "Recorder", version: "3.1"))

        let sut = try BackgroundSessionConfiguration(configuration)
        let given = try BackgroundSessionConfiguration(configuration, userAgent: userAgent)
        let none = try BackgroundSessionConfiguration(configuration, userAgent: nil)

        #expect(sut == given)
        #expect(sut == none)
        #expect(sut.hashValue == given.hashValue)
        #expect(sut.hashValue == none.hashValue)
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
