// Property tests of HTTPResponse.retryAfterDelay(receivedAt:) against a naive reference: delay-
// seconds is that many seconds, and an HTTP-date is the seconds from the Date field, or from when
// the response arrived without one, to the date asked for, or zero once it has passed.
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

@Suite("HTTPResponse.retryAfterDelay(receivedAt:): properties")
struct RetryAfterDelayPropertyTests {
    @Test("The wait matches the reference: delay-seconds as given, an HTTP-date measured from Date, else from when the response arrived", .tags(.randomized))
    func matchesReference() async {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            // Whole seconds from 2000 through 2100, the precision an HTTP-date carries.
            let serverDate = Date(timeIntervalSince1970: TimeInterval(generator.integer(in: 946_684_800 ... 4_102_444_800)))
            let receivedAt = serverDate.addingTimeInterval(TimeInterval(generator.integer(in: -86_400 ... 86_400)))
            let hasDateField = generator.bernoulli(0.5)
            let isDelaySeconds = generator.bernoulli(0.5)
            let seconds = UInt64(generator.integer(in: 0 ... 1_000_000))
            let retryDate = serverDate.addingTimeInterval(TimeInterval(generator.integer(in: -1_000_000 ... 1_000_000)))
            let retryAfter: RetryAfter = isDelaySeconds ? .delaySeconds(seconds) : .httpDate(retryDate)
            var headerFields: HTTPFields = [.retryAfter: retryAfter.fieldValue]
            if hasDateField {
                headerFields[.date] = RetryAfter.httpDate(serverDate).fieldValue
            }
            let response = HTTPResponse(status: .tooManyRequests, headerFields: headerFields)
            let start = hasDateField ? serverDate : receivedAt
            let expected: Duration = isDelaySeconds ? .seconds(seconds) : .seconds(max(0, Int64(retryDate.timeIntervalSince(start))))

            let actual = try? response.retryAfterDelay(receivedAt: receivedAt)

            #expect(actual == expected)
        }
    }
}
