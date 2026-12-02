// The examples of the "Transferring files in the background" article, verbatim, so the article
// cannot drift from the code. The app delegate and SwiftUI scene examples need UIKit and SwiftUI's
// iOS API, so only an iOS build compiles them; the tests build for macOS, where they are left out.

#if canImport(Darwin)
import Afluent
import DependencyInjection
import Foundation
import HTTPTypes
import Logging
import Mockable
import RESTServiceTestSupport
import RESTServiceURLSession
import Testing
import URLMacro
#if os(iOS)
import SwiftUI
import UIKit
#endif

// Transferring files in the background, Making the session: from here to the end of the extension.
extension Container {
    /// The background session the app's uploads and downloads go over.
    static let backgroundTransfers = Factory { () throws -> any RESTServiceBackgroundSession in
        let configuration = URLSessionConfiguration.background(withIdentifier: "com.example.transfers")
        configuration.sessionSendsLaunchEvents = true
        return Container.RESTServiceBackgroundSession(try BackgroundSessionConfiguration(configuration))
    }
}

// Transferring files in the background, Uploading and downloading: from here to the end of
// `upload(recording:)`.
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

// Transferring files in the background, Uploading and downloading: from here to the end of
// `download(episode:to:showing:)`.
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

// Transferring files in the background, After a relaunch: from here to the end of
// `removeUploadedRecordings()`.
/// Removes each recording the system finished uploading while no work waited for it.
func removeUploadedRecordings() async throws {
    for try await transfer in try Container.backgroundTransfers().completedTransfers {
        guard case .upload(_, let fileURL, .success) = transfer else { continue }
        try FileManager.default.removeItem(at: fileURL)
    }
}

#if os(iOS)
// Transferring files in the background, When the system wakes the app: from here to the end of
// the class.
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

// Transferring files in the background, When the system wakes the app: from here to the end of
// the struct.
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
#endif

@Suite("Article examples: transferring files in the background", .timeLimit(.minutes(1)))
struct TransferringInTheBackgroundExamplesTests {
    @Test("The app's factory makes one session for its identifier, which sends launch events")
    func factoryMakesSessionSendingLaunchEvents() async throws {
        try await withTestContainer {
            let expected: [String?] = ["com.example.transfers"]
            let expectedLaunchEvents: [Bool] = [true]
            let (made, making) = AsyncStream.makeStream(of: (configuration: URLSessionConfiguration, session: URLSession).self)
            Container.backgroundTransfers.useProduction()
            Container.RESTServiceBackgroundSession.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceBackgroundURLSession.register {
                { configuration, delegate in
                    let session = URLSession.stubbed([], delegate: delegate)
                    making.yield((configuration, session))
                    return session
                }
            }

            _ = try Container.backgroundTransfers()
            _ = try Container.backgroundTransfers()
            making.finish()

            var actual: [URLSessionConfiguration] = []
            for await (configuration, session) in made {
                actual.append(configuration)
                session.finishTasksAndInvalidate()
            }
            #expect(actual.map(\.identifier) == expected)
            #expect(actual.map(\.sessionSendsLaunchEvents) == expectedLaunchEvents)
        }
    }

    @Test("A recording uploads with the modifier's Content-Type")
    func uploadsRecording() async throws {
        try await withTestContainer {
            let url = #URL("https://api.example.com/v1/recordings")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let recording = directory.appendingPathComponent("take-1.m4a")
            try Data("audio".utf8).write(to: recording)
            let expectedContentTypes: [String?] = ["audio/mp4"]
            let expectedStatus: HTTPResponse.Status = .created
            let stubs = [NetworkStub(url, method: .post, respond: StubbedResponse(status: .created))]
            let (sessions, making) = AsyncStream.makeStream(of: URLSession.self)
            Container.backgroundTransfers.useProduction()
            Container.RESTServiceBackgroundSession.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceBackgroundURLSession.register {
                { _, delegate in
                    let session = URLSession.stubbed(stubs, delegate: delegate)
                    making.yield(session)
                    return session
                }
            }

            let actual = try await upload(recording: recording)

            var made = sessions.makeAsyncIterator()
            let session = try #require(await made.next())
            defer { session.finishTasksAndInvalidate() }
            #expect(actual.response.status == expectedStatus)
            #expect(session.receivedRequests.map { $0.headerFields[.contentType] } == expectedContentTypes)
        }
    }

    @Test("An episode downloads to its destination, giving progress up to the whole")
    func downloadsEpisode() async throws {
        try await withTestContainer {
            let url = #URL("https://api.example.com/v1/episodes/1")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let destination = directory.appendingPathComponent("episode-1.mp3")
            let expectedContents = Data("episode".utf8)
            let expectedLastFraction: Double = 1
            let stubs = [NetworkStub(url, respond: StubbedResponse(headerFields: [.contentType: "audio/mpeg", .contentLength: "7"], body: expectedContents))]
            let (sessions, making) = AsyncStream.makeStream(of: URLSession.self)
            Container.backgroundTransfers.useProduction()
            Container.RESTServiceBackgroundSession.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceBackgroundURLSession.register {
                { _, delegate in
                    let session = URLSession.stubbed(stubs, delegate: delegate)
                    making.yield(session)
                    return session
                }
            }

            var fractions: [Double] = []
            let actual = try await download(episode: url, to: destination) { fractions.append($0) }

            var made = sessions.makeAsyncIterator()
            let session = try #require(await made.next())
            defer { session.finishTasksAndInvalidate() }
            #expect(actual == destination)
            #expect(fractions.last == expectedLastFraction)
            #expect(FileManager.default.contents(atPath: destination.path) == expectedContents)
        }
    }

    // Transferring files in the background, Testing code that uses the session: from here to the
    // end of the test.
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

    @Test("The session's events end the wait in the app delegate and the scene, and a wait after the events were delivered ends at once")
    func eventsDeliveredEndsTheWait() async throws {
        try await withTestContainer {
            let (made, making) = AsyncStream.makeStream(of: (session: URLSession, delegate: any URLSessionDelegate).self)
            Container.backgroundTransfers.useProduction()
            Container.RESTServiceBackgroundSession.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceBackgroundURLSession.register {
                { _, delegate in
                    let session = URLSession.stubbed([], delegate: delegate)
                    making.yield((session, delegate))
                    return session
                }
            }
            let sut = try Container.backgroundTransfers()
            var madeIterator = made.makeAsyncIterator()
            let (session, delegate) = try #require(await madeIterator.next())
            defer { session.finishTasksAndInvalidate() }

            delegate.urlSessionDidFinishEvents?(forBackgroundURLSession: session)

            try await sut.eventsDelivered().execute()
        }
    }
}
#endif
