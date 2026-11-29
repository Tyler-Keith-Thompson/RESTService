# Handling rate limits

Wait as long as a server asks before sending a request again, with a fallback for when it doesn't
say.

## Overview

A request is never retried and never waits on its own; retrying is an operator you add to the
work. A server that wants a client to slow down answers with a status that says so, and often with
a `Retry-After` field saying how long to wait. RESTService reads that field as a typed value, and
its
``Afluent/AsynchronousUnitOfWork/respondToRateLimiting(retries:fallback:maximumWait:retryingNonIdempotentMethods:)``
operator waits it out and sends the request again.

### The statuses that ask for a wait

A 429 Too Many Requests (RFC 6585 §4) says the client sent too many requests in a given time, and
throws ``HTTPClientError/tooManyRequests``. A 503 Service Unavailable (RFC 9110 §15.6.4) says the
server is overloaded or down for maintenance for now, and throws
``HTTPServerError/serviceUnavailable``. Either may carry a `Retry-After` field (RFC 9110 §10.2.3),
and neither has to. ``HTTPTypes/HTTPResponse/isRateLimited`` is true for a 429.

### Reading Retry-After yourself

``HTTPTypes/HTTPResponse/retryAfter(receivedAt:)`` parses the response's `Retry-After` field into
a ``RetryAfter``, whether it is a number of seconds or a date in any form RFC 9110 has a recipient
accept, and ``RetryAfter/delay(after:)`` turns it into a `Duration` counted from when the response
arrived. It gives `nil` when the response has no such field, and a value that is neither form
throws ``MalformedRetryAfter``. A number of seconds past 2^31 (about 68 years) reads as 2^31, as
RFC 9111 §1.2.2 has a recipient read one too large, and no wait `delay(after:)` gives is longer,
so any of them can be slept on a `ContinuousClock`.

```swift
func profileWaitingOnce(at url: URL, from client: any RESTService, clock: some Clock<Duration>) async throws -> Data {
    do {
        return try await client.get(url).execute().data
    } catch let error as HTTPClientError where error == .tooManyRequests {
        let receivedAt = Date()
        guard let retryAfter = try error.response?.retryAfter(receivedAt: receivedAt) else { throw error }
        try await clock.sleep(for: retryAfter.delay(after: receivedAt))
        return try await client.get(url).execute().data
    }
}
```

### Retrying with the operator

`respondToRateLimiting` sends a request answered with a 429 or a 503 again, three times by
default, each time after the wait its `Retry-After` asks for. The wait is exact, without jitter,
as jitter could retry sooner than the server asked. Once the retries are spent, the last error is
thrown with its request, response and body. Other errors, other error statuses included, pass
through unchanged.

```swift
func profile(at url: URL, from client: any RESTService) async throws -> Data {
    try await client.get(url)
        .respondToRateLimiting(
            fallback: { ExponentialBackoffStrategy(initialDelay: .milliseconds(800), maxDelay: .seconds(60), jitter: .full()) },
            maximumWait: .seconds(120)
        )
        .execute()
        .data
}
```

Each retry runs the work again, so the request modifier builds a fresh request, with a token read
afresh. The waits run on ``DependencyInjection/Container/RESTServiceClock``, which the operator
resolves when it is applied. A `Retry-After` date is measured from the response's `Date` field,
the server's own clock, or from ``DependencyInjection/Container/RESTServiceNow`` when the
response has none that parses.

### The fallback strategy

A response with no `Retry-After`, or one that doesn't parse, waits the next backoff of the
strategy `fallback` builds instead: the server still asked the client to slow down, even if it
didn't say for how long. Afluent's `ExponentialBackoffStrategy` with jitter suits it: jitter
spreads clients that were refused together, so they don't come back together. `fallback` builds
a fresh strategy for each execution, so every request gets the whole backoff, and one closure can
be stored and handed to every request. When the strategy declines, because its attempts are
spent, the retries end and the last error is thrown.

A `Retry-After` that asks for no wait, `0` or a date already past, retries at once the first
time, and waits the fallback after that, as an immediate retry more than once only adds load the
server just refused.

### Bounding the wait

`maximumWait` is the longest `Retry-After` to wait out. A longer one ends the retries at once,
without waiting, and throws the 429 or 503, so the caller can tell the user to come back later.
With `nil`, the default, the operator waits as long as the server asks. To bound the whole call,
retries and waits together, put a `timeout` outside the operator; it throws `TimeoutError`
instead.

### Methods that aren't idempotent

Only requests with an idempotent method (GET, HEAD, OPTIONS, TRACE, PUT and DELETE) are sent
again, as RFC 9110 §9.2.2 asks of a client that retries on its own, since neither status says the
request wasn't applied. The method is read from the error's request, the one sent. Pass
`retryingNonIdempotentMethods: true` for a POST or PATCH that is safe to repeat, such as one
carrying an idempotency key the server uses to apply it once:

```swift
extension HTTPField.Name {
    // A token, the only thing the initializer checks, so the unwrap can't fail.
    static let idempotencyKey = HTTPField.Name("Idempotency-Key")!
}

func placeOrder(_ order: Data, key: String, at url: URL, with client: any RESTService) async throws -> HTTPResponse.Status {
    try await client.post(url, body: order) {
        var request = $0
        request.headerFields[.idempotencyKey] = key
        return request
    }
    .respondToRateLimiting(
        fallback: { ExponentialBackoffStrategy(initialDelay: .seconds(1), maxDelay: .seconds(30), jitter: .full()) },
        retryingNonIdempotentMethods: true
    )
    .execute()
    .response
    .status
}
```

### Transport failures

`respondToRateLimiting` retries only answers that ask for a wait. A request that got no answer
throws ``RESTServiceError/transportFailed(_:)``, and Afluent's `retry` composes outside the
operator to send it again:

```swift
func resilientProfile(at url: URL, from client: any RESTService) async throws -> Data {
    try await client.get(url)
        .respondToRateLimiting(fallback: {
            ExponentialBackoffStrategy(initialDelay: .seconds(1), maxDelay: .seconds(30), jitter: .full())
        })
        .retry(2, on: RESTServiceError.self)
        .execute()
        .data
}
```

`retry(_:on:)` with ``RESTServiceError`` retries every case of it, so it also retries a request
that can't be sent, which fails again the same way without reaching the server. Each `retry` runs
the whole chain above it again, rate limiting included, so a retried request gets the full
`retries` and a fresh fallback strategy. `CancellationError` is never retried.

### Logging

Each retry logs an `info` record to ``DependencyInjection/Container/RESTServiceLogger`` as it is
sent, with the request's method and host, the status it waited out, `cause` set to `throttled`,
and the wait, or `fallback` when the fallback strategy chose it. A wait that is cancelled, and
giving up, log nothing of their own: the client already logged the last 429 or 503 as a `notice`.

### Testing

A test registers a `TestClock` on ``DependencyInjection/Container/RESTServiceClock`` and a fixed
date on ``DependencyInjection/Container/RESTServiceNow``, then advances the clock past the wait.
<doc:TestingCodeThatUsesTheClient> shows how.
