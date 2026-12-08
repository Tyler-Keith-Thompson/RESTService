# Transferring files in the background

Upload and download files through a background `URLSession`, so transfers go on while the app is
suspended or terminated, and pick up the ones that finished after a relaunch.

## Overview

A background `URLSession` hands its transfers to the system, which carries them out whether or
not the app is running. `RESTServiceBackgroundSession` offers that session's uploads and
downloads as units of work, as the client offers its own. It is available on Apple platforms
only, as Linux has no background sessions.

Each transfer goes on after the work that started it is gone. While the app runs, the work waits
for its transfer and gives what the client's
``/RESTService/RESTService/upload(_:method:fromFile:requestModifier:)`` and
``/RESTService/RESTService/download(_:method:to:requestModifier:)`` give. A transfer that finishes
after the app was terminated reaches the app the next time it makes the session, through
`RESTServiceBackgroundSession.completedTransfers`.

### Making the session

Resolve a session from `Container.RESTServiceBackgroundSession` with a
`BackgroundSessionConfiguration` made from `URLSessionConfiguration.background(withIdentifier:)`.
The system knows the session's transfers by its identifier, across launches. A process may have
only one session for an identifier. The factory keeps one per identifier in each container, and
every resolution in that container with that identifier reaches it, so resolve the session in one
container. Code that sets up no container of its own resolves in `Container.default`, which suits
most apps. An app that runs in a container of its own captures it where it sets it up, and
resolves the session inside `withContainer(captured) { ... }`, including where the system wakes the
app, described below. A factory of the app's own keeps the configuration in one place:

```swift
extension Container {
    /// The background session the app's uploads and downloads go over.
    static let backgroundTransfers = Factory { () throws -> any RESTServiceBackgroundSession in
        let configuration = URLSessionConfiguration.background(withIdentifier: "com.example.transfers")
        configuration.sessionSendsLaunchEvents = true
        return Container.RESTServiceBackgroundSession(try BackgroundSessionConfiguration(configuration))
    }
}
```

`BackgroundSessionConfiguration.init(_:userAgent:)` throws `NotBackgroundConfiguration` for a
configuration with no identifier, such as `.default` or `.ephemeral`.

Resolve the session when the app launches, so it exists to receive the transfers an earlier
launch started.

### Uploading and downloading

`RESTServiceBackgroundSession.upload(_:method:fromFile:requestModifier:)` hands the file to the
system, which reads it as it sends it. Leave the file in place until the upload has finished. The
work gives a ``/RESTService/RESTServiceResponse`` with the response's body.

```swift
/// Sends the recording at `file`, which the system goes on sending while the app is suspended.
func upload(recording file: URL) async throws -> RESTServiceResponse {
    try await Container.backgroundTransfers()
        .upload(#URL("https://api.example.com/v1/recordings"), method: .post, fromFile: file) { request in
            var request = request
            request.headerFields[.contentType] = "audio/mp4"
            return request
        }
        .execute()
}
```

A background session has no base URL or default header fields, so each request takes an absolute
URL, and the request modifier adds every field but one. Each request starts with the configuration's
`User-Agent`, `RESTService` by default, as the client's do. Pass another as
`BackgroundSessionConfiguration.init(_:userAgent:)`'s `userAgent`, or `nil` to add none, which
leaves the system to send the session's own. A `User-Agent` the modifier sets replaces the
configuration's. The system follows redirects itself, without
asking the app, so a redirect to another origin keeps the request's header fields, which the
client's transports remove.

`RESTServiceBackgroundSession.download(_:method:to:requestModifier:)` has the system write the
body to a file of its own. For a 2xx status, that file replaces whatever is at the destination, in
one step, before the work hears of it. Any other status leaves the destination as it was: a 4xx or
5xx throws ``/RESTService/HTTPClientError`` or ``/RESTService/HTTPServerError`` with the body's
first 1 MiB, and a 1xx or 3xx gives a ``/RESTService/RESTServiceDownloadResponse`` whose `fileURL`
is `nil`.

While this process waits for a transfer, ``/RESTService/Afluent/AsynchronousUnitOfWork/transferEvents()``
reads its progress, as it does for the client's:

```swift
/// Downloads the episode at `url` to `destination`, giving how much has arrived as it arrives.
func download(episode url: URL, to destination: URL, showing progress: (Double) -> Void) async throws -> URL? {
    for try await event in try Container.backgroundTransfers().download(url, to: destination).transferEvents() {
        switch event {
        case .uploadProgress: break
        case .downloadProgress(let value): progress(value.fractionCompleted ?? 0)
        case .completed(let download): return download.fileURL
        }
    }
    return nil
}
```

