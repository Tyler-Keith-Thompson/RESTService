# Handling rate limits

Wait as long as a server asks before sending a request again, with a fallback for when it doesn't
say.

## Overview

A request is never retried and never waits on its own; retrying is an operator you add to the
work. A server that wants a client to slow down answers with a status that says so, and often with
a `Retry-After` field saying how long to wait, or a `RateLimit` field saying how much quota is
left. RESTService reads those fields as typed values, and its
``Afluent/AsynchronousUnitOfWork/respondToRateLimiting(retries:fallback:maximumWait:retryingNonIdempotentMethods:)``
operator waits them out and sends the request again.

### The statuses that ask for a wait

A 429 Too Many Requests (RFC 6585 §4) says the client sent too many requests in a given time, and
throws ``HTTPClientError/tooManyRequests``. A 503 Service Unavailable (RFC 9110 §15.6.4) says the
server is overloaded or down for maintenance for now, and throws
``HTTPServerError/serviceUnavailable``. Either may carry a `Retry-After` field (RFC 9110 §10.2.3),
and neither has to. ``HTTPTypes/HTTPResponse/isRateLimited`` is true for a 429.

### Reading Retry-After yourself

``HTTPTypes/HTTPResponse/retryAfterDelay(receivedAt:)`` gives the wait the response's
`Retry-After` field asks for, the same wait the operator uses. A number of seconds counts from when
the response arrived. A date counts from the response's `Date` field, so a client whose clock is
off from the server's still waits as long as the server meant; without a `Date` field that parses,
it counts from when the response arrived. It gives `nil` when the response has no `Retry-After`
field, and a value that is neither a number of seconds nor a date throws ``MalformedRetryAfter``.
A number of seconds past 2^31 (about 68 years) reads as 2^31, as RFC 9111 §1.2.2 has a recipient
read one too large, and no wait is longer, so any of them can be slept on a `ContinuousClock`.

```swift
func profileWaitingOnce(at url: URL, from client: any RESTService, clock: some Clock<Duration>) async throws -> Data {
    do {
        return try await client.get(url).execute().data
    } catch let error as HTTPClientError where error == .tooManyRequests {
        guard let wait = try error.response?.retryAfterDelay(receivedAt: Date()) else { throw error }
        try await clock.sleep(for: wait)
        return try await client.get(url).execute().data
    }
}
```

To look at the field itself, ``HTTPTypes/HTTPResponse/retryAfter(receivedAt:)`` parses it into a
``RetryAfter``: a number of seconds or a date in any form RFC 9110 has a recipient accept.

### Reading the RateLimit fields

The `RateLimit` and `RateLimit-Policy` fields come from an Internet-Draft,
draft-ietf-httpapi-ratelimit-headers-12, which isn't an RFC yet, so a later revision may change
them. ``HTTPTypes/HTTPResponse/rateLimit()`` reads `RateLimit` as a ``RateLimit``: a
``ServiceLimit`` per quota policy, with the quota left (`a`), the effective window in seconds
(`w`), and the partition key (`pk`) and cost (`c`) when the server sends them.
``HTTPTypes/HTTPResponse/rateLimitPolicy()`` reads `RateLimit-Policy` as a ``RateLimitPolicy``: a
``QuotaPolicy`` per policy, with its quota (`q`), quota unit (`qu`), window (`w`) and partition key
(`pk`). Both are Structured Fields Lists (RFC 9651). Unknown parameters are ignored, as the draft
requires. Policy identifiers compare case-insensitively, so `daily`, `DAILY` and `"daily"` name one
policy.

The two fields treat a bad item differently, as the draft does. One malformed `RateLimit` item
throws ``MalformedRateLimit`` for the whole field, as §7 says "Malformed RateLimit header fields
MUST be ignored", so `try?` ignores it. A `RateLimit-Policy` item with a malformed parameter is
left out and the rest are kept (§2.1). The values are hints: §3.1.1 says a positive available
quota is no guarantee that the next request will be served.

