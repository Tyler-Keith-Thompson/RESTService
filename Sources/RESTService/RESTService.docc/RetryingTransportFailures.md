# Retrying transport failures

Send a request again when it got no answer, or a 408, as far as RFC 9110 lets a client repeat it.

## Overview

A request is never retried on its own; retrying is an operator you add to the work.
``Afluent/AsynchronousUnitOfWork/retryTransportFailures(retries:backoff:retryingNonIdempotentMethods:)``
sends a request again after a failure to deliver it, once by default, after a short backoff.

```swift
func profileRetryingOnce(at url: URL, from client: any RESTService) async throws -> Data {
    try await client.get(url)
        .retryTransportFailures()
        .execute()
        .data
}
```

### What is retried

Whether a request can be sent again depends on whether it may have reached the server. RFC 9110
§9.2.2 lets a client repeat an idempotent request "if a communication failure occurs before the
client is able to read the server's response", and says a client "SHOULD NOT automatically retry
a request with a non-idempotent method unless it has some means to know that the request
semantics are actually idempotent, regardless of the method, or some means to detect that the
original request was never applied." So the operator sorts each failure into one of three groups.

- The request never reached the server: ``RESTServiceError/transportFailed(_:request:)`` with a
  `URLError` of `cannotFindHost`, `dnsLookupFailed`, `cannotConnectToHost`,
  `notConnectedToInternet`, `dataNotAllowed`, `internationalRoamingOff` or `callIsActive`. No
  connection was made, so the request can't have been applied, and it is sent again whatever its
  method.
- The request may have been applied: `timedOut` or `networkConnectionLost`, and a 408 Request
  Timeout, which throws ``HTTPClientError/requestTimeout`` and for which RFC 9110 §15.5.9 says
  "the client MAY repeat that request". These are sent again only for a method RFC 9110 calls
  idempotent: GET, HEAD, OPTIONS, TRACE, PUT and DELETE.
- Everything else passes through unchanged: other `URLError` codes (a bad URL, a failed
  certificate check, `cancelled`), ``RESTServiceError/invalidRequest``,
  ``RESTServiceError/notHTTPResponse``, every other error status, 5xx included, and
  `CancellationError`.

The method is read from the error's request, the one sent after the request modifier ran, so a
modifier that turns a GET into a POST is treated as a POST.

### How many times, and how long to wait

`retries` defaults to `1`, as RFC 9110 §9.2.2 also says a client "SHOULD NOT automatically retry a
failed automatic retry". Before each retry the operator waits the next backoff of the strategy
`backoff` builds, on ``DependencyInjection/Container/RESTServiceClock``. By default that is an
`ExponentialBackoffStrategy` starting at 1 second and doubling up to 30 seconds, with full jitter,
so clients that failed together don't all come back together. RFC 9110 sets no wait, so pick one
that suits the service:

```swift
func feed(at url: URL, from client: any RESTService) async throws -> Data {
    try await client.get(url)
        .retryTransportFailures(retries: 3, backoff: {
            ExponentialBackoffStrategy(initialDelay: .milliseconds(500), maxDelay: .seconds(10), jitter: .full())
        })
        .execute()
        .data
}
```

`backoff` builds a fresh strategy for each execution, so every request gets the whole backoff, and
one closure can be stored and handed to every request. When the strategy declines, because its
attempts are spent, the retries end and the last error is thrown, as it is once `retries` are
spent. Each retry runs the work again, so the request modifier builds a fresh request. To bound
the whole call, put a `timeout` outside the operator; it throws `TimeoutError` instead.

### Methods that aren't idempotent

A POST or PATCH that timed out may have been applied, so it is not sent again by default. Pass
`retryingNonIdempotentMethods: true` for one that is safe to repeat, such as one carrying an
idempotency key the server uses to apply it once (the `idempotencyKey` field name is declared in
<doc:HandlingRateLimits>):

```swift
func submitPayment(_ payment: Data, key: String, at url: URL, with client: any RESTService) async throws -> HTTPResponse.Status {
    try await client.post(url, body: payment) {
        var request = $0
        request.headerFields[.idempotencyKey] = key
        return request
    }
    .retryTransportFailures(retryingNonIdempotentMethods: true)
    .execute()
    .response
    .status
}
```

A POST whose host couldn't be found is sent again without the opt-in, as it never reached the
server.

### With rate limiting

The operator passes a 429 or 503 through unchanged, and
``Afluent/AsynchronousUnitOfWork/respondToRateLimiting(retries:fallback:maximumWait:retryingNonIdempotentMethods:)``
passes a transport failure through, so the two stack in either order. A caller usually puts rate
limiting inside: a transport retry then runs the rate limiting again, with its full `retries` and a
fresh fallback strategy, and a rate-limited retry that loses its connection is still retried.

```swift
func resilientProfile(at url: URL, from client: any RESTService) async throws -> Data {
    try await client.get(url)
        .respondToRateLimiting(fallback: {
            ExponentialBackoffStrategy(initialDelay: .seconds(1), maxDelay: .seconds(30), jitter: .full())
        })
        .retryTransportFailures()
        .execute()
        .data
}
```

### Logging

Each retry logs an `info` record to ``DependencyInjection/Container/RESTServiceLogger`` as it is
sent, "Retrying a request after a transport failure", with the request's method and host and its
`cause`: the `URLError` code's name, such as `timedOut`, or `requestTimeout` for a 408. A wait that
is cancelled, and giving up, log nothing of their own: the client already logged the last failure
as a `notice`.

### Testing

Have the test's `URLProtocol` stub fail a request with `URLError(.timedOut)`, or have a mock throw
`RESTServiceError.transportFailed(URLError(.timedOut), request: request)`. A failure made without
a request has no method to call idempotent, so after a timeout only
`retryingNonIdempotentMethods: true` retries it. Register a `TestClock` on
``DependencyInjection/Container/RESTServiceClock`` and advance it past the backoff, as
<doc:TestingCodeThatUsesTheClient> shows for rate limits.
