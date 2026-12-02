import Foundation
import HTTPTypes

// The methods RFC 9110 names, each a call to the protocol's one requirement, so a mock that stubs
// `request` answers them all. Each has one spelling, whose request modifier defaults to sending
// the request unchanged. GET, HEAD, DELETE, OPTIONS and TRACE take no body, as their content has
// no defined meaning; `request(_:method:body:)` sends one anyway. CONNECT has no spelling of its
// own: the work can't carry its tunnel, so `request(_:method:body:)` refuses it.
extension RESTService {
    // The requirement's own spelling, with defaults for `body` and `requestModifier`, can't live
    // here: an extension method with the requirement's signature becomes its default
    // implementation, which would call itself. So this spelling, without a modifier, sits beside
    // it, and a request that needs one calls the requirement.
    /// A request with `method` to `url`, carrying `body`, sent unchanged.
    ///
    /// A CONNECT is never sent. RFC 9110 §9.3.6 gives CONNECT a request-target "consisting of
    /// only the host and port number of the tunnel destination", and RFC 9112 §3.2.3 says a
    /// client "MUST send only the host and port". The work answers with a whole body and can't
    /// carry the tunnel a CONNECT opens. So rather than send a CONNECT
    /// that breaks the RFC, the work throws ``RESTServiceError/invalidRequest`` on every
    /// execution and sends nothing.
    ///
    /// - Parameters:
    ///   - url: The URL to send the request to.
    ///   - method: The request's method.
    ///   - body: The request's body; none by default. A TRACE can't carry one (RFC 9110 §9.3.8),
    ///     and an OPTIONS carries one only with a `Content-Type` that is a valid ``MediaType``
    ///     (§9.3.7): otherwise a non-empty body makes the work throw
    ///     ``RESTServiceError/invalidRequest``.
    /// - Returns: Work that sends the request each time it is executed, until it is cancelled, and
    ///   gives the response, whatever its status. It throws as
    ///   ``request(_:method:body:requestModifier:)`` does, including
    ///   ``RESTServiceError/invalidRequest`` for a CONNECT.
    public func request(_ url: URL, method: HTTPRequest.Method, body: Data? = nil) -> any AsynchronousUnitOfWork<RESTServiceResponse> {
        request(url, method: method, body: body, requestModifier: { $0 })
    }

    /// A GET request to `url`, changed by `requestModifier` before it is sent.
    ///
    /// - Parameters:
    ///   - url: The URL to send the request to.
    ///   - requestModifier: Runs on every execution, before the request is sent; by default it
    ///     returns the request unchanged.
    /// - Returns: Work that sends the request each time it is executed, until it is cancelled, and
    ///   gives the response, whatever its status. It throws as
    ///   ``request(_:method:body:requestModifier:)`` does.
    public func get(_ url: URL, requestModifier: @escaping RequestModifier = { $0 }) -> any AsynchronousUnitOfWork<RESTServiceResponse> {
        request(url, method: .get, body: nil, requestModifier: requestModifier)
    }

    /// A HEAD request to `url`, changed by `requestModifier` before it is sent.
    ///
    /// The response's body is empty, as a HEAD response has no content (RFC 9110 §9.3.2), unless
    /// `requestModifier` changes the method; its status and header fields are the server's.
    ///
    /// - Parameters:
    ///   - url: The URL to send the request to.
    ///   - requestModifier: Runs on every execution, before the request is sent; by default it
    ///     returns the request unchanged.
    /// - Returns: Work that sends the request each time it is executed, until it is cancelled, and
    ///   gives the response, whatever its status. It throws as
    ///   ``request(_:method:body:requestModifier:)`` does.
    public func head(_ url: URL, requestModifier: @escaping RequestModifier = { $0 }) -> any AsynchronousUnitOfWork<RESTServiceResponse> {
        request(url, method: .head, body: nil, requestModifier: requestModifier)
    }

    /// A POST request to `url`, carrying `body`, changed by `requestModifier` before it is sent.
    ///
    /// - Parameters:
    ///   - url: The URL to send the request to.
    ///   - body: The request's body; `nil` sends none.
    ///   - requestModifier: Runs on every execution, before the request is sent; by default it
    ///     returns the request unchanged.
    /// - Returns: Work that sends the request each time it is executed, until it is cancelled, and
    ///   gives the response, whatever its status. It throws as
    ///   ``request(_:method:body:requestModifier:)`` does.
    public func post(_ url: URL, body: Data?, requestModifier: @escaping RequestModifier = { $0 }) -> any AsynchronousUnitOfWork<RESTServiceResponse> {
        request(url, method: .post, body: body, requestModifier: requestModifier)
    }

