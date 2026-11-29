// Property test against a naive reference: for any run of answers, retry count and method, the
// work sends as many requests as a walk over the answers that steps past each 429 or 503 while
// retries remain (and only for an idempotent method), and gives the answer the walk stops at: the
// response for a 2xx, or that status thrown as its class's error.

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
    @Test("The requests sent and the outcome match a walk over the answers that retries each 429 or 503 while retries remain", .tags(.randomized))
    func attemptsMatchModel() async throws {
        // Each answer, and whether the operator waits it out. The waits run on an immediate
        // clock, so a Retry-After, the fallback and the immediate retry all take no time.
        let answers: [(response: StubbedResponse, isRetried: Bool)] = [
            (StubbedResponse(status: .ok), false),
            (StubbedResponse(status: .tooManyRequests, headerFields: [.retryAfter: "3"]), true),
            (StubbedResponse(status: .tooManyRequests), true),
            (StubbedResponse(status: .tooManyRequests, headerFields: [.retryAfter: "0"]), true),
            (StubbedResponse(status: .serviceUnavailable, headerFields: [.retryAfter: "1"]), true),
            (StubbedResponse(status: .serviceUnavailable), true),
            (StubbedResponse(status: .internalServerError), false),
            (StubbedResponse(status: .notFound), false),
        ]
        let methods: [HTTPRequest.Method] = [.get, .put, .delete, .post, .patch]
        let idempotent: Set<HTTPRequest.Method> = [.get, .put, .delete]
        let sequence = Gen.int(in: 0 ... answers.count - 1).array(of: 1 ... 6)
        let retries = Gen.int(in: 0 ... 5)
        let method = Gen.int(in: 0 ... methods.count - 1)
        try await withTestContainer {
            let url = try #require(URL(string: "https://example.com/users"))
            Container.RESTServiceClock.register { AnyClock(ImmediateClock()) }
            Container.RESTServiceNow.register { Date(timeIntervalSince1970: 1_800_000_000) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }

            await propertyCheck(count: 100, input: sequence, retries, method) { sequence, retries, methodIndex in
                let method = methods[methodIndex]
                // The session answers in order and repeats its last answer.
                func answer(_ request: Int) -> (response: StubbedResponse, isRetried: Bool) {
                    answers[sequence[min(request - 1, sequence.count - 1)]]
                }
                var expectedSent = 1
                var retriesLeft = retries
                while answer(expectedSent).isRetried, idempotent.contains(method), retriesLeft > 0 {
                    expectedSent += 1
                    retriesLeft -= 1
                }
                let expectedStatus = answer(expectedSent).response.status
                let stubs = sequence.map { NetworkStub(url, method: method, respond: answers[$0].response) }
                let session = URLSession.stubbed(stubs)
                let sut = Container.RESTService(RESTServiceConfiguration(session: session))

                let actual: HTTPResponse.Status?
                do {
                    actual = try await sut.request(url, method: method, body: nil) { $0 }
                        .respondToRateLimiting(retries: UInt(retries), fallback: { ExponentialBackoffStrategy(initialDelay: .seconds(2)) })
                        .execute()
                        .response.status
                } catch let error as any HTTPError {
                    actual = error.status
                } catch {
                    actual = nil
                }

                #expect(actual == expectedStatus)
                #expect(session.receivedRequests.count == expectedSent)
            }
        }
    }
}
