import Afluent
import Foundation
import HTTPTypes

// A small iterator of its own, after these were rejected: Afluent 1.1.55 has no unfold (its
// `Deferred` and `AsyncIteratorSequence` wrap a sequence or an iterator something else makes, and
// `scan` needs an upstream); swift-async-algorithms has none either and isn't a dependency; and the
// standard library's `AsyncThrowingStream(unfolding:)` takes a `@Sendable` closure, so the next URL
// and the pages visited would sit behind a Mutex, its stream is single-pass, so every iteration
// would need one of its own, and a task cancelled before a call ends it with `nil` instead of
// throwing `CancellationError` as the client's work does.
/// The pages of a paginated collection, each read when the sequence asks for it, from a first URL
/// through each page's next one.
///
/// By default the next page is the target of the page's `Link` field with the relation type
/// `next` (RFC 8288 §3), as ``WebLinks/url(for:)`` finds it, resolved against the URL the page
/// came from, its ``RESTServiceResponse/url`` (after any redirect, as RFC 3986 §5.1.3 has it):
///
/// ```swift
/// let pages = Pages(startingAt: url) { page in
///     client.get(page)
/// }
/// for try await page in pages {
///     // One page at a time.
/// }
/// ```
///
/// The closure makes each page's work from its URL, so the operators each page needs compose onto
/// it, such as ``Afluent/AsynchronousUnitOfWork/respondToRateLimiting(retries:fallback:maximumWait:retryingNonIdempotentMethods:)``.
/// The sequence retries nothing itself:
///
/// ```swift
/// let pages = Pages(startingAt: url) { page in
///     client.get(page)
///         .respondToRateLimiting(fallback: { ExponentialBackoffStrategy(initialDelay: .seconds(1)) })
/// }
/// ```
///
/// An API that puts the next page somewhere else, such as in the body, passes `next`, which gets
/// each page's output:
///
/// ```swift
/// let pages = Pages(startingAt: url, next: { output in
///     try JSONDecoder().decode(Envelope.self, from: output.data).next
/// }) { page in
///     client.get(page)
/// }
/// ```
///
/// Nothing is sent until the sequence is iterated. Each call to `next()` executes one page's work
/// and gives its ``RESTServiceResponse``, so a loop that breaks after a page sends nothing more. A
/// task cancelled between pages sends nothing more either: its next call throws
/// `CancellationError`.
/// Each iteration starts again from the first URL.
///
/// The sequence ends after a page that has no next one. It throws, and then ends, when:
///
/// - a page's work throws, such as ``HTTPClientError`` for a 4xx, which arrives unchanged;
/// - `next` throws, such as ``MalformedWebLink`` from a `Link` field that breaks the grammar;
/// - a next URL is one the iteration has already asked for or a page came from, which throws
///   ``PageCycle``.
///
/// `next` runs when the page after it is asked for, not when its page arrives, so a page whose
/// `Link` field is malformed is still given, and the call after it throws.
///
/// RFC 8288 §5 warns that links from header fields can't be trusted. A client with a
/// ``RESTServiceConfiguration/baseURL`` sends its default header fields only to that URL's origin,
/// so a `next` link to another server gets none of them. A client without one sends them with
/// every request, so give the client a base URL when those fields carry credentials.
///
/// Pass an absolute URL; one without a scheme reaches the closure as it is. ``PageCycle`` compares
/// a next URL with both the URLs the pages were asked for and the ones they came from, so a `next`
/// link to the URL a redirected page ended at throws rather than reading that page again. It
/// leaves out fragments, as RFC 3986 §6.1 does when comparing URIs to choose a retrieval, so a
/// `next` link to `#more`, or to a page already read with another fragment, throws too.
public struct Pages: AsyncSequence, Sendable {
    /// The URL of the first page.
    private let first: URL
    /// Gives the URL of the page after one.
    private let nextURL: @Sendable (RESTServiceResponse) throws -> URL?
    /// Makes a page's work from its URL.
    private let page: @Sendable (URL) -> any AsynchronousUnitOfWork<RESTServiceResponse>

