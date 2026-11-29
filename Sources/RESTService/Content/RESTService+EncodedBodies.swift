import Afluent
import Foundation
import HTTPTypes

// Overloads of the methods that take a body, each calling the protocol's one requirement with the
// encoded body, so a mock that stubs `request` answers them too and the protocol gains no
// requirement. The encoder is a parameter with no default: a default JSONEncoder would make
// `post(url, body: data)` ambiguous, as `Data` is itself Encodable. A request-modifier helper
// that sets the body was rejected: a modifier changes the method, target and header fields, and
// the body is the call's.
extension RESTService {
    /// A request with `method` to `url`, carrying `body` encoded by `encoder`, changed by
    /// `requestModifier` before it is sent.
    ///
    /// ```swift
    /// let work = client.request(url, method: .post, body: newUser, encoder: JSONEncoder())
    /// ```
    ///
    /// The body is encoded once, as the work is made, so every execution sends the same bytes.
    /// The request's `Content-Type` is set to the encoder's ``ContentEncoder/mediaType``, such as
    /// `application/json` for `JSONEncoder`, replacing a default field of that name, before
    /// `requestModifier` runs, so the modifier sees it and may change it.
    ///
    /// - Parameters:
    ///   - url: The URL to send the request to.
    ///   - method: The request's method.
    ///   - body: The value to send as the request's content.
    ///   - encoder: The format to encode it with, such as `JSONEncoder()`.
    ///   - requestModifier: Runs on every execution, before the request is sent.
    /// - Returns: Work that sends the request each time it is executed, until it is cancelled, and
    ///   gives the response. It throws the encoder's error, unchanged, sending nothing, when
    ///   `body` doesn't encode, and otherwise throws as
    ///   ``request(_:method:body:requestModifier:)`` does.
    public func request(
        _ url: URL,
        method: HTTPRequest.Method,
        body: some Encodable,
        encoder: some ContentEncoder,
        requestModifier: @escaping RequestModifier
    ) -> any AsynchronousUnitOfWork<Output> {
        // Encoded here, not in the work, so neither the value nor the encoder has to be Sendable,
        // and a retry doesn't encode again. The requirement is called once, here, as the `Data`
        // overloads call it, so a retry re-runs the one request's work rather than asking for
        // another. A failure is the work's, so nothing throws until it runs.
        let mediaType = encoder.mediaType
        let data: Data
        do {
            data = try encoder.encode(body)
        } catch {
            return DeferredTask<Output> { throw error }.eraseToAnyUnitOfWork()
        }
        return request(url, method: method, body: data) { request in
            var request = request
            request.headerFields.setValue(mediaType)
            return try await requestModifier(request)
        }
    }

    /// A request with `method` to `url`, carrying `body` encoded by `encoder`, sent with the
    /// encoder's `Content-Type`.
    ///
    /// - Parameters:
    ///   - url: The URL to send the request to.
    ///   - method: The request's method.
    ///   - body: The value to send as the request's content.
    ///   - encoder: The format to encode it with, such as `JSONEncoder()`.
    /// - Returns: Work that sends the request each time it is executed, until it is cancelled, and
    ///   gives the response. It throws as ``request(_:method:body:encoder:requestModifier:)``
    ///   does.
    public func request(_ url: URL, method: HTTPRequest.Method, body: some Encodable, encoder: some ContentEncoder) -> any AsynchronousUnitOfWork<Output> {
        request(url, method: method, body: body, encoder: encoder, requestModifier: { $0 })
    }

    /// A POST request to `url`, carrying `body` encoded by `encoder`, changed by
    /// `requestModifier` before it is sent.
    ///
    /// The request's `Content-Type` is the encoder's ``ContentEncoder/mediaType``, set before
    /// `requestModifier` runs.
    ///
    /// - Parameters:
    ///   - url: The URL to send the request to.
    ///   - body: The value to send as the request's content.
    ///   - encoder: The format to encode it with, such as `JSONEncoder()`.
    ///   - requestModifier: Runs on every execution, before the request is sent.
    /// - Returns: Work that sends the request each time it is executed, until it is cancelled, and
    ///   gives the response. It throws as ``request(_:method:body:encoder:requestModifier:)``
    ///   does.
    public func post(_ url: URL, body: some Encodable, encoder: some ContentEncoder, requestModifier: @escaping RequestModifier) -> any AsynchronousUnitOfWork<Output> {
        request(url, method: .post, body: body, encoder: encoder, requestModifier: requestModifier)
    }