```swift
func remainingQuota(of policy: QuotaPolicy.Identifier, in response: HTTPResponse) -> UInt64? {
    // A malformed RateLimit field MUST be ignored (draft-ietf-httpapi-ratelimit-headers-12 §7).
    let serviceLimits = (try? response.rateLimit())?.serviceLimits ?? []
    return serviceLimits.first { $0.policy == policy }?.availableQuota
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
the server's own clock, or from when the response arrived when it has none that parses. RFC 9110
§6.6.1 has an origin server with a clock send `Date` in every 4xx response, a 429 included, and
lets a 503 leave it out.

### Waiting out a RateLimit field

A response with no `Retry-After` that parses waits for the `RateLimit` field's effective window of
a policy with no quota left (`a=0`), as the draft's §7 says "A client SHOULD NOT exceed the
available quota within the time expressed in the effective window parameter". When several
policies have none left, the operator waits for the longest window, since a request any sooner
would exceed that policy's quota. A `Retry-After` that parses always wins, as §7 has it: "the
Retry-After field MUST take precedence and the effective window MAY be ignored." A `RateLimit`
field that doesn't parse is ignored, and so is one where every policy has quota left or gives no
window.

The operator also ignores the `RateLimit` field on a response that came from a cache. §8.4 says
the field "SHOULD be ignored on responses that come from cache", because its values may no longer
be current. A response with an `Age` field (RFC 9111 §5.1) greater than 0 came from a cache, so
the operator waits for its `Retry-After`, or for the fallback's backoff when it has none. With
`Age: 0` the window is waited as usual. An `Age` that doesn't parse counts as from a cache: §5.1
says an `Age` field means the origin server didn't generate or validate the response for this
request.

### Pacing requests before they're refused

`respondToRateLimiting` waits only after a request is refused. To wait before sending, apply
``Afluent/AsynchronousUnitOfWork/pacingToRateLimit()``. After a response whose `RateLimit` field
reports a policy with no quota left, such as `"default";a=0;w=30`, the next paced request to the
same origin waits that window, 30 seconds here, on ``DependencyInjection/Container/RESTServiceClock``
before it is sent. Every response is read, error statuses included, and the same rules apply: the
longest window wins, and a malformed field, a response from a cache and a response with a
`Retry-After` that parses ask for no wait. A later response that reports quota left under the
policy ends its wait.

Pacing is opt-in, and only requests sent by work the operator is applied to wait. What earlier
responses reported is kept by origin and policy in
``DependencyInjection/Container/RESTServiceRateLimitPacer``, which is cached, so every paced
request in a container shares it. Applied outside `respondToRateLimiting`, it paces the retries
too, without adding a second wait. A test that applies it inside `withTestContainer` opts into the
record with `Container.RESTServiceRateLimitPacer.useProduction()`.

### The fallback strategy

When neither a `Retry-After` nor a `RateLimit` field gives a wait, the operator waits the next
backoff of the strategy `fallback` builds instead: the server still asked the client to slow down,
even if it didn't say for how long. Afluent's `ExponentialBackoffStrategy` with jitter suits it:
jitter spreads clients that were refused together, so they don't come back together. `fallback`
builds a fresh strategy for each execution, so every request gets the whole backoff, and one
closure can be stored and handed to every request. When the strategy declines, because its
attempts are spent, the retries end and the last error is thrown.

A `Retry-After` that asks for no wait, `0` or a date already past, or an effective window of `0`,
retries at once the first time, and waits the fallback after that, as an immediate retry more than
once only adds load the server just refused.

### Bounding the wait

`maximumWait` is the longest wait a `Retry-After` or `RateLimit` field may ask for. A longer one
ends the retries at once, without waiting, and throws the 429 or 503, so the caller can tell the
user to come back later. With `nil`, the default, the operator waits as long as the server asks.
To bound the whole call, retries and waits together, put a `timeout` outside the operator; it
throws `TimeoutError` instead.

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
throws ``RESTServiceError/transportFailed(_:request:)``, which it passes through unchanged.
``Afluent/AsynchronousUnitOfWork/retryTransportFailures(retries:backoff:retryingNonIdempotentMethods:)``
sends such a request again, as far as RFC 9110 lets a client repeat it, and stacks with this
operator in either order. <doc:RetryingTransportFailures> shows which order a caller usually wants.

### Logging

Each retry logs an `info` record to ``DependencyInjection/Container/RESTServiceLogger`` as it is
sent, with the request's method and host, the status it waited out, `cause` set to `throttled`,
and the wait, or `fallback` when the fallback strategy chose it. A wait that is cancelled, and
giving up, log nothing of their own: the client already logged the last 429 or 503 as a `notice`.

### Testing

A test registers a `TestClock` on ``DependencyInjection/Container/RESTServiceClock``, then
advances the clock past the wait. A test of a `Retry-After` date gives the stubbed response a
`Date` field too, so the wait is the time between the two.
<doc:TestingCodeThatUsesTheClient> shows how.
