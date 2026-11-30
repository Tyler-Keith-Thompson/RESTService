// Property test against a naive reference: for any run of answers, retry count, method and
// maximum wait, the work sends as many requests, waits as long in total, and gives the same answer
// as a walk over the answers. The walk steps past each 429 or 503 while retries remain (and only
// for an idempotent method). Its wait for each is the server's: the Retry-After when it parses,
// else the longest effective window of a RateLimit service limit with a=0, capped at 2^31 seconds,
// unless the RateLimit field is malformed or the response came from a cache (an Age above 0, or
// one that doesn't parse). A server wait longer than the maximum ends the walk; one of zero
// retries at once the first time; without one, or after that, the fallback's next backoff is
// waited. The walk stops at the response for a 2xx, or that status thrown as its class's error.

import Afluent
import Clocks
import DependencyInjection
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import HTTPTypes
import Logging
import PropertyBased
import RESTService
import RESTServiceTestSupport
import Testing

@Suite("RESTService: responding to rate limiting, properties", .timeLimit(.minutes(1)))
struct RespondToRateLimitingPropertyTests {
    @Test("The requests sent, the time waited and the outcome match a walk over the answers that waits out each 429 or 503 as its Retry-After or RateLimit field asks while retries remain", .tags(.randomized))
    func attemptsMatchModel() async throws {
        /// A service limit the generator writes into a RateLimit field, as `q<n>;a=<quota>;w=<window>`.
        struct ServiceLimitChoice: Sendable {
            let availableQuota: Int
            let effectiveWindow: Int?
        }
        /// An answer the session gives, with what the model reads from each of its fields.
        struct Answer: Sendable {
            let status: HTTPResponse.Status
            /// The Retry-After field and the wait it asks for, `nil` when it doesn't parse.
            let retryAfter: (fieldValue: String, wait: Duration?)?
            /// The RateLimit field's service limits, and the malformed member appended to them, if any.
            let rateLimit: (serviceLimits: [ServiceLimitChoice], malformedMember: String?)?
            /// The Age field, and whether it says the response came from a cache.
            let age: (fieldValue: String, isFromCache: Bool)?

            var headerFields: HTTPFields {
                var headerFields = HTTPFields()
                if let retryAfter { headerFields[.retryAfter] = retryAfter.fieldValue }
                if let rateLimit {
                    let members = rateLimit.serviceLimits.enumerated().map { index, limit in
                        "q\(index);a=\(limit.availableQuota)" + (limit.effectiveWindow.map { ";w=\($0)" } ?? "")
                    }
                    headerFields[RateLimit.fieldName] = (members + [rateLimit.malformedMember].compactMap(\.self)).joined(separator: ", ")
                }
                if let age { headerFields[.age] = age.fieldValue }
                return headerFields
            }
        }

        // The waits run on an immediate clock, which moves its time to each deadline, so the time
        // it has moved is the total wait.
        let statuses: [HTTPResponse.Status] = [.ok, .tooManyRequests, .serviceUnavailable, .internalServerError, .notFound]
        let retriedStatuses: Set<HTTPResponse.Status> = [.tooManyRequests, .serviceUnavailable]
        let retryAfters: [(fieldValue: String, wait: Duration?)?] = [
            nil, ("0", .zero), ("3", .seconds(3)), ("soon", nil), ("99999999999999999999", .seconds(2_147_483_648)),
        ]
        let availableQuotas: [Int] = [0, 5]
        let effectiveWindows: [Int?] = [nil, 0, 7, 999_999_999_999_999]
        // No field, a well-formed one, and two malformed ones: an Integer member, and an item without `a`.
        let malformedMembers: [String?] = [nil, "5;a=0;w=5", "\"x\";w=5"]
        let ages: [(fieldValue: String, isFromCache: Bool)?] = [nil, ("0", false), ("5", true), ("2, 0", true), ("old", true)]
        let methods: [HTTPRequest.Method] = [.get, .put, .delete, .post, .patch]
        let idempotent: Set<HTTPRequest.Method> = [.get, .put, .delete]
        let maximumWaits: [Duration?] = [nil, .zero, .seconds(3), .seconds(60)]
        let maximumEffectiveWindow: Duration = .seconds(2_147_483_648)
        let fallbackInitialDelay: Duration = .seconds(2)

        let serviceLimit = zip(Gen.int(in: 0 ... availableQuotas.count - 1), Gen.int(in: 0 ... effectiveWindows.count - 1))
            .map { quota, window in ServiceLimitChoice(availableQuota: availableQuotas[quota], effectiveWindow: effectiveWindows[window]) }
        let rateLimit = zip(Gen.int(in: 0 ... malformedMembers.count), serviceLimit.array(of: 1 ... 3))
            .map { kind, serviceLimits -> (serviceLimits: [ServiceLimitChoice], malformedMember: String?)? in
                kind == malformedMembers.count ? nil : (serviceLimits, malformedMembers[kind])
            }
        let answer = zip(Gen.int(in: 0 ... statuses.count - 1), Gen.int(in: 0 ... retryAfters.count - 1), rateLimit, Gen.int(in: 0 ... ages.count - 1))
            .map { status, retryAfter, rateLimit, age in
                Answer(status: statuses[status], retryAfter: retryAfters[retryAfter], rateLimit: rateLimit, age: ages[age])
            }
        let sequence = answer.array(of: 1 ... 6)
        let retries = Gen.int(in: 0 ... 5)
        let method = Gen.int(in: 0 ... methods.count - 1)
        let maximumWait = Gen.int(in: 0 ... maximumWaits.count - 1)
        try await withTestContainer {
            let url = try #require(URL(string: "https://example.com/users"))
            let clock = ImmediateClock()
            Container.RESTServiceClock.register { AnyClock(clock) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }

            await propertyCheck(count: 100, input: sequence, retries, method, maximumWait) { sequence, retries, methodIndex, maximumWaitIndex in
                let method = methods[methodIndex]
                let maximumWait = maximumWaits[maximumWaitIndex]
                // The session answers in order and repeats its last answer.
                func answer(_ request: Int) -> Answer {
                    sequence[min(request - 1, sequence.count - 1)]
                }
                // The naive reading of the server's wait: the Retry-After when it parses, else the
                // RateLimit field's, unless that field is malformed or the response is cached.
                func serverWait(_ answer: Answer) -> Duration? {
                    if let wait = answer.retryAfter?.wait { return wait }
                    guard let rateLimit = answer.rateLimit, rateLimit.malformedMember == nil,
                          answer.age?.isFromCache != true else { return nil }
                    return rateLimit.serviceLimits
                        .filter { $0.availableQuota == 0 }
                        .compactMap(\.effectiveWindow)
                        .max()
                        .map { min(.seconds($0), maximumEffectiveWindow) }
                }
                var expectedSent = 1
                var expectedWaited: Duration = .zero
                var retriesLeft = retries
                var immediateSpent = false
                var backoffs = 0
                walk: while retriedStatuses.contains(answer(expectedSent).status), idempotent.contains(method), retriesLeft > 0 {
                    if let wait = serverWait(answer(expectedSent)), wait > .zero || !immediateSpent {
                        if let maximumWait, wait > maximumWait { break walk }
                        if wait > .zero {
                            expectedWaited += wait
                        } else {
                            immediateSpent = true
                        }
                    } else {
                        expectedWaited += fallbackInitialDelay * (1 << backoffs)
                        backoffs += 1
                    }
                    expectedSent += 1
                    retriesLeft -= 1
                }
                let expectedStatus = answer(expectedSent).status
                let stubs = sequence.map { NetworkStub(url, method: method, respond: StubbedResponse(status: $0.status, headerFields: $0.headerFields)) }
                let session = URLSession.stubbed(stubs)
                let sut = Container.RESTService(RESTServiceConfiguration(session: session))
                let start = clock.now

                let actual: HTTPResponse.Status?
                do {
                    actual = try await sut.request(url, method: method, body: nil) { $0 }
                        .respondToRateLimiting(retries: UInt(retries), fallback: { ExponentialBackoffStrategy(initialDelay: fallbackInitialDelay) }, maximumWait: maximumWait)
                        .execute()
                        .response.status
                } catch let error as any HTTPError {
                    actual = error.status
                } catch {
                    actual = nil
                }
                let actualWaited = start.duration(to: clock.now)

                #expect(actual == expectedStatus)
                #expect(session.receivedRequests.count == expectedSent)
                #expect(actualWaited == expectedWaited)
            }
        }
    }
}
