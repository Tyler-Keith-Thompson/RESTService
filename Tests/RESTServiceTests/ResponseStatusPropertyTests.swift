// Property tests of a response's status class and predicates against naive references: the kind
// from the code's hundreds digit, heuristic cacheability from RFC 9110 §15.1's list, and rate
// limiting from RFC 6585 §4 and RFC 9110 §15.6.4, over every code from 100 through 599.

import Foundation
import HTTPTypes
import PropertyBased
import RESTService
import RESTServiceTestSupport
import Testing

@Suite("Response: status properties")
struct ResponseStatusPropertyTests {
    @Test("A status's kind, cacheability and rate limiting match the references", .tags(.randomized))
    func statusMatchesReference() async {
        let heuristicallyCacheable: Set<Int> = [200, 203, 204, 206, 300, 301, 308, 404, 405, 410, 414, 501]
        let kinds: [HTTPResponse.Status.Kind] = [.informational, .successful, .redirection, .clientError, .serverError]

        await propertyCheck(count: 500, input: Gen.int(in: 100 ... 599), Gen.int(in: 0 ... 1)) { code, retryAfterLines in
            let hasRetryAfter = retryAfterLines == 1
            let expectedKind = kinds[code / 100 - 1]
            let expectedCacheable = heuristicallyCacheable.contains(code)
            let expectedRateLimited = code == 429 || (code == 503 && hasRetryAfter)
            let headerFields: HTTPFields = hasRetryAfter ? [.retryAfter: "30"] : [:]
            let sut = Response(body: Data(), httpResponse: HTTPResponse(status: HTTPResponse.Status(code: code), headerFields: headerFields))

            let actualKind = sut.status.kind
            let actualCacheable = sut.status.isHeuristicallyCacheable
            let actualRateLimited = sut.isRateLimited

            #expect(actualKind == expectedKind)
            #expect(actualCacheable == expectedCacheable)
            #expect(actualRateLimited == expectedRateLimited)
        }
    }
}
