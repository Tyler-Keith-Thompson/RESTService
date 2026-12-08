// Property tests of a response's status class and predicates against naive references: the kind
// from the code's hundreds digit and heuristic cacheability from RFC 9110 §15.1's list and RFC 7725
// §3's 451, over every code from 100 through 599.
// propertyCheck draws only each case's seed, with the generator's raw next(); the case's values
// come from a SwiftPRNG generator with that seed through its platform-stable draws, so a failure's
// reported input is a seed that reproduces it on every platform and Swift release, with `seeds`
// set to `Gen<UInt64>.always(<seed>)`.

import Foundation
import Generators
import HTTPTypes
import PropertyBased
import RESTService
import RESTServiceTestSupport
import Sampling
import Testing

@Suite("HTTPResponse: status properties")
struct ResponseStatusPropertyTests {
    @Test("A status's kind and cacheability match the references", .tags(.randomized))
    func statusMatchesReference() async {
        let heuristicallyCacheable: Set<Int> = [200, 203, 204, 206, 300, 301, 308, 404, 405, 410, 414, 451, 501]
        let kinds: [HTTPResponse.Status.Kind] = [.informational, .successful, .redirection, .clientError, .serverError]

        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            let code = generator.integer(in: 100 ... 599)
            let expectedKind = kinds[code / 100 - 1]
            let expectedCacheable = heuristicallyCacheable.contains(code)
            let sut = HTTPResponse.Status(code: code)

            let actualKind = sut.kind
            let actualCacheable = sut.isHeuristicallyCacheable

            #expect(actualKind == expectedKind)
            #expect(actualCacheable == expectedCacheable)
        }
    }
}
