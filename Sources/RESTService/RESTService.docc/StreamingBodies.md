# Streaming bodies

Read a response's body as it arrives, and send a request body as you produce it, without holding
either in memory.

## Overview

``RESTService/get(_:requestModifier:)`` and the other methods return the whole body once it has
arrived. For a download too large to hold, or one to show progress on, call
``RESTService/streamRequest(_:method:body:requestModifier:consumingResponse:)`` instead. It sends
the request when the work is executed and hands a closure of yours a
``RESTServiceStreamedResponse``: the `HTTPResponse`, its ``RESTServiceStreamedResponse/url``, and
its ``RESTServiceStreamedResponse/body``, an `HTTPBody` from swift-openapi-runtime that you read a
chunk at a time with `for try await`. What the closure returns is the work's output.

```swift
func downloadExport(from url: URL, to file: FileHandle, with client: any RESTService) async throws -> Int {
    try await client.streamRequest(url) { streamed in
        var written = 0
        for try await chunk in streamed.body {
            try file.write(contentsOf: chunk)
            written += chunk.count
        }
        return written
    }
    .execute()
}
```

The transfer lasts as long as the closure runs. Read the body inside it: once the closure returns,
whatever it didn't read is abandoned and the connection is closed or released. Don't return the
response or its body from the closure, or keep either past it. The compiler allows it, but
cancelling the work would then no longer stop the transfer. The request is
built as every other method builds it, from the configuration's base URL and header fields and
the request modifier, and a HEAD response's body is empty.

### Sending a body as you produce it

The `body` is an `HTTPBody` too. Make one from any asynchronous sequence of byte chunks, and give
its length when you know it: the request then carries a `Content-Length`, and otherwise its body
is sent in chunks (RFC 9112 §7.1). An `HTTPBody` made from `Data` or a string has its length
already.

```swift
func uploadRecording(_ chunks: AsyncStream<ArraySlice<UInt8>>, byteCount: Int64, to url: URL, with client: any RESTService) async throws -> HTTPResponse.Status {
    let body = HTTPBody(chunks, length: .known(byteCount), iterationBehavior: .single)
    return try await client.streamRequest(url, method: .put, body: body) { streamed in
        streamed.response.status
    }
    .execute()
}
```

A body whose sequence can be read only once, as an `AsyncStream` can, says so with
`IterationBehavior.single`. The first execution whose transport starts reading it sends it. If
the work runs again, or is retried, after that, the transport's first read of the body throws
``RESTServiceError/invalidRequest`` and none of the body goes out again. An execution that failed
before its transport read the body, such as one that failed with ``TransportFailure/notSent``,
leaves it whole, so a retry still sends it. A body made with `.multiple` is read again by each
execution. A redirect that would send the body again
isn't followed, and is the answer; one that changes the method to GET is followed without it.

### Error statuses

A 4xx or 5xx throws ``HTTPClientError`` or ``HTTPServerError`` before the closure runs, as the
other methods do, so the closure sees only a 1xx, 2xx or 3xx. The error's ``HTTPError/data`` is
the body's first 1 MiB, enough for a problem description without holding an unbounded body, and
the rest is left unread.

```swift
func downloadOrExplain(from url: URL, to file: FileHandle, with client: any RESTService) async throws -> Int {
    do {
        return try await downloadExport(from: url, to: file, with: client)
    } catch let error as any HTTPError {
        let problem = try error.problemDetails()
        throw ExportRefused(status: error.status, title: problem?.title)
    }
}
```

### Failures and cancellation

A transport failure before the response arrives throws
``RESTServiceError/transportFailed(_:request:)``, as it does for the other methods. One partway
through the body, such as a dropped connection, throws the same error from the `for try await`
that reads the body, with ``TransportFailure/connectionLost``. An error the closure throws
reaches the caller unchanged.

Cancelling the work, or the task executing it, stops the transfer: the body's next read throws
`CancellationError` and the transport closes the connection or cancels its task.

```swift
let download = Task {
    try await downloadExport(from: url, to: file, with: client)
}
// Later, when the person taps Cancel:
download.cancel()
```

### How each transport streams

Over AsyncHTTPClient both bodies stream, and the response's is read from the connection only as
fast as the closure reads it. Over a `URLSession` on Apple platforms both stream, and bytes that
arrive before the closure reads them wait in memory. On Linux, swift-corelibs-foundation can't
stream either through a session the transport doesn't own, so the URLSession transport collects
the request body before sending it and the response body before the closure runs. The closure
then gets the body as one chunk, and a connection lost partway throws before it runs. Each
transport's article has the details.

### Testing a streamed request

A test replaces the transport, as <doc:TestingCodeThatUsesTheClient> does, and stubs its
``RESTServiceTransport/stream(_:body:)`` with a ``RESTServiceStreamedResponse`` whose body is a
stream the test feeds, so it decides when each chunk arrives. A mock client stubs
``RESTService/streamRequest(_:method:body:requestModifier:consumingResponse:)`` with the work to
return, as it stubs any other method.