    /// A PUT request to `url`, carrying `body`, changed by `requestModifier` before it is sent.
    ///
    /// - Parameters:
    ///   - url: The URL to send the request to.
    ///   - body: The request's body; `nil` sends none.
    ///   - requestModifier: Runs on every execution, before the request is sent; by default it
    ///     returns the request unchanged.
    /// - Returns: Work that sends the request each time it is executed, until it is cancelled, and
    ///   gives the response, whatever its status. It throws as
    ///   ``request(_:method:body:requestModifier:)`` does.
    public func put(_ url: URL, body: Data?, requestModifier: @escaping RequestModifier = { $0 }) -> any AsynchronousUnitOfWork<RESTServiceResponse> {
        request(url, method: .put, body: body, requestModifier: requestModifier)
    }

    /// A PATCH request to `url`, carrying `body`, changed by `requestModifier` before it is sent.
    ///
    /// - Parameters:
    ///   - url: The URL to send the request to.
    ///   - body: The request's body; `nil` sends none.
    ///   - requestModifier: Runs on every execution, before the request is sent; by default it
    ///     returns the request unchanged.
    /// - Returns: Work that sends the request each time it is executed, until it is cancelled, and
    ///   gives the response, whatever its status. It throws as
    ///   ``request(_:method:body:requestModifier:)`` does.
    public func patch(_ url: URL, body: Data?, requestModifier: @escaping RequestModifier = { $0 }) -> any AsynchronousUnitOfWork<RESTServiceResponse> {
        request(url, method: .patch, body: body, requestModifier: requestModifier)
    }

    /// A DELETE request to `url`, changed by `requestModifier` before it is sent.
    ///
    /// - Parameters:
    ///   - url: The URL to send the request to.
    ///   - requestModifier: Runs on every execution, before the request is sent; by default it
    ///     returns the request unchanged.
    /// - Returns: Work that sends the request each time it is executed, until it is cancelled, and
    ///   gives the response, whatever its status. It throws as
    ///   ``request(_:method:body:requestModifier:)`` does.
    public func delete(_ url: URL, requestModifier: @escaping RequestModifier = { $0 }) -> any AsynchronousUnitOfWork<RESTServiceResponse> {
        request(url, method: .delete, body: nil, requestModifier: requestModifier)
    }

    /// An OPTIONS request to `url`, changed by `requestModifier` before it is sent.
    ///
    /// - Parameters:
    ///   - url: The URL to send the request to.
    ///   - requestModifier: Runs on every execution, before the request is sent; by default it
    ///     returns the request unchanged.
    /// - Returns: Work that sends the request each time it is executed, until it is cancelled, and
    ///   gives the response, whatever its status. It throws as
    ///   ``request(_:method:body:requestModifier:)`` does, including
    ///   ``RESTServiceError/invalidRequest`` when the modifier sets the path to `*`.
    public func options(_ url: URL, requestModifier: @escaping RequestModifier = { $0 }) -> any AsynchronousUnitOfWork<RESTServiceResponse> {
        request(url, method: .options, body: nil, requestModifier: requestModifier)
    }

    /// A TRACE request to `url`, changed by `requestModifier` before it is sent.
    ///
    /// The response to a TRACE echoes the request, so it starts with none of the configuration's
    /// ``RESTServiceConfiguration/headerFields`` (RFC 9110 §9.3.8: a client MUST NOT generate
    /// fields with sensitive data in one); a field `requestModifier` sets is sent. It carries no
    /// body.
    ///
    /// - Parameters:
    ///   - url: The URL to send the request to.
    ///   - requestModifier: Runs on every execution, before the request is sent; by default it
    ///     returns the request unchanged.
    /// - Returns: Work that sends the request each time it is executed, until it is cancelled, and
    ///   gives the response, whatever its status. It throws as
    ///   ``request(_:method:body:requestModifier:)`` does.
    public func trace(_ url: URL, requestModifier: @escaping RequestModifier = { $0 }) -> any AsynchronousUnitOfWork<RESTServiceResponse> {
        request(url, method: .trace, body: nil, requestModifier: requestModifier)
    }
}
