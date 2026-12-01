// respondToRateLimiting against the naive model RespondToRateLimitingPropertyTests walks, extended
// with the waits. Each input picks a run of answers (2xx, 304, 404, 500, and 429s and 503s with no
// Retry-After, a malformed one, 0, small and huge delay-seconds, and HTTP-dates past and ahead of
// a Date field in any of the three forms, or far past or far future without one or with one that
// doesn't read), each with or without a RateLimit field
// (one to three service limits with a=0 or more, w absent, 0, small or huge, as Tokens or
// Strings, sometimes with a malformed member) and an Age field (absent, 0, positive, a list, or
// malformed), then a method, whether non-idempotent methods are retried, the retry count, the
// fallback's attempt limit and a maximum wait. The session answers in order and repeats its last
// answer; the clock records each sleep and returns at once.
//
// The model walks the answers: a 429 or 503 to an idempotent method (or any, opted in) while
// retries remain is waited out and sent again. Its wait is the Retry-After (delay-seconds capped
// at 2^31, a date measured from the Date field, or from the response's arrival when that doesn't
// read) when one reads, else the longest w of a
// RateLimit service limit with a=0, capped at 2^31, unless the RateLimit field is malformed or
// the Age field's first member is above 0 or doesn't read. A wait longer than the maximum ends
// the retries; a wait of zero retries with no sleep the first time and takes the fallback after;
// without a wait it takes the fallback, the
// k-th backoff sleeping 2^(k-1) seconds, or ending the retries once k reaches the attempt limit.
// Before each request is sent (inside the request modifier) the requests sent and the sleeps
// taken so far must match the model's; after the work ends, so must the totals and the outcome:
// the answer the walk stopped at, returned for a status below 400, else thrown as its class's
// error carrying that answer's Retry-After. Nothing may trap.

import Afluent
import Clocks
import DependencyInjection
import Foundation
import FuzzSupport
import HTTPTypes
import RESTService
import RESTServiceURLSession
import Synchronization
import URLMacro

extension FuzzRESTService {
    /// The clock the operator waits on, registered once and reset for each input.
    static let recordingClock = RecordingClock()

    /// An answer the session can give, and the wait its Retry-After asks for: `nil` when it has
    /// none that reads.
    // A Retry-After date is measured from the answer's Date field, so the model knows the wait.
    // Without one it is measured from when the response arrived, the real date, so the answers
    // without one ask for a date far enough past or ahead that the real date can't change the
    // wait: none, or the 2^31-second bound.
    struct RateLimitAnswer: Sendable {
        var status: Int
        var headerFields: [String: String] = [:]
        var retryAfter: Duration?
        /// The wait the RateLimit field asks for, `nil` without one that reads.
        var rateLimitWait: Duration?
        /// Whether the Age field says the response came from a cache.
        var isFromCache = false

        /// The wait the model takes from the server: the Retry-After's, else the RateLimit
        /// field's when the response isn't from a cache.
        var serverWait: Duration? {
            retryAfter ?? (isFromCache ? nil : rateLimitWait)
        }
    }

    // The available quotas and effective windows (in seconds, `nil` for none) of the service
    // limits a RateLimit field is built from; a=0 is listed twice so exhausted limits are common.
    static let rateLimitQuotas: [Int] = [0, 0, 1, 7]
    static let rateLimitWindows: [Int?] = [nil, 0, 1, 4, 30, 999_999_999_999_999]
    // An Integer member, an item without `a`, a negative and a fractional `w`, an Inner List: each
    // makes the whole field malformed.
    static let malformedRateLimitMembers = ["5;a=0;w=5", "\"x\";w=5", "x;a=0;w=-1", "x;a=0;w=1.5", "(a b);a=0"]
    /// An Age field value, and whether it says the response came from a cache: its first member
    /// above 0, or not delta-seconds.
    static let ages: [(fieldValue: String, isFromCache: Bool)?] = [
        nil, ("0", false), ("5", true), ("1, 0", true), ("0, 3", false), (" 0 ", false), ("x", true), ("-1", true), ("99999999999999999999", true),
    ]
    static let maximumEffectiveWindow: Duration = .seconds(2_147_483_648)

