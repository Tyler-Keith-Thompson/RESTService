/// The elements a stream delivers, taken one at a time by whoever asks next.
///
/// An `AsyncThrowingStream` has one consumer, and ends when its iterator is discarded, so the
/// iterator lives here, where each ``next()`` resumes it rather than starting another.
actor Inbox<Element: Sendable> {
    private var iterator: AsyncThrowingStream<Element, any Error>.Iterator

    /// An inbox of `stream`'s elements.
    init(_ stream: AsyncThrowingStream<Element, any Error>) {
        iterator = stream.makeAsyncIterator()
    }

    /// The stream's next element, or `nil` once it has ended.
    ///
    /// One caller at a time: a second call while one waits would iterate the stream twice at once,
    /// which the stream refuses.
    ///
    /// - Throws: The error the stream ended with.
    func next() async throws -> Element? {
        // Copied out and back: the iterator's state lives in a reference it shares with the copy,
        // and a stored property can't be mutated across the await.
        var iterator = iterator
        let element = try await iterator.next(isolation: self)
        self.iterator = iterator
        return element
    }
}
