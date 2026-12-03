// transferEvents() over the production client and a mocked transport whose bodies are streams the
// test feeds, so each progress value is read before the next chunk exists: the values count each
// body's bytes from its start, carry its length when it is known, and end with the work's output;
// failures and cancellation end the iteration as they end the work.

import Afluent
import DependencyInjection
import Foundation
import HTTPTypes
import Logging
import Mockable
import RESTService
import Testing
import URLMacro

@Suite("RESTService: transfer events", .timeLimit(.minutes(1)))
struct TransferEventsTests {
    @Test("A streamed response reports the bytes read so far with its length, then the work's output")
    func downloadProgressWithLength() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/export")
            let expectedFirst = TransferEvent<Int>.downloadProgress(TransferProgress(completedUnitCount: 6, totalUnitCount: 12))
            let expectedSecond = TransferEvent<Int>.downloadProgress(TransferProgress(completedUnitCount: 12, totalUnitCount: 12))
            let expectedLast = TransferEvent<Int>.completed(12)
            let (chunks, feed) = AsyncThrowingStream.makeStream(of: ArraySlice<UInt8>.self)
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willReturn(RESTServiceStreamedResponse(response: HTTPResponse(status: .ok), body: HTTPBody(chunks, length: .known(12)), url: url))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))
            let work = sut.streamRequest(url) { streamed in
                var count = 0
                for try await chunk in streamed.body {
                    count += chunk.count
                }
                return count
            }
            var events = work.transferEvents().makeAsyncIterator()

            feed.yield(ArraySlice("first,".utf8))
            let actualFirst = try await events.next()
            feed.yield(ArraySlice("second".utf8))
            let actualSecond = try await events.next()
            feed.finish()
            let actualLast = try await events.next()
            let actualEnd = try await events.next()

            #expect(actualFirst == expectedFirst)
            #expect(actualSecond == expectedSecond)
            #expect(actualLast == expectedLast)
            #expect(actualEnd == nil)
        }
    }

    @Test("A response whose length isn't known reports no total")
    func downloadProgressWithoutLength() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/export")
            let expected: [TransferEvent<Int>] = [
                .downloadProgress(TransferProgress(completedUnitCount: 6, totalUnitCount: nil)),
                .completed(6),
            ]
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willProduce { _, _ in
                    RESTServiceStreamedResponse(
                        response: HTTPResponse(status: .ok),
                        body: HTTPBody(AsyncStream { $0.yield(ArraySlice("first,".utf8)); $0.finish() }, length: .unknown),
                        url: url
                    )
                }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))
            let work = sut.streamRequest(url) { streamed in
                try await Data(collecting: streamed.body, upTo: .max).count
            }

            var actual: [TransferEvent<Int>] = []
            for try await event in work.transferEvents() {
                actual.append(event)
            }

            #expect(actual == expected)
        }
    }

    @Test("A request body reports the bytes the transport has read with the body's length, then the work's output")
    func uploadProgress() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/uploads")
            let expectedFirst = TransferEvent<HTTPResponse.Status>.uploadProgress(TransferProgress(completedUnitCount: 9, totalUnitCount: 17))
            let expectedSecond = TransferEvent<HTTPResponse.Status>.uploadProgress(TransferProgress(completedUnitCount: 17, totalUnitCount: 17))
            let expectedLast = TransferEvent<HTTPResponse.Status>.completed(.created)
            let (chunks, feed) = AsyncThrowingStream.makeStream(of: ArraySlice<UInt8>.self)
            let transport = MockRESTServiceTransport()
            // The response's body reads the whole request body, then ends empty, as a server that
            // answers once the upload has arrived.
            given(transport)
                .stream(.any, body: .any)
                .willProduce { _, sent in
                    RESTServiceStreamedResponse(
                        response: HTTPResponse(status: .created),
                        body: HTTPBody(AsyncThrowingStream<ArraySlice<UInt8>, any Error>(unfolding: {
                            _ = try await Data(collecting: sent ?? HTTPBody(), upTo: .max)
                            return nil
                        }), length: .known(0)),
                        url: url
                    )
                }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))
            let body = HTTPBody(chunks, length: .known(17))
            let work = sut.streamRequest(url, method: .post, body: body) { streamed in
                _ = try await Data(collecting: streamed.body, upTo: .max)
                return streamed.response.status
            }
            var events = work.transferEvents().makeAsyncIterator()

            feed.yield(ArraySlice("part one,".utf8))
            let actualFirst = try await events.next()
            feed.yield(ArraySlice("part two".utf8))
            let actualSecond = try await events.next()
            feed.finish()
            let actualLast = try await events.next()

            #expect(actualFirst == expectedFirst)
            #expect(actualSecond == expectedSecond)
            #expect(actualLast == expectedLast)
        }
    }

    @Test("A buffered request reports no progress, only its output")
    func bufferedRequestReportsOnlyOutput() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let response = RESTServiceResponse(data: Data("[]".utf8), response: HTTPResponse(status: .ok), url: url)
            let expected: [TransferEvent<RESTServiceResponse>] = [.completed(response)]
            let transport = MockRESTServiceTransport()
            given(transport).send(.any, body: .any).willReturn(response)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

            var actual: [TransferEvent<RESTServiceResponse>] = []
            for try await event in sut.get(url).transferEvents() {
                actual.append(event)
            }

            #expect(actual == expected)
        }
    }

    @Test("An empty body reports no progress, only the work's output")
    func emptyBodyReportsOnlyOutput() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/export")
            let expected: [TransferEvent<Int>] = [.completed(0)]
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willProduce { _, _ in RESTServiceStreamedResponse(response: HTTPResponse(status: .ok), body: HTTPBody(), url: url) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))
            let work = sut.streamRequest(url) { streamed in
                try await Data(collecting: streamed.body, upTo: .max).count
            }

            var actual: [TransferEvent<Int>] = []
            for try await event in work.transferEvents() {
                actual.append(event)
            }

            #expect(actual == expected)
        }
    }

    @Test("A connection lost partway through the body throws transportFailed(connectionLost) after the progress before it")
    func failureAfterProgress() async throws {
        await withTestContainer {
            let url = #URL("https://example.com/export")
            let expectedFirst = TransferEvent<Int>.downloadProgress(TransferProgress(completedUnitCount: 6, totalUnitCount: 12))
            let expected = RESTServiceError.transportFailed(.connectionLost, request: HTTPRequest(method: .get, url: url, headerFields: [.userAgent: "RESTService"]))
            let (chunks, feed) = AsyncThrowingStream.makeStream(of: ArraySlice<UInt8>.self)
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willReturn(RESTServiceStreamedResponse(response: HTTPResponse(status: .ok), body: HTTPBody(chunks, length: .known(12)), url: url))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))
            let work = sut.streamRequest(url) { streamed in
                try await Data(collecting: streamed.body, upTo: .max).count
            }
            var events = work.transferEvents().makeAsyncIterator()

            feed.yield(ArraySlice("first,".utf8))
            let actualFirst = try? await events.next()
            feed.finish(throwing: TransportFailure.connectionLost)
            func nextEvent() async throws {
                _ = try await events.next()
            }

            #expect(actualFirst == expectedFirst)
            await #expect(throws: expected) { try await nextEvent() }
        }
    }

    @Test("A retry sends the request again, so its progress starts again from zero")
    func retryStartsProgressAgain() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/export")
            let expected: [TransferEvent<Int>] = [
                .downloadProgress(TransferProgress(completedUnitCount: 3, totalUnitCount: 6)),
                .downloadProgress(TransferProgress(completedUnitCount: 3, totalUnitCount: 6)),
                .downloadProgress(TransferProgress(completedUnitCount: 6, totalUnitCount: 6)),
                .completed(6),
            ]
            let (firstChunks, firstFeed) = AsyncThrowingStream.makeStream(of: ArraySlice<UInt8>.self)
            let (secondChunks, secondFeed) = AsyncThrowingStream.makeStream(of: ArraySlice<UInt8>.self)
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willReturn(RESTServiceStreamedResponse(response: HTTPResponse(status: .ok), body: HTTPBody(firstChunks, length: .known(6)), url: url))
                .stream(.any, body: .any)
                .willReturn(RESTServiceStreamedResponse(response: HTTPResponse(status: .ok), body: HTTPBody(secondChunks, length: .known(6)), url: url))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))
            let work = sut.streamRequest(url) { streamed in
                try await Data(collecting: streamed.body, upTo: .max).count
            }
            .retry(1)
            var events = work.transferEvents().makeAsyncIterator()
            var actual: [TransferEvent<Int>] = []

            firstFeed.yield(ArraySlice("abc".utf8))
            actual.append(try #require(try await events.next()))
            firstFeed.finish(throwing: TransportFailure.connectionLost)
            secondFeed.yield(ArraySlice("abc".utf8))
            actual.append(try #require(try await events.next()))
            secondFeed.yield(ArraySlice("def".utf8))
            actual.append(try #require(try await events.next()))
            secondFeed.finish()
            actual.append(try #require(try await events.next()))

            #expect(actual == expected)
        }
    }

    @Test("Stopping the iteration early cancels the work, which stops reading the body")
    func stoppingEarlyCancelsTheWork() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/export")
            let (chunks, feed) = AsyncThrowingStream.makeStream(of: ArraySlice<UInt8>.self)
            let cancelled = SingleValueSubject<Void>()
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willReturn(RESTServiceStreamedResponse(response: HTTPResponse(status: .ok), body: HTTPBody(chunks, length: .unknown), url: url))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))
            let work = sut.streamRequest(url) { streamed in
                do {
                    return try await Data(collecting: streamed.body, upTo: .max).count
                } catch is CancellationError {
                    try? cancelled.send()
                    throw CancellationError()
                }
            }
            feed.yield(ArraySlice("first,".utf8))

            for try await _ in work.transferEvents() {
                break
            }

            try await cancelled.execute()
        }
    }

    @Test("Cancelling the task iterating cancels the work and throws CancellationError")
    func cancellingTheIterationCancelsTheWork() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/export")
            let (chunks, feed) = AsyncThrowingStream.makeStream(of: ArraySlice<UInt8>.self)
            let firstSeen = SingleValueSubject<Void>()
            let cancelled = SingleValueSubject<Void>()
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willReturn(RESTServiceStreamedResponse(response: HTTPResponse(status: .ok), body: HTTPBody(chunks, length: .unknown), url: url))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))
            let work = sut.streamRequest(url) { streamed in
                do {
                    return try await Data(collecting: streamed.body, upTo: .max).count
                } catch is CancellationError {
                    try? cancelled.send()
                    throw CancellationError()
                }
            }
            let iteration = Task {
                for try await _ in work.transferEvents() {
                    try? firstSeen.send()
                }
            }
            feed.yield(ArraySlice("first,".utf8))
            try await firstSeen.execute()

            iteration.cancel()

            func awaitIteration() async throws {
                try await iteration.value
            }
            await #expect(throws: CancellationError.self) { try await awaitIteration() }
            try await cancelled.execute()
        }
    }

    @Test("Work iterated through transferEvents() resolves from the iterating task's container")
    func workResolvesFromTheIteratingContainer() async throws {
        try await withTestContainer {
            let expectedLabel = "TransferEventsTests.registered"
            let expected: [TransferEvent<String>] = [.completed(expectedLabel)]
            Container.RESTServiceLogger.register { Logger(label: expectedLabel, factory: SwiftLogNoOpLogHandler.init) }
            // Resolved as the work runs, in the task the sequence starts, so a task that didn't
            // carry this container would resolve outside it.
            let work = DeferredTask { Container.RESTServiceLogger().label }

            var actual: [TransferEvent<String>] = []
            for try await event in work.transferEvents() {
                actual.append(event)
            }

            #expect(actual == expected)
        }
    }
}
