// retryTransportFailures against the naive model RetryTransportFailuresPropertyTests walks,
// extended with the waits. Each input picks a run of answers (2xx, 404, 408, 429, 500 and 503
// statuses, a plain URLResponse, and transport failures: codes that never reached the server,
// codes after which the request may have been applied, and codes that aren't retried), a method,
// whether non-idempotent methods are retried, the retry count and the backoff's attempt limit.
// The session answers in order and repeats its last answer; the clock records each sleep and
// returns at once.
//
// The model walks the answers: a failure that never reached the server, for any method, or a
// timeout, a lost connection or a 408, for an idempotent method (or any, opted in), is sent again
// while retries remain, after the backoff's k-th sleep of 2^(k-1) seconds, or ends the retries
// once k reaches the attempt limit. Before each request is sent (inside the request modifier) the
// requests sent and the sleeps taken so far must match the model's; after the work ends, so must
// the totals and the outcome: the answer the walk stopped at, returned for a 2xx, thrown as its
// class's error carrying the request as sent for an error status, transportFailed with its code
// and the request as sent for a failure, or notHTTPResponse. Nothing may trap.

import Afluent
import Clocks
import DependencyInjection
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import FuzzSupport
import HTTPTypes
import RESTService

extension FuzzRESTService {
    /// An answer the session can give, and whether the operator may send its request again: for
    /// any method, only for one it can repeat, or never.
    struct TransportAnswer: Sendable {
        var form: StubProtocol.Form
        var status: Int = 200
        var retried: Retried
    }

    enum Retried: Sendable {
        case anyMethod, repeatableMethod, never
    }

    static let transportAnswers: [TransportAnswer] = [
        TransportAnswer(form: .http, status: 200, retried: .never),
        TransportAnswer(form: .http, status: 201, retried: .never),
        TransportAnswer(form: .http, status: 404, retried: .never),
        TransportAnswer(form: .http, status: 408, retried: .repeatableMethod),
        TransportAnswer(form: .http, status: 429, retried: .never),
        TransportAnswer(form: .http, status: 500, retried: .never),
        TransportAnswer(form: .http, status: 503, retried: .never),
        TransportAnswer(form: .notHTTP, retried: .never),
        TransportAnswer(form: .failure(.cannotFindHost), retried: .anyMethod),
        TransportAnswer(form: .failure(.dnsLookupFailed), retried: .anyMethod),
        TransportAnswer(form: .failure(.cannotConnectToHost), retried: .anyMethod),
        TransportAnswer(form: .failure(.notConnectedToInternet), retried: .anyMethod),
        TransportAnswer(form: .failure(.dataNotAllowed), retried: .anyMethod),
        TransportAnswer(form: .failure(.internationalRoamingOff), retried: .anyMethod),
        TransportAnswer(form: .failure(.callIsActive), retried: .anyMethod),
        TransportAnswer(form: .failure(.timedOut), retried: .repeatableMethod),
        TransportAnswer(form: .failure(.networkConnectionLost), retried: .repeatableMethod),
        TransportAnswer(form: .failure(.badURL), retried: .never),
        TransportAnswer(form: .failure(.secureConnectionFailed), retried: .never),
        TransportAnswer(form: .failure(.badServerResponse), retried: .never),
        // No task is cancelled, so the client throws it as a transport failure, not retried.
        TransportAnswer(form: .failure(.cancelled), retried: .never),
        TransportAnswer(form: .failure(.unknown), retried: .never),
    ]

    /// What the model expects after the walk: the requests sent, the sleeps before them, and the
    /// answer the walk stopped at.
    struct TransportModel {
        var sleeps: [[Duration]] = [[]]
        var finalAnswer: TransportAnswer

        var sent: Int { sleeps.count }
    }

