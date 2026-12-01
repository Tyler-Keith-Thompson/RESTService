/// A `Last-Event-ID` value that can't be sent: an empty ID, or one that is not a field value RFC
/// 9110 §5.5 allows, such as one holding a control character or starting or ending with a space.
///
/// ``LastEventID/init(_:context:)`` throws it.
public struct MalformedLastEventID: Error, Hashable, Sendable {
    /// Creates the error.
    public init() {}
}
