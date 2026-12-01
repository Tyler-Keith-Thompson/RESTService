// Property test against a naive reference: for any run of answers, retry count, method and opt-in,
// the work sends as many requests as a walk over the answers that steps past each failure while
// retries remain, where a failure that never reached the server is stepped past for any method,
// and a timeout, a lost connection or a 408 only for an idempotent method or with the opt-in. The
// outcome is the answer the walk stops at: the response for a 2xx, that status thrown as its
// class's error, or that transport failure.
// propertyCheck draws only each case's seed, with the generator's raw next(); the case's values
// come from a SwiftPRNG generator with that seed through its platform-stable draws, so a failure's
// reported input is a seed that reproduces it on every platform and Swift release, with `seeds`
// set to `Gen<UInt64>.always(<seed>)`.

import Afluent
import Clocks
import DependencyInjection
import Foundation
import Generators
import HTTPTypes
import Logging
import Mockable
import PropertyBased
import RESTService
import Sampling
import Synchronization
import Testing
import URLMacro

@Suite("RESTService: retrying transport failures, properties", .timeLimit(.minutes(1)))
struct RetryTransportFailuresPropertyTests {
    /// What a request is answered with, in the model's terms.
    enum Answer: Sendable, Equatable {
        case status(Int)
        case failure(TransportFailure)
    }

    @Test("The requests sent and the outcome match a walk that retries a failure as its category, the method and the opt-in allow", .tags(.randomized))
    func attemptsMatchModel() async throws {
        let answers: [Answer] = [
            .status(200), .status(201), .status(404), .status(408), .status(429), .status(500), .status(503),
            .failure(.notSent), .failure(.timedOut), .failure(.connectionLost), .failure(.other),
        ]
        // The reference classification, written out by hand rather than shared with the code.
        let neverSent: Set<TransportFailure> = [.notSent]
        let mayHaveBeenApplied: Set<TransportFailure> = [.timedOut, .connectionLost]
        let methods: [HTTPRequest.Method] = [.get, .head, .put, .delete, .options, .trace, .post, .patch, try #require(HTTPRequest.Method("PURGE"))]
        let idempotent: Set<HTTPRequest.Method> = [.get, .head, .put, .delete, .options, .trace]
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })
        await withTestContainer {
            let url = #URL("https://example.com/users")
            Container.RESTServiceClock.register { AnyClock(ImmediateClock()) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }

            await propertyCheck(count: 100, input: seeds) { seed in
                var generator = Xoshiro256StarStar(seed: seed)
                let sequence = (0 ..< generator.integer(in: 1 ... 6)).map { _ in answers[generator.integer(in: 0 ..< answers.count)] }
                let retries = generator.integer(in: 0 ... 5)
                let method = methods[generator.integer(in: 0 ..< methods.count)]
                let optIn = generator.bernoulli(0.5)
                // The transport answers in order and repeats its last answer.
                func answer(_ request: Int) -> Answer {
                    sequence[min(request - 1, sequence.count - 1)]
                }
                func isRetried(_ answer: Answer) -> Bool {
                    let canBeRepeated = optIn || idempotent.contains(method)
                    return switch answer {
                    case .failure(let failure): neverSent.contains(failure) || (mayHaveBeenApplied.contains(failure) && canBeRepeated)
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
                let sent = Mutex(0)
                let transport = MockRESTServiceTransport()
                given(transport)
                    .send(.any, body: .any)
                    .willProduce { _, _ in
                        let request = sent.withLock { sent in
                            sent += 1
                            return sent
                        }
                        switch answer(request) {
                        case .status(let code): return RESTServiceResponse(data: Data(), response: HTTPResponse(status: HTTPResponse.Status(code: code)), url: url)
                        case .failure(let failure): throw failure
                        }
                    }
                let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

                let actual: Answer?
                do {
                    actual = try await .status(sut.request(url, method: method, body: nil) { $0 }
                        .retryTransportFailures(retries: UInt(retries), backoff: { ExponentialBackoffStrategy(initialDelay: .seconds(1)) }, retryingNonIdempotentMethods: optIn)
                        .execute()
                        .response.status.code)
                } catch let error as any HTTPError {
                    actual = .status(error.status.code)
                } catch RESTServiceError.transportFailed(let failure, _) {
                    actual = .failure(failure)
                } catch {
                    actual = nil
                }

                let actualSent = sent.withLock { $0 }
                #expect(actual == expected)
                #expect(actualSent == expectedSent)
            }
        }
    }
}