The checks the client makes come first, and send nothing when they fail: a file to upload that
isn't there throws ``/RESTService/FileTransferError/fileReadNoSuchFile``, a destination whose
directory doesn't exist throws ``/RESTService/FileTransferError/fileWriteUnknown``, and a URL
without a scheme throws ``/RESTService/RESTServiceError/invalidRequest``. Cancelling the work
cancels the transfer.

### After a relaunch

The system may finish a transfer while the app is terminated. It then launches the app in the
background, and the session, once the app makes it again, delivers the transfer to
`RESTServiceBackgroundSession.completedTransfers`. Each `BackgroundTransfer` carries the
request it was sent as, the file it uploaded or the destination it downloaded to, and the result
its work would have given, so the app tells transfers apart by their file. A download's file is
already at its destination by then.

```swift
/// Removes each recording the system finished uploading while no work waited for it.
func removeUploadedRecordings() async throws {
    for try await transfer in try Container.backgroundTransfers().completedTransfers {
        guard case .upload(_, let fileURL, .success) = transfer else { continue }
        try FileManager.default.removeItem(at: fileURL)
    }
}
```

The session keeps every such transfer from the moment it is made until it is read, so a reader
that starts late misses none. Read it from one task at a time. Cancelling the reading task, as a
view's `.task` is cancelled when the view goes away, loses nothing either: the next reader gets
what finished in between. A transfer that the work in this process waits for goes to that work
alone.

### When the system wakes the app

When the session's transfers have events for the app, the system wakes or launches it and says
so, then waits for the app to say it has handled them before suspending it again.
`RESTServiceBackgroundSession.eventsDelivered()` is work that finishes once the session has
delivered those events. Resolving the session there makes it, if this launch hasn't yet.

The app delegate's task and the scene's background task below run outside any container the app
set up, so they resolve in `Container.default`. An app that resolves the session in a container
of its own wraps each body in `withContainer(captured) { ... }`, with the container it captured,
so the wait reaches the session that receives the events.

In an app delegate, call the system's completion handler once that work finishes. The task runs on
the main actor, as the delegate does, which is where Apple asks for the handler to be called:

```swift
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        handleEventsForBackgroundURLSession identifier: String,
        completionHandler: @escaping () -> Void
    ) {
        Task {
            // Resolved in Container.default, where the app made the session at launch.
            try? await Container.backgroundTransfers().eventsDelivered().execute()
            completionHandler()
        }
    }
}
```

In SwiftUI, a scene's `backgroundTask(_:action:)` for the session's identifier awaits the same work,
and the system hears the app is done when it returns:

```swift
struct TransfersApp: App {
    var body: some Scene {
        WindowGroup {
            Text("Transfers")
        }
        .backgroundTask(.urlSession("com.example.transfers")) {
            // Resolved in Container.default, where the app made the session at launch.
            try? await Container.backgroundTransfers().eventsDelivered().execute()
        }
    }
}
```

When the session delivered the events before the work began, the work finishes at once.

### Testing code that uses the session

`RESTServiceBackgroundSession` is `@Mockable`, so debug builds have a
`MockRESTServiceBackgroundSession`. Register it on
`Container.RESTServiceBackgroundSession` for every configuration with
`register { _ in mock }`. To stand in for transfers from an earlier launch, give the mock's
`RESTServiceBackgroundSession.completedTransfers` a subscription to a subject the test sends
them to:

```swift
@Test("A recording the system uploaded after a relaunch is removed")
func removesUploadedRecording() async throws {
    try await withTestContainer {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let recording = directory.appendingPathComponent("take-1.m4a")
        try Data("audio".utf8).write(to: recording)
        let url = #URL("https://api.example.com/v1/recordings")
        let uploaded = RESTServiceResponse(data: Data(), response: HTTPResponse(status: .created), url: url)
        let finished = PassthroughSubject<BackgroundTransfer>()
        let mock = MockRESTServiceBackgroundSession()
        given(mock).completedTransfers.willReturn(AsyncIteratorSequence(finished.makeSubscription()))
        Container.RESTServiceBackgroundSession.register { _ in mock }
        Container.backgroundTransfers.useProduction()

        finished.send(.upload(request: HTTPRequest(method: .post, url: url), fileURL: recording, result: .success(uploaded)))
        finished.send(completion: .finished)
        try await removeUploadedRecordings()

        #expect(!FileManager.default.fileExists(atPath: recording.path))
    }
}
```

A test of the session itself resolves it with `useProduction()` and registers a function on
`Container.RESTServiceBackgroundURLSession` that makes a `URLSession` from a configuration and
the delegate its transfers report to. A background session can't run in a test, and takes no
`URLProtocol`, so the function makes an ephemeral session whose `URLProtocol` stubs the network,
with the delegate it's handed. A test can also keep that delegate and hand it a task from
another such session, as the system hands a relaunched app the tasks an earlier launch started.
