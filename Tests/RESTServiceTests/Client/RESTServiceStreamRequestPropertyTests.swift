// Property test against a naive reference: whatever chunks a transport hands on, the consumer of
// a 1xx, 2xx or 3xx gets those chunks, in order and unchanged (none for HEAD), and a 4xx or 5xx
// throws carrying the concatenated chunks cut to their first 1 MiB.
// propertyCheck draws only each case's seed, with the generator's raw next(); the case's values
// come from a SwiftPRNG generator with that seed through its platform-stable draws, so a failure's
// reported input is a seed that reproduces it on every platform and Swift release, with `seeds`
// set to `Gen<UInt64>.always(<seed>)`.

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

@Suite("RESTService: streamed request properties", .timeLimit(.minutes(1)))
struct RESTServiceStreamRequestPropertyTests {
    @Test("The consumer gets the transport's chunks unchanged, and an error status carries their first 1 MiB, whatever they are", .tags(.randomized))
    func chunksPassThrough() async throws {
        let limit: Int = 1_048_576
        let methods: [HTTPRequest.Method] = [.get, .head, .post, .delete]
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })
        await withTestContainer {
            let url = #URL("https://example.com/export")
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }

            await propertyCheck(count: 60, input: seeds) { seed in
                var generator = Xoshiro256StarStar(seed: seed)
                let method = methods[generator.integer(in: 0 ..< methods.count)]
                let status = generator.integer(in: 100 ... 599)
                // One case in four is long enough to pass the limit, in a few large chunks; the
                // rest are short, in chunks that may be empty.
                let isLong = generator.bernoulli(0.25)
                let chunks: [ArraySlice<UInt8>] = (0 ..< generator.integer(in: 0 ... 8)).map { _ in
                    let count = isLong ? generator.integer(in: 0 ... 400_000) : generator.integer(in: 0 ... 32)
                    return ArraySlice((0 ..< count).map { _ in UInt8(generator.integer(in: 0 ... 255)) })
                }
                let isError = status >= 400
                let expectedChunks: [ArraySlice<UInt8>] = method == .head ? [] : chunks
                let expectedData = method == .head ? Data() : Data(chunks.joined().prefix(limit))
                let transport = MockRESTServiceTransport()
                given(transport)
                    .stream(.any, body: .any)
                    .willReturn(RESTServiceStreamedResponse(
                        response: HTTPResponse(status: .init(code: status)),
                        body: HTTPBody(AsyncStream { feed in
                            for chunk in chunks {
                                feed.yield(chunk)
                            }
                            feed.finish()
                        }, length: .unknown),
                        url: url
                    ))
                let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

                let actualChunks: [ArraySlice<UInt8>]?
                let actualData: Data?
                do {
                    actualChunks = try await sut.streamRequest(url, method: method) { streamed in
                        var received: [ArraySlice<UInt8>] = []
                        for try await chunk in streamed.body {
                            received.append(chunk)
                        }
                        return received
                    }
                    .execute()
                    actualData = nil
                } catch let error as any HTTPError {
                    (actualChunks, actualData) = (nil, error.data)
                }

                #expect(actualChunks == (isError ? nil : expectedChunks))
                #expect(actualData == (isError ? expectedData : nil))
            }
        }
    }
}
