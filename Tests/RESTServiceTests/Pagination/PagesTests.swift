import Afluent
import AfluentTesting
import Clocks
import DependencyInjection
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import HTTPTypes
import Logging
import RESTService
import RESTServiceTestSupport
import RESTServiceURLSession
import Testing
import URLMacro

@Suite("RESTService: following pages", .timeLimit(.minutes(1)))
struct PagesTests {
    @Test("Three pages linked by rel=next give three outputs in order, then end")
    func followsThreePages() async throws {
        try await withTestContainer {
            let first = #URL("https://example.com/items")
            let second = #URL("https://example.com/items?page=2")
            let third = #URL("https://example.com/items?page=3")
            let expected = ["one", "two", "three"]
            let expectedURLs: [String] = [first, second, third].map(\.absoluteString)
            let session = URLSession.stubbed(
                NetworkStub(first, respond: StubbedResponse(headerFields: [WebLinks.fieldName: #"<https://example.com/items?page=2>; rel="next""#], body: Data("one".utf8))),
                NetworkStub(second, respond: StubbedResponse(headerFields: [WebLinks.fieldName: #"<https://example.com/items?page=3>; rel="next""#], body: Data("two".utf8))),
                NetworkStub(third, respond: StubbedResponse(body: Data("three".utf8)))
            )
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let client = Container.RESTService(RESTServiceConfiguration(session: session))
            let sut = Pages(startingAt: first) { client.get($0) }

            var actual: [String] = []
            for try await page in sut {
                actual.append(String(decoding: page.data, as: UTF8.self))
            }

            #expect(actual == expected)
            let actualURLs = session.receivedRequests.map { "\($0.scheme ?? "")://\($0.authority ?? "")\($0.path ?? "")" }
            #expect(actualURLs == expectedURLs)
        }
    }

    @Test("A redirected page's relative next link resolves against the URL the page came from, not the one asked for")
    func relativeNextResolvesAgainstRedirectTarget() async throws {
        try await withTestContainer {
            let first = #URL("https://example.com/v1/items")
            let moved = #URL("https://example.com/v2/items")
            let second = #URL("https://example.com/v2/items?page=2")
            let expected = ["one", "two"]
            let session = URLSession.stubbed(
                NetworkStub(first, redirect: .permanentRedirect, to: moved),
                NetworkStub(moved, respond: StubbedResponse(headerFields: [WebLinks.fieldName: #"<items?page=2>; rel="next""#], body: Data("one".utf8))),
                NetworkStub(second, respond: StubbedResponse(body: Data("two".utf8)))
            )
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let client = Container.RESTService(RESTServiceConfiguration(session: session))
            let sut = Pages(startingAt: first) { client.get($0) }

            var actual: [String] = []
            for try await page in sut {
                actual.append(String(decoding: page.data, as: UTF8.self))
            }

            #expect(actual == expected)
        }
    }

    @Test("A first page with no next one gives one output, then ends")
    func singlePage() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/items")
            let expected = ["only"]
            let expectedSent: Int = 1
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(body: Data("only".utf8))))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let client = Container.RESTService(RESTServiceConfiguration(session: session))
            let sut = Pages(startingAt: url) { client.get($0) }

            var actual: [String] = []
            for try await page in sut {
                actual.append(String(decoding: page.data, as: UTF8.self))
            }

            #expect(actual == expected)
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("Nothing is sent before the sequence is iterated, even once its iterator is made")
    func nothingSentBeforeIterating() throws {
        withTestContainer {
            let url = #URL("https://example.com/items")
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse()))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let client = Container.RESTService(RESTServiceConfiguration(session: session))

            let sut = Pages(startingAt: url) { client.get($0) }
            _ = sut.makeAsyncIterator()

            #expect(session.receivedRequests.isEmpty)
        }
    }

    @Test("Breaking after the first page sends only its request")
    func breakingSendsNothingMore() async throws {
        try await withTestContainer {
            let first = #URL("https://example.com/items")
            let second = #URL("https://example.com/items?page=2")
            let expectedURLs: [String] = [first].map(\.absoluteString)
            let session = URLSession.stubbed(
                NetworkStub(first, respond: StubbedResponse(headerFields: [WebLinks.fieldName: #"<https://example.com/items?page=2>; rel="next""#])),
                NetworkStub(second, respond: StubbedResponse())
            )
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let client = Container.RESTService(RESTServiceConfiguration(session: session))
            let sut = Pages(startingAt: first) { client.get($0) }

            for try await _ in sut {
                break
            }

            let actualURLs = session.receivedRequests.map { "\($0.scheme ?? "")://\($0.authority ?? "")\($0.path ?? "")" }
            #expect(actualURLs == expectedURLs)
        }
    }

    @Test("A relative next link resolves against the URL its page was read from")
    func relativeNextResolvesAgainstPage() async throws {
        try await withTestContainer {
            let first = #URL("https://example.com/v1/catalog/items")
            let second = #URL("https://example.com/items?page=2")
            let expectedURLs: [String] = [first, second].map(\.absoluteString)
            let session = URLSession.stubbed(
                NetworkStub(first, respond: StubbedResponse(headerFields: [WebLinks.fieldName: #"</items?page=2>; rel="next""#])),
                NetworkStub(second, respond: StubbedResponse())
            )
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let client = Container.RESTService(RESTServiceConfiguration(session: session))
            let sut = Pages(startingAt: first) { client.get($0) }

            for try await _ in sut {}

            let actualURLs = session.receivedRequests.map { "\($0.scheme ?? "")://\($0.authority ?? "")\($0.path ?? "")" }
            #expect(actualURLs == expectedURLs)
        }
    }

    @Test("A per-page respondToRateLimiting waits out a 429 on page 2, sends it again and goes on")
    func perPageRateLimiting() async throws {
        try await withTestContainer {
            let first = #URL("https://example.com/items")
            let second = #URL("https://example.com/items?page=2")
            let third = #URL("https://example.com/items?page=3")
            let expected = ["one", "two", "three"]
            let expectedURLs: [String] = [first, second, second, third].map(\.absoluteString)
            let session = URLSession.stubbed(
                NetworkStub(first, respond: StubbedResponse(headerFields: [WebLinks.fieldName: #"<https://example.com/items?page=2>; rel="next""#], body: Data("one".utf8))),
                NetworkStub(second, respond: StubbedResponse(status: .tooManyRequests, headerFields: [.retryAfter: "5"])),
                NetworkStub(second, respond: StubbedResponse(headerFields: [WebLinks.fieldName: #"<https://example.com/items?page=3>; rel="next""#], body: Data("two".utf8))),
                NetworkStub(third, respond: StubbedResponse(body: Data("three".utf8)))
            )
            let clock = TestClock()
            Container.RESTServiceClock.register { AnyClock(clock) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let client = Container.RESTService(RESTServiceConfiguration(session: session))
            let sut = Pages(startingAt: first) { page in
                client.get(page).respondToRateLimiting(fallback: { ExponentialBackoffStrategy(initialDelay: .seconds(100)) })
            }
            let iteration = Task {
                var bodies: [String] = []
                for try await page in sut {
                    bodies.append(String(decoding: page.data, as: UTF8.self))
                }
                return bodies
            }
            // The wait has begun once the clock holds a sleep; checkSuspension throws while it does.
            try await wait(until: await (try? clock.checkSuspension()) == nil, timeout: .seconds(30))

            await clock.advance(by: .seconds(5))
            let actual = try await iteration.value

            #expect(actual == expected)
            let actualURLs = session.receivedRequests.map { "\($0.scheme ?? "")://\($0.authority ?? "")\($0.path ?? "")" }
            #expect(actualURLs == expectedURLs)
        }
    }

    @Test("A next link back to a page already read throws PageCycle after the pages before it, sending nothing more")
    func cycleThrows() async throws {
        await withTestContainer {
            let first = #URL("https://example.com/items")
            let second = #URL("https://example.com/items?page=2")
            let expected = ["one", "two"]
            let expectedURLs: [String] = [first, second].map(\.absoluteString)
            let session = URLSession.stubbed(
                NetworkStub(first, respond: StubbedResponse(headerFields: [WebLinks.fieldName: #"<https://example.com/items?page=2>; rel="next""#], body: Data("one".utf8))),
                NetworkStub(second, respond: StubbedResponse(headerFields: [WebLinks.fieldName: #"</items>; rel="next""#], body: Data("two".utf8)))
            )
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let client = Container.RESTService(RESTServiceConfiguration(session: session))
            let sut = Pages(startingAt: first) { client.get($0) }

            var actual: [String] = []
            var thrown: (any Error)?
            do {
                for try await page in sut {
                    actual.append(String(decoding: page.data, as: UTF8.self))
                }
            } catch {
                thrown = error
            }

            #expect(actual == expected)
            #expect(thrown as? PageCycle == PageCycle())
            let actualURLs = session.receivedRequests.map { "\($0.scheme ?? "")://\($0.authority ?? "")\($0.path ?? "")" }
            #expect(actualURLs == expectedURLs)
        }
    }

    @Test("A next link to the URL a redirected page came from throws PageCycle after that page, without reading it again")
    func nextToRedirectTargetThrows() async throws {
        await withTestContainer {
            let first = #URL("https://example.com/v1/items")
            let moved = #URL("https://example.com/v2/items")
            let expected = ["one"]
            let expectedURLs: [String] = [first, moved].map(\.absoluteString)
            let session = URLSession.stubbed(
                NetworkStub(first, redirect: .temporaryRedirect, to: moved),
                NetworkStub(moved, respond: StubbedResponse(headerFields: [WebLinks.fieldName: #"</v2/items>; rel="next""#], body: Data("one".utf8)))
            )
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let client = Container.RESTService(RESTServiceConfiguration(session: session))
            let sut = Pages(startingAt: first) { client.get($0) }

            var actual: [String] = []
            var thrown: (any Error)?
            do {
                for try await page in sut {
                    actual.append(String(decoding: page.data, as: UTF8.self))
                }
            } catch {
                thrown = error
            }

            #expect(actual == expected)
            #expect(thrown as? PageCycle == PageCycle())
            let actualURLs = session.receivedRequests.map { "\($0.scheme ?? "")://\($0.authority ?? "")\($0.path ?? "")" }
            #expect(actualURLs == expectedURLs)
        }
    }

    // RFC 3986 §4.4: "a dereference should not result in a new retrieval action", and §6.1:
    // "fragment components (if any) should be excluded from the comparison".
    @Test("A next link to a fragment of the page it is on throws PageCycle after that page, sending one request (RFC 3986 §4.4)")
    func sameDocumentNextLinkThrows() async throws {
        await withTestContainer {
            let url = #URL("https://example.com/items")
            let expected = ["one"]
            let expectedSent: Int = 1
            let session = URLSession.stubbed(
                NetworkStub(url, respond: StubbedResponse(headerFields: [WebLinks.fieldName: #"<#more>; rel="next""#], body: Data("one".utf8)))
            )
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let client = Container.RESTService(RESTServiceConfiguration(session: session))
            let sut = Pages(startingAt: url) { client.get($0) }

            var actual: [String] = []
            var thrown: (any Error)?
            do {
                for try await page in sut {
                    actual.append(String(decoding: page.data, as: UTF8.self))
                }
            } catch {
                thrown = error
            }

            #expect(actual == expected)
            #expect(thrown as? PageCycle == PageCycle())
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    // RFC 3986 §6.1: "When URIs are compared to select (or avoid) a network action, such as
    // retrieval of a representation, fragment components (if any) should be excluded from the
    // comparison."
    @Test("A next link back to a page already read, with another fragment, throws PageCycle without reading it again (RFC 3986 §6.1)")
    func cycleWithAnotherFragmentThrows() async throws {
        await withTestContainer {
            let first = #URL("https://example.com/items")
            let second = #URL("https://example.com/items/page2")
            let expected = ["one", "two"]
            let expectedURLs: [String] = [first, second].map(\.absoluteString)
            let session = URLSession.stubbed(
                NetworkStub(first, respond: StubbedResponse(headerFields: [WebLinks.fieldName: #"</items/page2>; rel="next""#], body: Data("one".utf8))),
                NetworkStub(second, respond: StubbedResponse(headerFields: [WebLinks.fieldName: #"</items/page2#top>; rel="next""#], body: Data("two".utf8)))
            )
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let client = Container.RESTService(RESTServiceConfiguration(session: session))
            let sut = Pages(startingAt: first) { client.get($0) }

            var actual: [String] = []
            var thrown: (any Error)?
            do {
                for try await page in sut {
                    actual.append(String(decoding: page.data, as: UTF8.self))
                }
            } catch {
                thrown = error
            }

            #expect(actual == expected)
            #expect(thrown as? PageCycle == PageCycle())
            let actualURLs = session.receivedRequests.map { "\($0.scheme ?? "")://\($0.authority ?? "")\($0.path ?? "")" }
            #expect(actualURLs == expectedURLs)
        }
    }

    @Test("A page linking to itself throws PageCycle after it, sending one request")
    func selfLinkThrows() async throws {
        await withTestContainer {
            let url = #URL("https://example.com/items")
            let expectedSent: Int = 1
            let session = URLSession.stubbed(
                NetworkStub(url, respond: StubbedResponse(headerFields: [WebLinks.fieldName: #"<https://example.com/items>; rel="next""#]))
            )
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let client = Container.RESTService(RESTServiceConfiguration(session: session))
            let sut = Pages(startingAt: url) { client.get($0) }

            func iterate() async throws {
                for try await _ in sut {}
            }

            await #expect(throws: PageCycle.self) { try await iterate() }
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("A custom next closure reads the next page from the body")
    func customNextReadsBody() async throws {
        struct Envelope: Decodable {
            let next: URL?
        }
        try await withTestContainer {
            let first = #URL("https://example.com/items")
            let second = #URL("https://example.com/items?cursor=abc")
            let expectedURLs: [String] = [first, second].map(\.absoluteString)
            let session = URLSession.stubbed(
                NetworkStub(first, respond: StubbedResponse(body: Data(#"{"next":"https://example.com/items?cursor=abc"}"#.utf8))),
                NetworkStub(second, respond: StubbedResponse(body: Data(#"{}"#.utf8)))
            )
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let client = Container.RESTService(RESTServiceConfiguration(session: session))
            let sut = Pages(startingAt: first, next: { output in
                try JSONDecoder().decode(Envelope.self, from: output.data).next
            }) { client.get($0) }

            for try await _ in sut {}

            let actualURLs = session.receivedRequests.map { "\($0.scheme ?? "")://\($0.authority ?? "")\($0.path ?? "")" }
            #expect(actualURLs == expectedURLs)
        }
    }

    @Test("A custom next closure's error throws from the call after its page and ends the sequence")
    func customNextErrorThrows() async throws {
        struct Envelope: Decodable {
            let next: URL?
        }
        try await withTestContainer {
            let url = #URL("https://example.com/items")
            let expectedSent: Int = 1
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(body: Data("not JSON".utf8))))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let client = Container.RESTService(RESTServiceConfiguration(session: session))
            let sut = Pages(startingAt: url, next: { output in
                try JSONDecoder().decode(Envelope.self, from: output.data).next
            }) { client.get($0) }

            var iterator = sut.makeAsyncIterator()
            let firstPage = try await iterator.next()
            var thrown: (any Error)?
            do {
                _ = try await iterator.next()
            } catch {
                thrown = error
            }
            let afterError = try await iterator.next()

            #expect(firstPage != nil)
            #expect(thrown is DecodingError)
            #expect(afterError == nil)
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("A Link field's relation type is matched case-insensitively, so REL=\"Next\" is followed")
    func caseInsensitiveRelation() async throws {
        try await withTestContainer {
            let first = #URL("https://example.com/items")
            let second = #URL("https://example.com/items?page=2")
            let expectedURLs: [String] = [first, second].map(\.absoluteString)
            let session = URLSession.stubbed(
                NetworkStub(first, respond: StubbedResponse(headerFields: [WebLinks.fieldName: #"<https://example.com/items?page=2>; REL="Next""#])),
                NetworkStub(second, respond: StubbedResponse())
            )
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let client = Container.RESTService(RESTServiceConfiguration(session: session))
            let sut = Pages(startingAt: first) { client.get($0) }

            for try await _ in sut {}

            let actualURLs = session.receivedRequests.map { "\($0.scheme ?? "")://\($0.authority ?? "")\($0.path ?? "")" }
            #expect(actualURLs == expectedURLs)
        }
    }

    @Test("A next link with an anchor has another context, so it isn't followed and the sequence ends")
    func anchoredLinkIgnored() async throws {
        try await withTestContainer {
            let first = #URL("https://example.com/items")
            let second = #URL("https://example.com/items?page=2")
            let expectedURLs: [String] = [first].map(\.absoluteString)
            let session = URLSession.stubbed(
                NetworkStub(first, respond: StubbedResponse(headerFields: [WebLinks.fieldName: #"<https://example.com/items?page=2>; rel="next"; anchor="https://example.com/other""#])),
                NetworkStub(second, respond: StubbedResponse())
            )
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let client = Container.RESTService(RESTServiceConfiguration(session: session))
            let sut = Pages(startingAt: first) { client.get($0) }

            for try await _ in sut {}

            let actualURLs = session.receivedRequests.map { "\($0.scheme ?? "")://\($0.authority ?? "")\($0.path ?? "")" }
            #expect(actualURLs == expectedURLs)
        }
    }

    @Test("A malformed Link field throws MalformedWebLink from the call after its page, which is still given")
    func malformedLinkThrows() async throws {
        await withTestContainer {
            let url = #URL("https://example.com/items")
            let expected = ["one"]
            let expectedSent: Int = 1
            let session = URLSession.stubbed(
                NetworkStub(url, respond: StubbedResponse(headerFields: [WebLinks.fieldName: "https://example.com/items?page=2; rel=next"], body: Data("one".utf8)))
            )
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let client = Container.RESTService(RESTServiceConfiguration(session: session))
            let sut = Pages(startingAt: url) { client.get($0) }

            var actual: [String] = []
            var thrown: (any Error)?
            do {
                for try await page in sut {
                    actual.append(String(decoding: page.data, as: UTF8.self))
                }
            } catch {
                thrown = error
            }

            #expect(actual == expected)
            #expect(thrown as? MalformedWebLink == MalformedWebLink())
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("A next link to another origin is sent without the client's default header fields")
    func crossOriginGetsNoDefaults() async throws {
        try await withTestContainer {
            let base = #URL("https://api.example.com/")
            let first = #URL("https://api.example.com/items")
            let second = #URL("https://cdn.example.org/items?page=2")
            let expectedAuthorization: [String?] = ["Bearer secret", nil]
            let expectedURLs: [String] = [first, second].map(\.absoluteString)
            let session = URLSession.stubbed(
                NetworkStub(first, respond: StubbedResponse(headerFields: [WebLinks.fieldName: #"<https://cdn.example.org/items?page=2>; rel="next""#])),
                NetworkStub(second, respond: StubbedResponse())
            )
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let client = Container.RESTService(RESTServiceConfiguration(baseURL: base, headerFields: [.authorization: "Bearer secret"], session: session))
            let sut = Pages(startingAt: first) { client.get($0) }

            for try await _ in sut {}

            let actualURLs = session.receivedRequests.map { "\($0.scheme ?? "")://\($0.authority ?? "")\($0.path ?? "")" }
            #expect(actualURLs == expectedURLs)
            let actualAuthorization = session.receivedRequests.map { $0.headerFields[.authorization] }
            #expect(actualAuthorization == expectedAuthorization)
        }
    }

    @Test("Cancelling while page 2 is in flight throws CancellationError and sends nothing more")
    func cancelledInFlight() async throws {
        try await withTestContainer {
            let first = #URL("https://example.com/items")
            let second = #URL("https://example.com/items?page=2")
            let third = #URL("https://example.com/items?page=3")
            let expectedURLs: [String] = [first, second].map(\.absoluteString)
            let gate = ResponseGate()
            let session = URLSession.stubbed(
                NetworkStub(first, respond: StubbedResponse(headerFields: [WebLinks.fieldName: #"<https://example.com/items?page=2>; rel="next""#])),
                NetworkStub(second, respond: StubbedResponse(headerFields: [WebLinks.fieldName: #"<https://example.com/items?page=3>; rel="next""#]), heldBy: gate),
                NetworkStub(third, respond: StubbedResponse())
            )
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let client = Container.RESTService(RESTServiceConfiguration(session: session))
            let sut = Pages(startingAt: first) { client.get($0) }
            let iteration = Task {
                for try await _ in sut {}
            }
            try await gate.requestReceived()

            iteration.cancel()

            func awaitIteration() async throws {
                try await iteration.value
            }
            await #expect(throws: CancellationError.self) { try await awaitIteration() }
            gate.open()
            let actualURLs = session.receivedRequests.map { "\($0.scheme ?? "")://\($0.authority ?? "")\($0.path ?? "")" }
            #expect(actualURLs == expectedURLs)
        }
    }

    @Test("An iteration in a task already cancelled throws CancellationError and sends nothing")
    func cancelledBeforeIterating() async throws {
        await withTestContainer {
            let url = #URL("https://example.com/items")
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse()))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let client = Container.RESTService(RESTServiceConfiguration(session: session))
            let sut = Pages(startingAt: url) { client.get($0) }
            let iteration = Task {
                withUnsafeCurrentTask { $0?.cancel() }
                for try await _ in sut {}
            }

            func awaitIteration() async throws {
                try await iteration.value
            }

            await #expect(throws: CancellationError.self) { try await awaitIteration() }
            #expect(session.receivedRequests.isEmpty)
        }
    }

    @Test("A 500 on page 2 throws HTTPServerError from its call and ends the sequence")
    func errorOnSecondPageEnds() async throws {
        try await withTestContainer {
            let first = #URL("https://example.com/items")
            let second = #URL("https://example.com/items?page=2")
            let expectedStatus: HTTPResponse.Status = .internalServerError
            let expectedURLs: [String] = [first, second].map(\.absoluteString)
            let session = URLSession.stubbed(
                NetworkStub(first, respond: StubbedResponse(headerFields: [WebLinks.fieldName: #"<https://example.com/items?page=2>; rel="next""#])),
                NetworkStub(second, respond: StubbedResponse(status: .internalServerError))
            )
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let client = Container.RESTService(RESTServiceConfiguration(session: session))
            let sut = Pages(startingAt: first) { client.get($0) }

            var iterator = sut.makeAsyncIterator()
            let firstPage = try await iterator.next()
            var thrown: (any Error)?
            do {
                _ = try await iterator.next()
            } catch {
                thrown = error
            }
            let afterError = try await iterator.next()

            #expect(firstPage != nil)
            #expect((thrown as? HTTPServerError)?.status == expectedStatus)
            #expect(afterError == nil)
            let actualURLs = session.receivedRequests.map { "\($0.scheme ?? "")://\($0.authority ?? "")\($0.path ?? "")" }
            #expect(actualURLs == expectedURLs)
        }
    }

    @Test("Each iteration starts again from the first page")
    func iteratesAgainFromFirst() async throws {
        try await withTestContainer {
            let first = #URL("https://example.com/items")
            let second = #URL("https://example.com/items?page=2")
            let expectedURLs: [String] = [first, second, first, second].map(\.absoluteString)
            let link: HTTPFields = [WebLinks.fieldName: #"<https://example.com/items?page=2>; rel="next""#]
            let session = URLSession.stubbed(
                NetworkStub(first, respond: StubbedResponse(headerFields: link)),
                NetworkStub(second, respond: StubbedResponse())
            )
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let client = Container.RESTService(RESTServiceConfiguration(session: session))
            let sut = Pages(startingAt: first) { client.get($0) }

            for try await _ in sut {}
            for try await _ in sut {}

            let actualURLs = session.receivedRequests.map { "\($0.scheme ?? "")://\($0.authority ?? "")\($0.path ?? "")" }
            #expect(actualURLs == expectedURLs)
        }
    }
}
