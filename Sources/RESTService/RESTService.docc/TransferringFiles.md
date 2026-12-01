# Uploading and downloading files

Send a file as a request's body and write a response's body to a file, a chunk at a time, and
show how far each transfer has got.

## Overview

``RESTService/upload(_:method:fromFile:requestModifier:)`` sends the file at a URL as the request's
body. It reads the file in chunks of 64 KiB as the transport sends them, so the file never sits in
memory whole, and the request carries a `Content-Length` of the file's size. The work gives a
``RESTServiceResponse`` with the response's body, as ``RESTService/post(_:body:requestModifier:)``
does. An upload is a POST unless you name another method.

```swift
func uploadPhoto(at file: URL, to url: URL, with client: any RESTService) async throws -> RESTServiceResponse {
    try await client.upload(url, method: .put, fromFile: file).execute()
}
```

The file is opened when the work runs, not when you call `upload`. A file that isn't there throws
``FileTransferError/fileReadNoSuchFile``, and one that can't be read (a directory, say) throws
``FileTransferError/fileReadUnknown``, before anything is sent. Each execution opens the file
again from its start, so a retry sends it whole.

``RESTService/download(_:method:to:requestModifier:)`` writes the response's body to a file as it
arrives, and gives a ``RESTServiceDownloadResponse``: the `HTTPResponse`, the URL it came from, and
the file it wrote.

```swift
func downloadReport(from url: URL, to file: URL, with client: any RESTService) async throws -> RESTServiceDownloadResponse {
    try await client.download(url, to: file).execute()
}
```

### What a download leaves behind

The body is written to a new file in the destination's directory and moved onto the destination
once it has all arrived, replacing any file there. Until then the destination holds what it held
before. A download that fails partway, loses its connection or is cancelled removes what it wrote,
so the destination never holds part of a body.

Only a 2xx status writes the file. A 4xx or 5xx throws ``HTTPClientError`` or ``HTTPServerError``
with the body's first 1 MiB, as ``RESTService/streamRequest(_:method:body:requestModifier:consumingResponse:)``
does, and writes nothing. A 1xx or 3xx writes nothing either, and gives a
``RESTServiceDownloadResponse`` whose ``RESTServiceDownloadResponse/fileURL`` is `nil`. So a 304
Not Modified to a conditional request leaves the copy you have in place.

The destination's directory must exist. A destination that isn't a file URL, or whose directory
can't be written to, throws ``FileTransferError/fileWriteUnknown`` before anything is sent, and a
write that fails while the body arrives (a full disk, say) throws it too.

### Showing progress

Apply ``Afluent/AsynchronousUnitOfWork/transferEvents()`` to any unit of work, a download or an
upload included, to read its progress as values. Iterating the sequence executes the work, and
gives a ``TransferEvent`` each time more of a body has been transferred:
``TransferEvent/uploadProgress(_:)`` as the transport reads the request's body,
``TransferEvent/downloadProgress(_:)`` as the response's body arrives, and finally
``TransferEvent/completed(_:)`` with the work's output. Each ``TransferProgress`` has the bytes so
far and the body's size when it is known: a file's size for an upload, and the response's
`Content-Length` for a download. Its ``TransferProgress/fractionCompleted`` is `nil` when the size
isn't known.

Map the events to the states your screen shows:

```swift
enum ReportDownload: Equatable {
    case downloading(fractionCompleted: Double?)
    case downloaded(URL)
    case notModified
}

func reportDownload(from url: URL, to file: URL, with client: any RESTService) -> some AsyncSequence<ReportDownload, any Error> {
    client.download(url, to: file).transferEvents().map { event in
        switch event {
        case .uploadProgress: .downloading(fractionCompleted: nil)
        case .downloadProgress(let progress): .downloading(fractionCompleted: progress.fractionCompleted)
        case .completed(let download): download.fileURL.map(ReportDownload.downloaded) ?? .notModified
        }
    }
}
```

The values for one body only grow, and the last is the body's whole size. A reader slower than the
transfer gets the newest value rather than every one in between. Apply the work's operators first
and `transferEvents()` last: a retry sends the body again, so its progress starts again from zero.

Stopping the iteration, or cancelling the task iterating it, cancels the work. Only cancelling the
task waits for the work to stop: its iteration throws `CancellationError` once a download has
removed what it wrote. A `break` out of the loop cancels the work without waiting, so the partial
file may still be there when the code after the loop runs. When that matters, iterate in a task,
cancel the task and await it.

The sequence holds the one unit of work it was made from, and each iteration executes that work
again. What the work keeps between executions carries over: a retry's budget and a backoff's count
are spent across iterations, and work cancelled in one iteration stays cancelled, so the next
throws `CancellationError`. To transfer again, call `download` or `upload` again and iterate the new
work's events.

### How each transport keeps files out of memory

Over AsyncHTTPClient, and over a `URLSession` on Apple platforms, both bodies stream, so a file
passes through memory a chunk at a time and progress arrives as each chunk does. On Linux, the
URLSession transport collects both bodies in memory, as <doc:StreamingBodies> describes, so a
whole file passes through memory there: an upload reports its progress as the file is read into
memory, before it is sent, and a download reports its body once, whole, after it has arrived. To
keep large files out of memory on Linux, send over RESTServiceAsyncHTTPClient.

### Testing code that transfers files

`upload` and `download` are requirements of ``RESTService/RESTService``, so a mock client
answers them with no file read or written. Stub the one your code calls:

```swift
let download = RESTServiceDownloadResponse(response: HTTPResponse(status: .ok), url: url, fileURL: file)
let mock = MockRESTService()
given(mock)
    .download(.any, method: .any, to: .any, requestModifier: .any)
    .willProduce { _, _, _, _ in DeferredTask { download }.eraseToAnyUnitOfWork() }
```

A test of the real client puts a mock transport in its configuration, as
<doc:TestingCodeThatUsesTheClient> does, and stubs ``RESTServiceTransport/stream(_:body:)``. Its
stub reads the request body it is handed to see what an upload sent, and answers a download with a
body the test feeds a chunk at a time. Those tests read and write real files, so give each one a
directory of its own.
