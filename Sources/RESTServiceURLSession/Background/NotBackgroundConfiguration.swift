#if canImport(Darwin)
/// A `URLSessionConfiguration` with no identifier, given to
/// ``BackgroundSessionConfiguration/init(_:userAgent:)``: only a configuration from
/// `URLSessionConfiguration.background(withIdentifier:)` has one.
public struct NotBackgroundConfiguration: Error, Hashable, Sendable {
    /// Creates the error.
    public init() {}
}
#endif
