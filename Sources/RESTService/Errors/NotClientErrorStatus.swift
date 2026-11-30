/// A status that isn't a client error, 400 through 499, given to ``HTTPClientError/init(request:response:data:url:)``.
public struct NotClientErrorStatus: Error, Hashable, Sendable {
    /// Creates the error.
    public init() {}
}
