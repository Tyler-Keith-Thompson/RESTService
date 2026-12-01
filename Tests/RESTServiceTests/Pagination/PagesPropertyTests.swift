// Property test against a naive reference: a chain of N stubbed pages, each linking to the next
// with an absolute or a relative reference and the last linking nowhere, gives N pages in order,
// one request each, and nothing more.
// propertyCheck draws only each case's seed, with the generator's raw next(); the case's values
// come from a SwiftPRNG generator with that seed through its platform-stable draws, so a failure's
// reported input is a seed that reproduces it on every platform and Swift release, with `seeds`
// set to `Gen<UInt64>.always(<seed>)`.

import Afluent
import DependencyInjection
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Generators
import HTTPTypes
import Logging
import PropertyBased
import RESTService
import RESTServiceTestSupport
import Sampling
import Testing

@Suite("RESTService: following pages, properties", .timeLimit(.minutes(1)))
struct PagesPropertyTests {
    @Test("N pages in a chain of next links give N outputs in order, one request each", .tags(.randomized))
    func chainGivesEveryPage() async {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await withTestContainer {
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }

            await propertyCheck(count: 50, input: seeds) { seed in
                var generator = Xoshiro256StarStar(seed: seed)
                let relative = (0 ..< generator.integer(in: 1 ... 8)).map { _ in generator.bernoulli(0.5) }
                // Page i links to page i + 1, the last to none; `relative[i]` picks how.
                let count = relative.count
                // A literal with a number in its query always parses, so the unwrap can't fail.
                let urls = (1 ... count).map { URL(string: "https://example.com/items?page=\($0)")! }
                let stubs = (0 ..< count).map { index in
                    let link: HTTPFields = index == count - 1 ? [:] : [
                        WebLinks.fieldName: relative[index] ? "</items?page=\(index + 2)>; rel=\"next\"" : "<\(urls[index + 1].absoluteString)>; rel=\"next\"",
                    ]
                    return NetworkStub(urls[index], respond: StubbedResponse(headerFields: link, body: Data("page \(index + 1)".utf8)))
                }
                let expected = (1 ... count).map { "page \($0)" }
                let session = URLSession.stubbed(stubs)
                Container.RESTServiceURLSessionTransport.useProduction()
                let client = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))
                let sut = Pages(startingAt: urls[0]) { client.get($0) }

                var actual: [String] = []
                do {
                    for try await page in sut {
                        actual.append(String(decoding: page.data, as: UTF8.self))
                    }
                } catch {
                    Issue.record("\(count) pages threw \(error)")
                }

                #expect(actual == expected)
                #expect(session.receivedRequests.count == count)
            }
        }
    }
}