    static func fuzzRetryingTransportFailures(_ input: inout FuzzInput) {
        let answers = (0 ..< input.int(in: 1 ... 8)).map { _ in transportAnswers[input.int(below: transportAnswers.count)] }
        let method = rateLimitMethods[input.int(below: rateLimitMethods.count)]
        let retryingNonIdempotentMethods = input.int(below: 2) == 1
        let retries = UInt(input.int(in: 0 ... 6))
        let maxCount = fallbackAttempts[input.int(below: fallbackAttempts.count)]
        let model = transportModel(answers, method: method, retryingNonIdempotentMethods: retryingNonIdempotentMethods, retries: retries, maxCount: maxCount)

        StubProtocol.reset(answering: answers.map { StubProtocol.Answer(status: $0.status, headerFields: [:], body: Data(), form: $0.form) })
        recordingClock.reset()
        // A literal URL, so the request always builds; a trap here would fire on the first input.
        let url = URL(string: "https://api.example.com/users")!
        let client = Container.RESTService(RESTServiceConfiguration(session: session))
        let attempts = Attempts()
        let work = client.request(url, method: method, body: nil) { request in
            // About to send request `attempt`: everything before it must be as modelled.
            let attempt = attempts.next()
            let sent = StubProtocol.received.count
            let sleeps = recordingClock.sleeps
            check(attempt <= model.sent, "\(method) over \(answers.map(\.form)) sent request \(attempt), modelled \(model.sent)")
            check(sent == attempt - 1, "\(method): request \(attempt) built after \(sent) were sent")
            check(sleeps == Array(model.sleeps[0 ..< attempt].joined()), "\(method) over \(answers.map(\.form)): slept \(sleeps) before request \(attempt), modelled \(model.sleeps[0 ..< attempt])")
            return request
        }
        .retryTransportFailures(
            retries: retries,
            backoff: { ExponentialBackoffStrategy(initialDelay: .seconds(1), maxCount: maxCount) },
            retryingNonIdempotentMethods: retryingNonIdempotentMethods
        )
        check(StubProtocol.received.isEmpty, "the work sent a request before execute()")
        let outcome = execute(work)

        let received = StubProtocol.received.count
        let sleeps = recordingClock.sleeps
        let context = "\(method), opted in \(retryingNonIdempotentMethods), retries \(retries), attempts \(maxCount), over \(answers.map(\.form)) of \(answers.map(\.status))"
        check(received == model.sent, "\(context): sent \(received), modelled \(model.sent)")
        check(sleeps == Array(model.sleeps.joined()), "\(context): slept \(sleeps), modelled \(model.sleeps)")
        let expected = model.finalAnswer
        switch (expected.form, outcome) {
        case (.http, .success(let output)):
            check(expected.status < 400 && output.response.status.code == expected.status, "\(context): returned \(output.response.status.code), modelled \(expected.status)")
        case (.http, .failure(let error as any HTTPError)):
            check(error.status.code == expected.status, "\(context): threw \(error.status.code), modelled \(expected.status)")
            check(error.request?.method == method, "\(context): the error's request is a \(String(describing: error.request?.method))")
        case (.notHTTP, .failure(let error as RESTServiceError)):
            check(error == .notHTTPResponse, "\(context): threw \(error), modelled notHTTPResponse")
        case (.failure(let code), .failure(RESTServiceError.transportFailed(let error, let request))):
            check(error.code == code, "\(context): threw \(error.code), modelled \(code)")
            check(request?.method == method, "\(context): the failure's request is a \(String(describing: request?.method))")
        case (_, .success(let output)):
            check(false, "\(context): returned \(output.response.status.code), modelled \(expected.form)")
        case (_, .failure(let error)):
            check(false, "\(context): threw \(error), modelled \(expected.form) \(expected.status)")
        }
    }

    /// The naive walk over the answers: the requests sent, the sleeps before each, and the answer
    /// it stops at.
    static func transportModel(
        _ answers: [TransportAnswer], method: HTTPRequest.Method, retryingNonIdempotentMethods: Bool,
        retries: UInt, maxCount: UInt
    ) -> TransportModel {
        func answer(_ request: Int) -> TransportAnswer { answers[min(request, answers.count) - 1] }
        var model = TransportModel(finalAnswer: answer(1))
        var retriesLeft = retries
        var backoffs: UInt = 0
        while true {
            let current = answer(model.sent)
            model.finalAnswer = current
            let isRetried = switch current.retried {
            case .anyMethod: true
            case .repeatableMethod: retryingNonIdempotentMethods || idempotentMethods.contains(method)
            case .never: false
            }
            guard isRetried, retriesLeft > 0 else { return model }
            backoffs += 1
            guard maxCount == .max || backoffs < maxCount else { return model }
            retriesLeft -= 1
            model.sleeps.append([.seconds(1 << (backoffs - 1))])
        }
    }
}