    /// `answer` with a RateLimit and an Age field chosen by `input`, and the wait they ask for.
    static func withRateLimitFields(_ answer: RateLimitAnswer, _ input: inout FuzzInput) -> RateLimitAnswer {
        var answer = answer
        if input.int(below: 3) > 0 {
            let limits = (0 ..< input.int(in: 1 ... 3)).map { index in
                let quota = rateLimitQuotas[input.int(below: rateLimitQuotas.count)]
                let window = rateLimitWindows[input.int(below: rateLimitWindows.count)]
                let name = input.int(below: 2) == 0 ? "q\(index)" : "\"q \(index)\""
                return (member: "\(name);a=\(quota)" + (window.map { ";w=\($0)" } ?? ""), quota: quota, window: window)
            }
            var members = limits.map(\.member)
            if input.int(below: 4) == 0 {
                let malformed = malformedRateLimitMembers[input.int(below: malformedRateLimitMembers.count)]
                members.insert(malformed, at: input.int(in: 0 ... members.count))
            } else {
                answer.rateLimitWait = limits.filter { $0.quota == 0 }.compactMap(\.window).max().map { min(.seconds($0), maximumEffectiveWindow) }
            }
            answer.headerFields["RateLimit"] = members.joined(separator: input.int(below: 2) == 0 ? ", " : ",")
        }
        if let age = ages[input.int(below: ages.count)] {
            answer.headerFields["Age"] = age.fieldValue
            answer.isFromCache = age.isFromCache
        }
        return answer
    }

    static let rateLimitAnswers: [RateLimitAnswer] = [
        RateLimitAnswer(status: 200),
        RateLimitAnswer(status: 201),
        RateLimitAnswer(status: 304),
        RateLimitAnswer(status: 404, headerFields: ["Retry-After": "1"]),
        RateLimitAnswer(status: 500, headerFields: ["Retry-After": "1"]),
        RateLimitAnswer(status: 429),
        RateLimitAnswer(status: 429, headerFields: ["Retry-After": "soon"]),
        RateLimitAnswer(status: 429, headerFields: ["Retry-After": "0"], retryAfter: .zero),
        RateLimitAnswer(status: 429, headerFields: ["Retry-After": "3"], retryAfter: .seconds(3)),
        RateLimitAnswer(status: 429, headerFields: ["Retry-After": "120"], retryAfter: .seconds(120)),
        RateLimitAnswer(status: 429, headerFields: ["Retry-After": "99999999999999999999"], retryAfter: .seconds(2_147_483_648)),
        RateLimitAnswer(status: 429, headerFields: ["Date": "Fri, 15 Jan 2027 08:00:00 GMT", "Retry-After": "Fri, 15 Jan 2027 08:00:05 GMT"], retryAfter: .seconds(5)),
        RateLimitAnswer(status: 429, headerFields: ["Date": "Fri, 15 Jan 2027 08:00:00 GMT", "Retry-After": "Thu, 14 Jan 2027 08:00:00 GMT"], retryAfter: .zero),
        RateLimitAnswer(status: 429, headerFields: ["Retry-After": "Sun, 06 Nov 1994 08:49:37 GMT"], retryAfter: .zero),
        RateLimitAnswer(status: 429, headerFields: ["Retry-After": "Fri, 31 Dec 9999 23:59:59 GMT"], retryAfter: .seconds(2_147_483_648)),
        RateLimitAnswer(status: 429, headerFields: ["Date": "Fri, 15 Jan 2027 08:00:00 GMT", "Retry-After": "Fri, 15 Jan 2027 08:00:10 GMT"], retryAfter: .seconds(10)),
        // The Date field in its obsolete forms reads as the same instant.
        RateLimitAnswer(status: 429, headerFields: ["Date": "Friday, 15-Jan-27 08:00:00 GMT", "Retry-After": "Fri, 15 Jan 2027 08:00:05 GMT"], retryAfter: .seconds(5)),
        RateLimitAnswer(status: 429, headerFields: ["Date": "Fri Jan 15 08:00:00 2027", "Retry-After": "Fri, 15 Jan 2027 08:00:10 GMT"], retryAfter: .seconds(10)),
        // A Date field that doesn't read is replaced by when the response arrived (RFC 9110 §6.6.1).
        RateLimitAnswer(status: 429, headerFields: ["Date": "yesterday", "Retry-After": "Sun, 06 Nov 1994 08:49:37 GMT"], retryAfter: .zero),
        RateLimitAnswer(status: 429, headerFields: ["Date": "Fri, 15 Jan 2027 08:00:00 GMT, Fri, 15 Jan 2027 08:00:00 GMT", "Retry-After": "Fri, 31 Dec 9999 23:59:59 GMT"], retryAfter: .seconds(2_147_483_648)),
        RateLimitAnswer(status: 503),
        RateLimitAnswer(status: 503, headerFields: ["Retry-After": "0"], retryAfter: .zero),
        RateLimitAnswer(status: 503, headerFields: ["Retry-After": "2"], retryAfter: .seconds(2)),
        RateLimitAnswer(status: 503, headerFields: ["Date": "Fri, 15 Jan 2027 07:59:00 GMT", "Retry-After": "Fri, 15 Jan 2027 08:00:00 GMT"], retryAfter: .seconds(60)),
    ]
    // A literal token, so the extension method always builds; a trap here would fire on the first input.
    static let rateLimitMethods: [HTTPRequest.Method] = [.get, .head, .put, .delete, .options, .post, .patch, HTTPRequest.Method("PURGE")!]
    static let idempotentMethods: Set<HTTPRequest.Method> = [.get, .head, .put, .delete, .options, .trace]
    static let maximumWaits: [Duration?] = [nil, .zero, .seconds(3), .seconds(60)]
    // Attempts, as ExponentialBackoffStrategy counts them: `maxCount: 1` never allows a retry.
    static let fallbackAttempts: [UInt] = [.max, 1, 2, 3]