    /// A POST request to `url`, carrying `body` encoded by `encoder`, sent with the encoder's
    /// `Content-Type`.
    ///
    /// - Parameters:
    ///   - url: The URL to send the request to.
    ///   - body: The value to send as the request's content.
    ///   - encoder: The format to encode it with, such as `JSONEncoder()`.
    /// - Returns: Work that sends the request each time it is executed, until it is cancelled, and
    ///   gives the response. It throws as ``request(_:method:body:encoder:requestModifier:)``
    ///   does.
    public func post(_ url: URL, body: some Encodable, encoder: some ContentEncoder) -> any AsynchronousUnitOfWork<Output> {
        post(url, body: body, encoder: encoder, requestModifier: { $0 })
    }

    /// A PUT request to `url`, carrying `body` encoded by `encoder`, changed by
    /// `requestModifier` before it is sent.
    ///
    /// The request's `Content-Type` is the encoder's ``ContentEncoder/mediaType``, set before
    /// `requestModifier` runs.
    ///
    /// - Parameters:
    ///   - url: The URL to send the request to.
    ///   - body: The value to send as the request's content.
    ///   - encoder: The format to encode it with, such as `JSONEncoder()`.
    ///   - requestModifier: Runs on every execution, before the request is sent.
    /// - Returns: Work that sends the request each time it is executed, until it is cancelled, and
    ///   gives the response. It throws as ``request(_:method:body:encoder:requestModifier:)``
    ///   does.
    public func put(_ url: URL, body: some Encodable, encoder: some ContentEncoder, requestModifier: @escaping RequestModifier) -> any AsynchronousUnitOfWork<Output> {
        request(url, method: .put, body: body, encoder: encoder, requestModifier: requestModifier)
    }

    /// A PUT request to `url`, carrying `body` encoded by `encoder`, sent with the encoder's
    /// `Content-Type`.
    ///
    /// - Parameters:
    ///   - url: The URL to send the request to.
    ///   - body: The value to send as the request's content.
    ///   - encoder: The format to encode it with, such as `JSONEncoder()`.
    /// - Returns: Work that sends the request each time it is executed, until it is cancelled, and
    ///   gives the response. It throws as ``request(_:method:body:encoder:requestModifier:)``
    ///   does.
    public func put(_ url: URL, body: some Encodable, encoder: some ContentEncoder) -> any AsynchronousUnitOfWork<Output> {
        put(url, body: body, encoder: encoder, requestModifier: { $0 })
    }

    /// A PATCH request to `url`, carrying `body` encoded by `encoder`, changed by
    /// `requestModifier` before it is sent.
    ///
    /// The request's `Content-Type` is the encoder's ``ContentEncoder/mediaType``, set before
    /// `requestModifier` runs.
    ///
    /// - Parameters:
    ///   - url: The URL to send the request to.
    ///   - body: The value to send as the request's content.
    ///   - encoder: The format to encode it with, such as `JSONEncoder()`.
    ///   - requestModifier: Runs on every execution, before the request is sent.
    /// - Returns: Work that sends the request each time it is executed, until it is cancelled, and
    ///   gives the response. It throws as ``request(_:method:body:encoder:requestModifier:)``
    ///   does.
    public func patch(_ url: URL, body: some Encodable, encoder: some ContentEncoder, requestModifier: @escaping RequestModifier) -> any AsynchronousUnitOfWork<Output> {
        request(url, method: .patch, body: body, encoder: encoder, requestModifier: requestModifier)
    }

    /// A PATCH request to `url`, carrying `body` encoded by `encoder`, sent with the encoder's
    /// `Content-Type`.
    ///
    /// - Parameters:
    ///   - url: The URL to send the request to.
    ///   - body: The value to send as the request's content.
    ///   - encoder: The format to encode it with, such as `JSONEncoder()`.
    /// - Returns: Work that sends the request each time it is executed, until it is cancelled, and
    ///   gives the response. It throws as ``request(_:method:body:encoder:requestModifier:)``
    ///   does.
    public func patch(_ url: URL, body: some Encodable, encoder: some ContentEncoder) -> any AsynchronousUnitOfWork<Output> {
        patch(url, body: body, encoder: encoder, requestModifier: { $0 })
    }
}
