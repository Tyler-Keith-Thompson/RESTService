/// A status that isn't a server error, 500 through 599, given to ``HTTPServerError/init(request:response:data:url:)``.
public struct NotServerErrorStatus: Error, Hashable, Sendable {
    /// Creates the error.
    public init() {}
}