    /// What the model expects after the walk: the requests sent, the sleeps before them, and the
    /// answer the walk stopped at.
    struct RateLimitModel {
        var sleeps: [[Duration]] = [[]]
        var finalAnswer: RateLimitAnswer

        var sent: Int { sleeps.count }
    }

    static func fuzzRespondingToRateLimiting(_ input: inout FuzzInput) {
        let answers = (0 ..< input.int(in: 1 ... 8)).map { _ in withRateLimitFields(rateLimitAnswers[input.int(below: rateLimitAnswers.count)], &input) }
        let method = rateLimitMethods[input.int(below: rateLimitMethods.count)]
        let retryingNonIdempotentMethods = input.int(below: 2) == 1
        let retries = UInt(input.int(in: 0 ... 6))
        let maxCount = fallbackAttempts[input.int(below: fallbackAttempts.count)]
        let maximumWait = maximumWaits[input.int(below: maximumWaits.count)]
        let model = rateLimitModel(answers, method: method, retryingNonIdempotentMethods: retryingNonIdempotentMethods, retries: retries, maxCount: maxCount, maximumWait: maximumWait)

        StubProtocol.reset(answering: answers.map { StubProtocol.Answer(status: $0.status, headerFields: $0.headerFields, body: Data()) })
        recordingClock.reset()
        let url = #URL("https://api.example.com/users")
        let client = Container.RESTService(RESTServiceConfiguration(session: session))
        let attempts = Attempts()
        let work = client.request(url, method: method, body: nil) { request in
            // About to send request `attempt`: everything before it must be as modelled.
            let attempt = attempts.next()
            let sent = StubProtocol.received.count
            let sleeps = recordingClock.sleeps
            check(attempt <= model.sent, "\(method) over \(answers.map(\.status)) sent request \(attempt), modelled \(model.sent)")
            check(sent == attempt - 1, "\(method): request \(attempt) built after \(sent) were sent")
            check(sleeps == Array(model.sleeps[0 ..< attempt].joined()), "\(method) over \(answers.map(\.headerFields)): slept \(sleeps) before request \(attempt), modelled \(model.sleeps[0 ..< attempt])")
            return request
        }
        .respondToRateLimiting(
            retries: retries,
            fallback: { ExponentialBackoffStrategy(initialDelay: .seconds(1), maxCount: maxCount) },
            maximumWait: maximumWait,
            retryingNonIdempotentMethods: retryingNonIdempotentMethods
        )
        check(StubProtocol.received.isEmpty, "the work sent a request before execute()")
        let outcome = execute(work)

        let received = StubProtocol.received.count
        let sleeps = recordingClock.sleeps
        let context = "\(method), retries \(retries), attempts \(maxCount), maximum \(String(describing: maximumWait)), over \(answers.map(\.headerFields)) of \(answers.map(\.status))"
        check(received == model.sent, "\(context): sent \(received), modelled \(model.sent)")
        check(sleeps == Array(model.sleeps.joined()), "\(context): slept \(sleeps), modelled \(model.sleeps)")
        let expectedStatus = model.finalAnswer.status
        switch outcome {
        case .success(let output):
            check(expectedStatus < 400, "\(context): returned \(output.response.status.code), modelled \(expectedStatus)")
            check(output.response.status.code == expectedStatus, "\(context): returned \(output.response.status.code), modelled \(expectedStatus)")
        case .failure(let error as any HTTPError):
            check(error.status.code == expectedStatus, "\(context): threw \(error.status.code), modelled \(expectedStatus)")
            check((error is HTTPClientError) == (expectedStatus < 500), "\(context): a \(expectedStatus) threw \(type(of: error))")
            let retryAfter = error.response?.headerFields[.retryAfter]
            check(retryAfter == model.finalAnswer.headerFields["Retry-After"], "\(context): the error carried Retry-After \(retryAfter ?? "none")")
            check(error.request?.method == method, "\(context): the error's request is a \(String(describing: error.request?.method))")
        case .failure(let error):
            check(false, "\(context): threw \(error), modelled \(expectedStatus)")
        }
    }

