// Property test against a naive reference: for any run of answers, retry count, method and opt-in,
// the work sends as many requests as a walk over the answers that steps past each failure while
// retries remain, where a failure that never reached the server is stepped past for any method,
// and a timeout, a lost connection or a 408 only for an idempotent method or with the opt-in. The
// outcome is the answer the walk stops at: the response for a 2xx, that status thrown as its
// class's error, or that transport failure's code.
// propertyCheck draws only each case's seed, with the generator's raw next(); the case's values
// come from a SwiftPRNG generator with that seed through its platform-stable draws, so a failure's
// reported input is a seed that reproduces it on every platform and Swift release, with `seeds`
// set to `Gen<UInt64>.always(<seed>)`.

import Afluent
import Clocks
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
import URLMacro

@Suite("RESTService: retrying transport failures, properties", .timeLimit(.minutes(1)))
struct RetryTransportFailuresPropertyTests {
    /// What a request is answered with, in the model's terms.
    enum Answer: Sendable, Equatable {
        case status(Int)
        case failure(URLError.Code)
    }

    @Test("The requests sent and the outcome match a walk that retries a failure as its classification, the method and the opt-in allow", .tags(.randomized))
    func attemptsMatchModel() async throws {
        let answers: [Answer] = [
            .status(200), .status(201), .status(404), .status(408), .status(429), .status(500), .status(503),
            .failure(.cannotFindHost), .failure(.cannotConnectToHost), .failure(.notConnectedToInternet),
            .failure(.timedOut), .failure(.networkConnectionLost),
            .failure(.badURL), .failure(.secureConnectionFailed), .failure(.cancelled), .failure(.unknown),
        ]
        // The reference classification, written out by hand rather than shared with the code.
        let neverSent: Set<URLError.Code> = [.cannotFindHost, .cannotConnectToHost, .notConnectedToInternet]
        let mayHaveBeenApplied: Set<URLError.Code> = [.timedOut, .networkConnectionLost]
        let methods: [HTTPRequest.Method] = [.get, .head, .put, .delete, .post, .patch]
        let idempotent: Set<HTTPRequest.Method> = [.get, .head, .put, .delete]
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })
        await withTestContainer {
            let url = #URL("https://example.com/users")
            Container.RESTServiceClock.register { AnyClock(ImmediateClock()) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }

            await propertyCheck(count: 100, input: seeds) { seed in
                var generator = Xoshiro256StarStar(seed: seed)
                let sequence = (0 ..< generator.integer(in: 1 ... 6)).map { _ in generator.integer(in: 0 ..< answers.count) }
                let retries = generator.integer(in: 0 ... 5)
                let method = methods[generator.integer(in: 0 ..< methods.count)]
                let optIn = generator.bernoulli(0.5)
                // The session answers in order and repeats its last answer.
                func answer(_ request: Int) -> Answer {
                    answers[sequence[min(request - 1, sequence.count - 1)]]
                }
                func isRetried(_ answer: Answer) -> Bool {
                    let canBeRepeated = optIn || idempotent.contains(method)
                    return switch answer {
                    case .failure(let code): neverSent.contains(code) || (mayHaveBeenApplied.contains(code) && canBeRepeated)
                    case .status(let code): code == 408 && canBeRepeated
                    }
                }
                var expectedSent = 1
                var retriesLeft = retries
                while isRetried(answer(expectedSent)), retriesLeft > 0 {
                    expectedSent += 1
                    retriesLeft -= 1
                }
                let expected = answer(expectedSent)
                let stubs = sequence.map { index in
                    switch answers[index] {
                    case .status(let code): NetworkStub(url, method: method, respond: StubbedResponse(status: HTTPResponse.Status(code: code)))
                    case .failure(let code): NetworkStub(url, method: method, fail: URLError(code))
                    }
                }
                let session = URLSession.stubbed(stubs)
                let sut = Container.RESTService(RESTServiceConfiguration(session: session))

                let actual: Answer?
                do {
                    actual = try await .status(sut.request(url, method: method, body: nil) { $0 }
                        .retryTransportFailures(retries: UInt(retries), backoff: { ExponentialBackoffStrategy(initialDelay: .seconds(1)) }, retryingNonIdempotentMethods: optIn)
                        .execute()
                        .response.status.code)
                } catch let error as any HTTPError {
                    actual = .status(error.status.code)
                } catch RESTServiceError.transportFailed(let error, _) {
                    actual = .failure(error.code)
                } catch {
                    actual = nil
                }

                #expect(actual == expected)
                #expect(session.receivedRequests.count == expectedSent)
            }
        }
    }
}
