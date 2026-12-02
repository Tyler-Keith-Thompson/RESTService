import OpenAPIRuntime
import RESTService

// An initializer on Afluent's DeferredTask, so a generated call starts the way every unit of work
// does. Rejected: a method on any generated client (`api.unitOfWork { }`), since Swift can't extend
// `Sendable` and each generated `APIProtocol` belongs to the adopter's module; a method key path
// (`api.deferred(\.getUser, input)`), since Swift 6.4's release compiler refuses key paths to
// methods (SE-0479's KeyPathWithMethodMembers is experimental); and a plain `DeferredTask` with an
// operator that unwraps the errors, since every call would have to remember it.
extension DeferredTask {
    /// Work that calls an operation of a client swift-openapi-generator generates, throwing
    /// RESTService's errors as RESTService's own requests do.
    ///
    /// ```swift
    /// let user = try await DeferredTask(api) { try await $0.getUser(path: .init(id: 42)) }
    ///     .retryTransportFailures()
    ///     .execute()
    /// ```
    ///
    /// Nothing is sent until the work is executed, and each execution, a retry's included, calls
    /// `operation` again, so the generated client builds and sends the request afresh.
    ///
    /// The generated client wraps every error in its `ClientError`. This work throws the error
    /// inside instead when it is RESTService's or a cancellation, so a `catch` and an operator
    /// such as `respondToRateLimiting(fallback:)` see what a RESTService request throws:
    ///
    /// - ``/RESTService/HTTPClientError`` for a 4xx and ``/RESTService/HTTPServerError`` for a
    ///   5xx, carrying the request, the response and its body's first 1 MiB, whether or not the
    ///   document describes the status;
    /// - ``/RESTService/RESTServiceError`` when no response arrives or the request can't be sent;
    /// - `CancellationError` when the work is cancelled.
    ///
    /// Any other error stays the generated client's `ClientError`, such as a body that doesn't
    /// decode as its operation's type, a response with a content type the operation doesn't
    /// describe, or an error a streamed request body throws.
    ///
    /// - Parameters:
    ///   - client: The generated client `operation` is handed.
    ///   - operation: Calls one of the client's operations and returns its output, or a value
    ///     made from it.
    public init<Client: Sendable>(
        _ client: Client,
        @_inheritActorContext operation: @escaping @Sendable (Client) async throws -> Success
    ) {
        self.init {
            do {
                return try await operation(client)
            } catch let error as ClientError {
                throw error.restServiceError ?? error
            }
        }
    }
}

extension ClientError {
    // Matched by type rather than by where the generated client failed (no response yet, say): a
    // cancellation or a connection lost while the generated client reads a 2xx body fails in its
    // deserializer, with a response, and is still RESTService's.
    /// The error inside, when RESTService threw it or the work was cancelled.
    fileprivate var restServiceError: (any Error)? {
        switch underlyingError {
        case is any HTTPError, is RESTServiceError, is CancellationError: underlyingError
        default: nil
        }
    }
}