    /// The naive walk over the answers: the requests sent, the sleeps before each, and the answer
    /// it stops at.
    static func rateLimitModel(
        _ answers: [RateLimitAnswer], method: HTTPRequest.Method, retryingNonIdempotentMethods: Bool,
        retries: UInt, maxCount: UInt, maximumWait: Duration?
    ) -> RateLimitModel {
        func answer(_ request: Int) -> RateLimitAnswer { answers[min(request, answers.count) - 1] }
        var model = RateLimitModel(finalAnswer: answer(1))
        var retriesLeft = retries
        var immediateSpent = false
        var backoffs: UInt = 0
        while true {
            let current = answer(model.sent)
            model.finalAnswer = current
            guard current.status == 429 || current.status == 503,
                  retryingNonIdempotentMethods || idempotentMethods.contains(method),
                  retriesLeft > 0 else { return model }
            var sleeps: [Duration] = []
            if let serverWait = current.serverWait, serverWait > .zero || !immediateSpent {
                if let maximumWait, serverWait > maximumWait { return model }
                if serverWait > .zero {
                    sleeps = [serverWait]
                } else {
                    immediateSpent = true
                }
            } else {
                backoffs += 1
                guard maxCount == .max || backoffs < maxCount else { return model }
                sleeps = [.seconds(1 << (backoffs - 1))]
            }
            retriesLeft -= 1
            model.sleeps.append(sleeps)
        }
    }

    /// Counts the requests the work builds, from inside its request modifier.
    final class Attempts: Sendable {
        private let count = Mutex(0)

        /// The number of the request being built, from 1.
        func next() -> Int {
            count.withLock { count in
                count += 1
                return count
            }
        }
    }
}

/// A clock that records every sleep and returns at once, its time jumping to each deadline.
final class RecordingClock: Clock, Sendable {
    struct Instant: InstantProtocol {
        var offset: Duration

        func advanced(by duration: Duration) -> Instant { Instant(offset: offset + duration) }
        func duration(to other: Instant) -> Duration { other.offset - offset }
        static func < (lhs: Instant, rhs: Instant) -> Bool { lhs.offset < rhs.offset }
    }

    // Behind a Mutex: the work sleeps in its own task while the fuzzer's thread reads the sleeps.
    private let state = Mutex<(now: Instant, sleeps: [Duration])>((Instant(offset: .zero), []))

    var now: Instant { state.withLock { $0.now } }
    var minimumResolution: Duration { .zero }

    /// The sleeps since the last ``reset()``, oldest first.
    var sleeps: [Duration] { state.withLock { $0.sleeps } }

    /// Forgets the sleeps and starts time over.
    func reset() {
        state.withLock { $0 = (Instant(offset: .zero), []) }
    }

    func sleep(until deadline: Instant, tolerance: Duration?) async throws {
        try Task.checkCancellation()
        state.withLock { state in
            state.sleeps.append(state.now.duration(to: deadline))
            state.now = max(state.now, deadline)
        }
    }
}
