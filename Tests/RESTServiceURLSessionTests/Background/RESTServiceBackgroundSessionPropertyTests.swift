// A property test against a naive reference: what a background download leaves at its destination,
// and what its work gives or throws, follows from the status's first digit alone, as a table of the
// classes models it. propertyCheck draws only each case's seed, with the generator's raw next(); the
// case's values come from a SwiftPRNG generator with that seed through its platform-stable draws, so
// a failure's reported input is a seed that reproduces it, with `seeds` set to
// `Gen<UInt64>.always(<seed>)`.

#if canImport(Darwin)
import DependencyInjection
import Foundation
import Generators
import HTTPTypes
import Logging
import PropertyBased
import RESTServiceTestSupport
import RESTServiceURLSession
import Sampling
import Testing
import URLMacro

@Suite("RESTServiceBackgroundSession: download properties", .timeLimit(.minutes(1)))
struct RESTServiceBackgroundSessionPropertyTests {
    /// What the reference says a download with a status ends in.
    private enum Outcome: Equatable {
        case written
        case kept
        case clientError
        case serverError
    }

    @Test("A download writes the body for a 2xx, throws the class's error for a 4xx or 5xx, and otherwise keeps the destination, whatever the status", .tags(.randomized))
    func outcomeFollowsTheStatusClass() async throws {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })
        func naiveOutcome(_ code: Int) -> Outcome {
            switch code / 100 {
            case 2: .written
            case 4: .clientError
            case 5: .serverError
            default: .kept
            }
        }
        await withTestContainer {
            Container.RESTServiceBackgroundSession.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }

            await propertyCheck(count: 100, input: seeds) { seed in
                var generator = Xoshiro256StarStar(seed: seed)
                // 1xx is left out: a URLProtocol can't answer with an interim response.
                let code = generator.integer(in: 200 ... 599)
                let url = #URL("https://example.com/export")
                let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                defer { try? FileManager.default.removeItem(at: directory) }
                let destination = directory.appendingPathComponent("export.csv")
                let previous = Data("previous".utf8)
                let body = Data("body".utf8)
                try previous.write(to: destination)
                let expected = naiveOutcome(code)
                let stubs = [NetworkStub(url, respond: StubbedResponse(status: HTTPResponse.Status(code: code), body: body))]
                let (sessions, making) = AsyncStream.makeStream(of: URLSession.self)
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

                let actual: Outcome
                do {
                    let download = try await sut.download(url, to: destination).execute()
                    actual = download.fileURL == destination ? .written : .kept
                } catch is HTTPClientError {
                    actual = .clientError
                } catch is HTTPServerError {
                    actual = .serverError
                }

                let contents = FileManager.default.contents(atPath: destination.path)
                #expect(actual == expected, "status \(code)")
                #expect(contents == (expected == .written ? body : previous), "status \(code)")
            }
        }
    }
}
#endif