    /// The pages from `first`, each after the one before, read by the work `page` makes.
    ///
    /// - Parameters:
    ///   - first: The URL of the first page, absolute.
    ///   - next: Gives the URL of the page after one from its output, or `nil` when it is the
    ///     last; what it throws ends the sequence. Defaults to the target of the `Link` field's
    ///     first `next` link without an `anchor`, relation types compared case-insensitively,
    ///     resolved against the page's ``RESTServiceResponse/url``, the URL the page came from.
    ///   - page: Makes the work that reads the page at a URL. It runs once per page, when the
    ///     sequence asks for that page.
    public init(
        startingAt first: URL,
        // The base is the URL the page came from, not the one asked for: after a redirect,
        // RFC 3986 §5.1.3 makes the last request's URL the base of the page's references.
        next: @escaping @Sendable (RESTServiceResponse) throws -> URL? = { output in
            try output.response.headerFields.value(WebLinks.self, context: output.url)?.url(for: .next)
        },
        page: @escaping @Sendable (URL) -> any AsynchronousUnitOfWork<RESTServiceResponse>
    ) {
        self.first = first
        nextURL = next
        self.page = page
    }

    /// Reads the pages one at a time, starting from the first.
    public struct AsyncIterator: AsyncIteratorProtocol, Sendable {
        /// Where the iteration is.
        private enum State: Sendable {
            /// No page has been read; the first is at this URL.
            case unread(URL)
            /// The last page given.
            case read(RESTServiceResponse)
            /// The last page had no next one, or something threw.
            case finished
        }

        private var state: State
        // Absolute URLs without their fragments, so a relative URL and its resolved form count as
        // one page, and so does a URL that differs only by its fragment: RFC 3986 §6.1 excludes
        // fragments when URIs are compared to select a network action, and §4.4 says a
        // same-document reference "should not result in a new retrieval action". It holds each
        // page's requested URL and the URL it came from, which differ after a redirect.
        private var visited: Set<URL>
        private let nextURL: @Sendable (RESTServiceResponse) throws -> URL?
        private let page: @Sendable (URL) -> any AsynchronousUnitOfWork<RESTServiceResponse>

        fileprivate init(_ pages: Pages) {
            state = .unread(pages.first)
            visited = [pages.first.absoluteURLWithoutFragment]
            nextURL = pages.nextURL
            page = pages.page
        }

        /// The next page's body, response and URL, or `nil` after the last page.
        ///
        /// - Throws: What the page's work throws; what `next` throws; ``PageCycle`` when the next
        ///   URL is one already asked for or one a page came from; `CancellationError` when the
        ///   task is cancelled before the page is sent. Nothing is sent after a throw, and later calls return `nil`.
        /// - Complexity: O(1) besides the page's work and `next`; the iteration holds every URL
        ///   it has asked for and every URL a page came from.
        public mutating func next() async throws -> RESTServiceResponse? {
            let url: URL
            switch state {
            case .finished:
                return nil
            case .unread(let first):
                url = first
            case .read(let output):
                state = .finished
                guard let following = try nextURL(output) else { return nil }
                guard visited.insert(following.absoluteURLWithoutFragment).inserted else { throw PageCycle() }
                url = following
            }
            state = .finished
            try Task.checkCancellation()
            let output = try await page(url).execute()
            visited.insert(output.url.absoluteURLWithoutFragment)
            state = .read(output)
            return output
        }
    }

    public func makeAsyncIterator() -> AsyncIterator {
        AsyncIterator(self)
    }
}

extension URL {
    /// The absolute URL with its fragment removed, so two URLs that differ only by it compare equal.
    fileprivate var absoluteURLWithoutFragment: URL {
        // A URL that URLComponents can't take apart is compared whole.
        guard var components = URLComponents(url: absoluteURL, resolvingAgainstBaseURL: false) else {
            return absoluteURL
        }
        components.fragment = nil
        return components.url ?? absoluteURL
    }
}
