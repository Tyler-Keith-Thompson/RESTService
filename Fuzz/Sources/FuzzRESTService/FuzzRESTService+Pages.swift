// Pages against a naive walk of a chain of pages. Each input picks up to five pages, each at its
// own URL, answered 200 or 500, whose Link field links nowhere, to any page (itself, an earlier
// one, so chains can loop, or a later one) by an absolute or a relative reference, with `next` in
// another case, beside a `prev` link, or with an anchor, which isn't followed; or is malformed. It
// also picks how many pages the consumer reads before it breaks.
//
// The walk starts at page 1 and reads a page per step: a 500 ends it with HTTPServerError; a
// page is given, and once the consumer has as many as it wants it stops; otherwise the page's
// next link (none, or an anchored one, ends it; a malformed field ends it with MalformedWebLink;
// a page already read ends it with PageCycle) is the next step. Nothing may be sent before the
// iteration starts, each page's work must be built only after the pages before it were sent, the
// pages given, the URLs requested in order and the error must be the walk's, and nothing may trap.

import Afluent
import Dispatch
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import FuzzSupport
import HTTPTypes
import RESTService
import Synchronization

extension FuzzRESTService {
    /// How a page's `Link` field reads.
    enum PageLink: CaseIterable {
        case none, absolute, relative, mixedCase, besidePrev, anchored, malformed
    }

    /// How an iteration ended, in the model's terms.
    enum PagesEnd: Sendable, Equatable {
        case finished, stopped, serverError, malformedLink, cycle, other(String)
    }

    static func fuzzPages(_ input: inout FuzzInput) {
        let count = input.int(in: 1 ... 5)
        // A literal with a number in its query always parses, so the unwrap can't fail.
        let urls = (1 ... count).map { URL(string: "https://api.example.com/items?page=\($0)")! }
        let links = (0 ..< count).map { _ in (PageLink.allCases[input.int(below: PageLink.allCases.count)], input.int(below: count)) }
        let failing = (0 ..< count).map { _ in input.int(below: 6) == 0 }
        let limit = input.int(in: 1 ... count + 1)

        // The walk: the pages requested, in order, and how it ends.
        var requested: [Int] = []
        var given: [Int] = []
        var visited: Set<Int> = [0]
        var current = 0
        let expectedEnd: PagesEnd
        walk: while true {
            requested.append(current)
            guard !failing[current] else {
                expectedEnd = .serverError
                break
            }
            given.append(current)
            guard given.count < limit else {
                expectedEnd = .stopped
                break
            }
            let (link, target) = links[current]
            switch link {
            case .none, .anchored:
                expectedEnd = .finished
                break walk
            case .malformed:
                expectedEnd = .malformedLink
                break walk
            case .absolute, .relative, .mixedCase, .besidePrev:
                guard visited.insert(target).inserted else {
                    expectedEnd = .cycle
                    break walk
                }
                current = target
            }
        }

        func field(_ page: Int) -> [String: String] {
            let (link, target) = links[page]
            let absolute = urls[target].absoluteString
            return switch link {
            case .none: [:]
            case .absolute: ["Link": "<\(absolute)>; rel=\"next\""]
            case .relative: ["Link": "</items?page=\(target + 1)>; rel=next"]
            case .mixedCase: ["Link": "<\(absolute)>; REL=\"NeXt\""]
            case .besidePrev: ["Link": "<\(urls[page].absoluteString)>; rel=\"prev\", <\(absolute)>; rel=\"next\""]
            case .anchored: ["Link": "<\(absolute)>; rel=\"next\"; anchor=\"https://api.example.com/other\""]
            case .malformed: ["Link": "\(absolute); rel=\"next\""]
            }
        }
        StubProtocol.reset(answering: requested.map { page in
            StubProtocol.Answer(status: failing[page] ? 500 : 200, headerFields: field(page), body: Data("page \(page + 1)".utf8))
        })
        let client = Container.RESTService(RESTServiceConfiguration(session: session))
        let built = Attempts()
        let sut = Pages(startingAt: urls[0]) { page in
            // About to build page `attempt`'s work: every page before it must have been sent.
            let attempt = built.next()
            let sent = StubProtocol.received.count
            check(sent == attempt - 1, "page \(attempt) built after \(sent) were sent")
            return client.get(page)
        }
        check(StubProtocol.received.isEmpty, "the pages sent a request before iterating")

        let (bodies, end) = iterate(sut, limit: limit)
        let received = StubProtocol.received.compactMap(\.request.url?.absoluteString)
        let context = "\(count) pages linked \(links.map { "\($0.0) \($0.1 + 1)" }), failing \(failing), reading \(limit)"
        check(received == requested.map { urls[$0].absoluteString }, "\(context): requested \(received), walked \(requested.map { $0 + 1 })")
        check(bodies == given.map { "page \($0 + 1)" }, "\(context): gave \(bodies), walked \(given.map { $0 + 1 })")
        check(end == expectedEnd, "\(context): ended \(end), walked to \(expectedEnd)")
    }

    /// Reads `pages` until it ends or throws, or until `limit` pages have been read, waiting on the
    /// fuzzer's thread.
    static func iterate(_ pages: Pages, limit: Int) -> (bodies: [String], end: PagesEnd) {
        let outcome = PagesOutcome()
        let done = DispatchSemaphore(value: 0)
        Task {
            var bodies: [String] = []
            var end = PagesEnd.finished
            do {
                for try await (data, _) in pages {
                    bodies.append(String(decoding: data, as: UTF8.self))
                    if bodies.count == limit {
                        end = .stopped
                        break
                    }
                }
            } catch is HTTPServerError {
                end = .serverError
            } catch is MalformedWebLink {
                end = .malformedLink
            } catch is PageCycle {
                end = .cycle
            } catch {
                end = .other("\(error)")
            }
            let result = (bodies, end)
            outcome.result.withLock { $0 = result }
            done.signal()
        }
        done.wait()
        // The task sets the outcome before it signals, and the wait returns only after the signal.
        return outcome.result.withLock { $0! }
    }

    final class PagesOutcome: Sendable {
        let result = Mutex<(bodies: [String], end: PagesEnd)?>(nil)
    }
}
