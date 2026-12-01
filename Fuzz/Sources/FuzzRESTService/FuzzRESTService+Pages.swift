// Pages against a naive walk of a chain of pages. Each input picks up to five pages, each at its
// own URL, answered 200 or 500, some first redirecting (a 307 or 308) from that URL to one under
// /v2/, whose Link field links nowhere, to any page (itself, an earlier one, so chains can loop,
// or a later one) by an absolute or a path-relative reference, with `next` in another case,
// beside a `prev` link, or with an anchor, which isn't followed; or is malformed. It also picks
// how many pages the consumer reads before it breaks.
//
// The walk starts at page 1's URL and reads a page per step. Asked for at its own URL, a page
// that redirects is answered from its /v2/ one; asked for at that one, it isn't redirected. A
// 500 ends the walk with HTTPServerError; a page is given, with the URL it came from, and once
// the consumer has as many as it wants it stops; otherwise the page's next link is the next step:
// none, or an anchored one, ends it; a malformed field ends it with MalformedWebLink; a relative
// one resolves against the URL the page came from; a URL already asked for or come from ends it
// with PageCycle. Nothing may be sent before the iteration starts, each page's work must be built
// only after the pages before it were sent, the pages given and their URLs, the URLs requested in
// order and the error must be the walk's, and nothing may trap.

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
import URLMacro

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
        let first = #URL("https://api.example.com/items?page=1")
        let links = (0 ..< count).map { _ in (PageLink.allCases[input.int(below: PageLink.allCases.count)], input.int(below: count)) }
        let failing = (0 ..< count).map { _ in input.int(below: 6) == 0 }
        let redirectStatuses = (0 ..< count).map { _ in [nil, nil, 307, 308][input.int(below: 4)] }
        let limit = input.int(in: 1 ... count + 1)
        func url(_ page: Int, moved: Bool) -> String {
            "https://api.example.com/\(moved ? "v2/" : "")items?page=\(page + 1)"
        }

        // The walk: each request (its page, its URL and, for a redirect, its status), the pages given
        // with the URLs they came from, and how it ends.
        var requested: [(page: Int, url: String, redirect: Int?)] = []
        // How many requests come before each page's, a redirected page making two.
        var sentBefore: [Int] = []
        var given: [(page: Int, url: String)] = []
        var visited: Set<String> = [url(0, moved: false)]
        var current = (page: 0, moved: false)
        let expectedEnd: PagesEnd
        walk: while true {
            sentBefore.append(requested.count)
            let asked = url(current.page, moved: current.moved)
            var cameFrom = asked
            if !current.moved, let status = redirectStatuses[current.page] {
                requested.append((current.page, asked, status))
                cameFrom = url(current.page, moved: true)
            }
            requested.append((current.page, cameFrom, nil))
            guard !failing[current.page] else {
                expectedEnd = .serverError
                break
            }
            visited.insert(cameFrom)
            given.append((current.page, cameFrom))
            guard given.count < limit else {
                expectedEnd = .stopped
                break
            }
            let (link, target) = links[current.page]
            // Only the path-relative link takes the directory of the URL the page came from.
            let next = (page: target, moved: link == .relative && cameFrom.contains("/v2/"))
            switch link {
            case .none, .anchored:
                expectedEnd = .finished
                break walk
            case .malformed:
                expectedEnd = .malformedLink
                break walk
            case .absolute, .relative, .mixedCase, .besidePrev:
                guard visited.insert(url(next.page, moved: next.moved)).inserted else {
                    expectedEnd = .cycle
                    break walk
                }
                current = next
            }
        }

        func field(_ page: Int) -> [String: String] {
            let (link, target) = links[page]
            let absolute = url(target, moved: false)
            return switch link {
            case .none: [:]
            case .absolute: ["Link": "<\(absolute)>; rel=\"next\""]
            case .relative: ["Link": "<items?page=\(target + 1)>; rel=next"]
            case .mixedCase: ["Link": "<\(absolute)>; REL=\"NeXt\""]
            case .besidePrev: ["Link": "<\(url(page, moved: false))>; rel=\"prev\", <\(absolute)>; rel=\"next\""]
            case .anchored: ["Link": "<\(absolute)>; rel=\"next\"; anchor=\"https://api.example.com/other\""]
            case .malformed: ["Link": "\(absolute); rel=\"next\""]
            }
        }
        StubProtocol.reset(answering: requested.map { request in
            if let status = request.redirect {
                return StubProtocol.Answer(status: status, headerFields: [:], body: Data(), form: .redirect("/v2/items?page=\(request.page + 1)"))
            }
            return StubProtocol.Answer(status: failing[request.page] ? 500 : 200, headerFields: field(request.page), body: Data("page \(request.page + 1)".utf8))
        })
        let client = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))
        let built = Attempts()
        let (requestsBefore, requestCount) = (sentBefore, requested.count)
        let sut = Pages(startingAt: first) { page in
            // About to build page `attempt`'s work: every request before it must have been sent.
            let attempt = built.next()
            let sent = StubProtocol.received.count
            let expectedSent = attempt <= requestsBefore.count ? requestsBefore[attempt - 1] : requestCount
            check(sent == expectedSent, "page \(attempt) built after \(sent) were sent, walked \(expectedSent)")
            return client.get(page)
        }
        check(StubProtocol.received.isEmpty, "the pages sent a request before iterating")

        let (bodies, pageURLs, end) = iterate(sut, limit: limit)
        let received = StubProtocol.received.compactMap(\.request.url?.absoluteString)
        let context = "\(count) pages linked \(links.map { "\($0.0) \($0.1 + 1)" }), failing \(failing), redirecting \(redirectStatuses), reading \(limit)"
        check(received == requested.map(\.url), "\(context): requested \(received), walked \(requested.map(\.url))")
        check(bodies == given.map { "page \($0.page + 1)" }, "\(context): gave \(bodies) and ended \(end), walked \(given.map { $0.page + 1 })")
        check(pageURLs == given.map(\.url), "\(context): pages came from \(pageURLs), walked \(given.map(\.url))")
        check(end == expectedEnd, "\(context): ended \(end), walked to \(expectedEnd)")
    }

    /// Reads `pages` until it ends or throws, or until `limit` pages have been read, waiting on the
    /// fuzzer's thread.
    static func iterate(_ pages: Pages, limit: Int) -> (bodies: [String], urls: [String], end: PagesEnd) {
        let outcome = PagesOutcome()
        let done = DispatchSemaphore(value: 0)
        Task {
            var bodies: [String] = []
            var urls: [String] = []
            var end = PagesEnd.finished
            do {
                for try await page in pages {
                    bodies.append(String(decoding: page.data, as: UTF8.self))
                    urls.append(page.url.absoluteString)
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
            let result = (bodies, urls, end)
            outcome.result.withLock { $0 = result }
            done.signal()
        }
        done.wait()
        // The task sets the outcome before it signals, and the wait returns only after the signal.
        return outcome.result.withLock { $0! }
    }

    final class PagesOutcome: Sendable {
        let result = Mutex<(bodies: [String], urls: [String], end: PagesEnd)?>(nil)
    }
}
