// Property tests of a response's status class and predicates against naive references: the kind
// from the code's hundreds digit, heuristic cacheability from RFC 9110 §15.1's list and RFC 7725 §3's 451, and rate
// limiting from RFC 6585 §4 and RFC 9110 §15.6.4, over every code from 100 through 599.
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
    @Test("A status's kind, cacheability and rate limiting match the references", .tags(.randomized))
    func statusMatchesReference() async {
        let heuristicallyCacheable: Set<Int> = [200, 203, 204, 206, 300, 301, 308, 404, 405, 410, 414, 451, 501]
        let kinds: [HTTPResponse.Status.Kind] = [.informational, .successful, .redirection, .clientError, .serverError]

        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            let code = generator.integer(in: 100 ... 599)
            let hasRetryAfter = generator.bernoulli(0.5)
            let expectedKind = kinds[code / 100 - 1]
            let expectedCacheable = heuristicallyCacheable.contains(code)
            let expectedRateLimited = code == 429
            let headerFields: HTTPFields = hasRetryAfter ? [.retryAfter: "30"] : [:]
            let sut = HTTPResponse(status: HTTPResponse.Status(code: code), headerFields: headerFields)

            let actualKind = sut.status.kind
            let actualCacheable = sut.status.isHeuristicallyCacheable
            let actualRateLimited = sut.isRateLimited

            #expect(actualKind == expectedKind)
            #expect(actualCacheable == expectedCacheable)
            #expect(actualRateLimited == expectedRateLimited)
        }
    }
}
