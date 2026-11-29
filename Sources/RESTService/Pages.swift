import Afluent
import Foundation
import HTTPTypes

// A small iterator of its own, after these were rejected: Afluent 1.1.53 has no unfold (its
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
/// `next` (RFC 8288 §3), as ``WebLinks/url(for:)`` finds it, resolved against the URL the page was
/// read from:
///
/// ```swift
/// let pages = Pages(startingAt: url) { page in
///     client.get(page)
/// }
/// for try await (data, response) in pages {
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
/// each page and the URL it was read from:
///
/// ```swift
/// let pages = Pages(startingAt: url, next: { output, _ in
///     try JSONDecoder().decode(Envelope.self, from: output.data).next
/// }) { page in
///     client.get(page)
/// }
/// ```
///
/// Nothing is sent until the sequence is iterated. Each call to `next()` executes one page's work
/// and gives its body and response, so a loop that breaks after a page sends nothing more. A task
/// cancelled between pages sends nothing more either: its next call throws `CancellationError`.
/// Each iteration starts again from the first URL.
///
/// The sequence ends after a page that has no next one. It throws, and then ends, when:
///
/// - a page's work throws, such as ``HTTPClientError`` for a 4xx, which arrives unchanged;
/// - `next` throws, such as ``MalformedWebLink`` from a `Link` field that breaks the grammar;
/// - a next URL is one the iteration has already read, which throws ``PageCycle``.
///
/// `next` runs when the page after it is asked for, not when its page arrives, so a page whose
/// `Link` field is malformed is still given, and the call after it throws.
///
/// RFC 8288 §5 warns that links from header fields can't be trusted. A client with a
/// ``RESTServiceConfiguration/baseURL`` sends its default header fields only to that URL's origin,
/// so a `next` link to another server gets none of them. A client without one sends them with
/// every request, so give the client a base URL when those fields carry credentials.
///
/// Pass an absolute URL. The page's URL is the one requested: one without a scheme reaches the
/// closure as it is, but a relative `Link` reference can't resolve against it and throws
/// ``MalformedWebLink``.
public struct Pages: AsyncSequence, Sendable {
    /// The URL of the first page.
    private let first: URL
    /// Gives the URL of the page after one.
    private let nextURL: @Sendable (RESTService.Output, URL) throws -> URL?
    /// Makes a page's work from its URL.
    private let page: @Sendable (URL) -> any AsynchronousUnitOfWork<RESTService.Output>

    /// The pages from `first`, each after the one before, read by the work `page` makes.
    ///
    /// - Parameters:
    ///   - first: The URL of the first page, absolute.
    ///   - next: Gives the URL of the page after one, from its output and the URL it was read
    ///     from, or `nil` when it is the last; what it throws ends the sequence. Defaults to the
    ///     target of the `Link` field's first `next` link without an `anchor`, relation types
    ///     compared case-insensitively, resolved against the page's URL.
    ///   - page: Makes the work that reads the page at a URL. It runs once per page, when the
    ///     sequence asks for that page.
    public init(
        startingAt first: URL,
        // The page's URL is the one requested: the client's output doesn't carry the URL a
        // redirect ended at, which RFC 3986 §5.1.3 would make the base instead.
        next: @escaping @Sendable (RESTService.Output, URL) throws -> URL? = { output, url in
            try output.response.headerFields.value(WebLinks.self, context: url)?.url(for: .next)
        },
        page: @escaping @Sendable (URL) -> any AsynchronousUnitOfWork<RESTService.Output>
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
            /// The last page given, and the URL it was read from.
            case read(RESTService.Output, URL)
            /// The last page had no next one, or something threw.
            case finished
        }

        private var state: State
        // Absolute URLs, so a relative URL and its resolved form count as one page.
        private var visited: Set<URL>
        private let nextURL: @Sendable (RESTService.Output, URL) throws -> URL?
        private let page: @Sendable (URL) -> any AsynchronousUnitOfWork<RESTService.Output>

        fileprivate init(_ pages: Pages) {
            state = .unread(pages.first)
            visited = [pages.first.absoluteURL]
            nextURL = pages.nextURL
            page = pages.page
        }

        /// The next page's body and response, or `nil` after the last page.
        ///
        /// - Throws: What the page's work throws; what `next` throws; ``PageCycle`` when the next
        ///   URL is one already read; `CancellationError` when the task is cancelled before the
        ///   page is sent. Nothing is sent after a throw, and later calls return `nil`.
        /// - Complexity: O(1) besides the page's work and `next`; the iteration holds every URL
        ///   it has read.
        public mutating func next() async throws -> RESTService.Output? {
            let url: URL
            switch state {
            case .finished:
                return nil
            case .unread(let first):
                url = first
            case .read(let output, let pageURL):
                state = .finished
                guard let following = try nextURL(output, pageURL) else { return nil }
                guard visited.insert(following.absoluteURL).inserted else { throw PageCycle() }
                url = following
            }
            state = .finished
            try Task.checkCancellation()
            let output = try await page(url).execute()
            state = .read(output, url)
            return output
        }
    }

    public func makeAsyncIterator() -> AsyncIterator {
        AsyncIterator(self)
    }
}
