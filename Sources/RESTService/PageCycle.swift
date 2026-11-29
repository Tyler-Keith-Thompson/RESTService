/// A next page that leads back to a page ``Pages`` has already read.
///
/// RFC 8288 says nothing about a series whose `next` links loop, and following one would never
/// end, so the sequence throws this instead of reading the page again. It throws rather than
/// ending quietly because a loop is a server's mistake that may hide pages: a `next` link that
/// ignores its page number stops at the second page.
public struct PageCycle: Error, Hashable, Sendable {
    /// Creates the error.
    public init() {}
}
