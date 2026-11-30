import Foundation
import HTTPTypes

// The methods RFC 9110 names, each a call to the protocol's one requirement, so a mock that stubs
// `request` answers them all. GET, HEAD, DELETE, OPTIONS, TRACE and CONNECT take no body, as their
// content has no defined meaning; `request(_:method:body:)` sends one anyway.
extension RESTService {
    /// A request with `method` to `url`, carrying `body`, sent unchanged.
    ///
    /// - Parameters:
    ///   - url: The URL to send the request to.
    ///   - method: The request's method.
    ///   - body: The request's body; none by default. A TRACE can't carry one (RFC 9110 §9.3.8):
    ///     a non-empty body makes the work throw ``RESTServiceError/invalidRequest``.
    /// - Returns: Work that sends the request each time it is executed, until it is cancelled, and
    ///   gives the response, whatever its status. It throws as
    ///   ``request(_:method:body:requestModifier:)`` does.
    public func request(_ url: URL, method: HTTPRequest.Method, body: Data? = nil) -> any AsynchronousUnitOfWork<Output> {
        request(url, method: method, body: body, requestModifier: { $0 })
    }

    /// A GET request to `url`, changed by `requestModifier` before it is sent.
    ///
    /// - Parameters:
    ///   - url: The URL to send the request to.
    ///   - requestModifier: Runs on every execution, before the request is sent.
    /// - Returns: Work that sends the request each time it is executed, until it is cancelled, and
    ///   gives the response, whatever its status. It throws as
    ///   ``request(_:method:body:requestModifier:)`` does.
    public func get(_ url: URL, requestModifier: @escaping RequestModifier) -> any AsynchronousUnitOfWork<Output> {
        request(url, method: .get, body: nil, requestModifier: requestModifier)
    }

    /// A GET request to `url`, sent unchanged.
    ///
    /// - Parameter url: The URL to send the request to.
    /// - Returns: Work that sends the request each time it is executed, until it is cancelled, and
    ///   gives the response, whatever its status. It throws as
    ///   ``request(_:method:body:requestModifier:)`` does.
    public func get(_ url: URL) -> any AsynchronousUnitOfWork<Output> {
        get(url, requestModifier: { $0 })
    }

    /// A HEAD request to `url`, changed by `requestModifier` before it is sent.
    ///
    /// The response's body is empty, as a HEAD response has no content (RFC 9110 §9.3.2), unless
    /// `requestModifier` changes the method; its status and header fields are the server's.
    ///
    /// - Parameters:
    ///   - url: The URL to send the request to.
    ///   - requestModifier: Runs on every execution, before the request is sent.
    /// - Returns: Work that sends the request each time it is executed, until it is cancelled, and
    ///   gives the response, whatever its status. It throws as
    ///   ``request(_:method:body:requestModifier:)`` does.
    public func head(_ url: URL, requestModifier: @escaping RequestModifier) -> any AsynchronousUnitOfWork<Output> {
        request(url, method: .head, body: nil, requestModifier: requestModifier)
    }

    /// A HEAD request to `url`, sent unchanged.
    ///
    /// The response's body is always empty, as a HEAD response has no content (RFC 9110 §9.3.2);
    /// its status and header fields are the server's.
    ///
    /// - Parameter url: The URL to send the request to.
    /// - Returns: Work that sends the request each time it is executed, until it is cancelled, and
    ///   gives the response, whatever its status. It throws as
    ///   ``request(_:method:body:requestModifier:)`` does.
    public func head(_ url: URL) -> any AsynchronousUnitOfWork<Output> {
        head(url, requestModifier: { $0 })
    }

    /// A POST request to `url`, carrying `body`, changed by `requestModifier` before it is sent.
    ///
    /// - Parameters:
    ///   - url: The URL to send the request to.
    ///   - body: The request's body; `nil` sends none.
    ///   - requestModifier: Runs on every execution, before the request is sent.
    /// - Returns: Work that sends the request each time it is executed, until it is cancelled, and
    ///   gives the response, whatever its status. It throws as
    ///   ``request(_:method:body:requestModifier:)`` does.
    public func post(_ url: URL, body: Data?, requestModifier: @escaping RequestModifier) -> any AsynchronousUnitOfWork<Output> {
        request(url, method: .post, body: body, requestModifier: requestModifier)
    }

    /// A POST request to `url`, carrying `body`, sent unchanged.
    ///
    /// - Parameters:
    ///   - url: The URL to send the request to.
    ///   - body: The request's body; `nil` sends none.
    /// - Returns: Work that sends the request each time it is executed, until it is cancelled, and
    ///   gives the response, whatever its status. It throws as
    ///   ``request(_:method:body:requestModifier:)`` does.
    public func post(_ url: URL, body: Data?) -> any AsynchronousUnitOfWork<Output> {
        post(url, body: body, requestModifier: { $0 })
    }

    /// A PUT request to `url`, carrying `body`, changed by `requestModifier` before it is sent.
    ///
    /// - Parameters:
    ///   - url: The URL to send the request to.
    ///   - body: The request's body; `nil` sends none.
    ///   - requestModifier: Runs on every execution, before the request is sent.
    /// - Returns: Work that sends the request each time it is executed, until it is cancelled, and
    ///   gives the response, whatever its status. It throws as
    ///   ``request(_:method:body:requestModifier:)`` does.
    public func put(_ url: URL, body: Data?, requestModifier: @escaping RequestModifier) -> any AsynchronousUnitOfWork<Output> {
        request(url, method: .put, body: body, requestModifier: requestModifier)
    }

    /// A PUT request to `url`, carrying `body`, sent unchanged.
    ///
    /// - Parameters:
    ///   - url: The URL to send the request to.
    ///   - body: The request's body; `nil` sends none.
    /// - Returns: Work that sends the request each time it is executed, until it is cancelled, and
    ///   gives the response, whatever its status. It throws as
    ///   ``request(_:method:body:requestModifier:)`` does.
    public func put(_ url: URL, body: Data?) -> any AsynchronousUnitOfWork<Output> {
        put(url, body: body, requestModifier: { $0 })
    }

    /// A PATCH request to `url`, carrying `body`, changed by `requestModifier` before it is sent.
    ///
    /// - Parameters:
    ///   - url: The URL to send the request to.
    ///   - body: The request's body; `nil` sends none.
    ///   - requestModifier: Runs on every execution, before the request is sent.
    /// - Returns: Work that sends the request each time it is executed, until it is cancelled, and
    ///   gives the response, whatever its status. It throws as
    ///   ``request(_:method:body:requestModifier:)`` does.
    public func patch(_ url: URL, body: Data?, requestModifier: @escaping RequestModifier) -> any AsynchronousUnitOfWork<Output> {
        request(url, method: .patch, body: body, requestModifier: requestModifier)
    }

    /// A PATCH request to `url`, carrying `body`, sent unchanged.
    ///
    /// - Parameters:
    ///   - url: The URL to send the request to.
    ///   - body: The request's body; `nil` sends none.
    /// - Returns: Work that sends the request each time it is executed, until it is cancelled, and
    ///   gives the response, whatever its status. It throws as
    ///   ``request(_:method:body:requestModifier:)`` does.
    public func patch(_ url: URL, body: Data?) -> any AsynchronousUnitOfWork<Output> {
        patch(url, body: body, requestModifier: { $0 })
    }

    /// A DELETE request to `url`, changed by `requestModifier` before it is sent.
    ///
    /// - Parameters:
    ///   - url: The URL to send the request to.
    ///   - requestModifier: Runs on every execution, before the request is sent.
    /// - Returns: Work that sends the request each time it is executed, until it is cancelled, and
    ///   gives the response, whatever its status. It throws as
    ///   ``request(_:method:body:requestModifier:)`` does.
    public func delete(_ url: URL, requestModifier: @escaping RequestModifier) -> any AsynchronousUnitOfWork<Output> {
        request(url, method: .delete, body: nil, requestModifier: requestModifier)
    }

    /// A DELETE request to `url`, sent unchanged.
    ///
    /// - Parameter url: The URL to send the request to.
    /// - Returns: Work that sends the request each time it is executed, until it is cancelled, and
    ///   gives the response, whatever its status. It throws as
    ///   ``request(_:method:body:requestModifier:)`` does.
    public func delete(_ url: URL) -> any AsynchronousUnitOfWork<Output> {
        delete(url, requestModifier: { $0 })
    }

    /// An OPTIONS request to `url`, changed by `requestModifier` before it is sent.
    ///
    /// - Parameters:
    ///   - url: The URL to send the request to.
    ///   - requestModifier: Runs on every execution, before the request is sent.
    /// - Returns: Work that sends the request each time it is executed, until it is cancelled, and
    ///   gives the response, whatever its status. It throws as
    ///   ``request(_:method:body:requestModifier:)`` does, including
    ///   ``RESTServiceError/invalidRequest`` when the modifier sets the path to `*`.
    public func options(_ url: URL, requestModifier: @escaping RequestModifier) -> any AsynchronousUnitOfWork<Output> {
        request(url, method: .options, body: nil, requestModifier: requestModifier)
    }

    /// An OPTIONS request to `url`, sent unchanged.
    ///
    /// - Parameter url: The URL to send the request to.
    /// - Returns: Work that sends the request each time it is executed, until it is cancelled, and
    ///   gives the response, whatever its status. It throws as
    ///   ``request(_:method:body:requestModifier:)`` does.
    public func options(_ url: URL) -> any AsynchronousUnitOfWork<Output> {
        options(url, requestModifier: { $0 })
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
    ///   - requestModifier: Runs on every execution, before the request is sent.
    /// - Returns: Work that sends the request each time it is executed, until it is cancelled, and
    ///   gives the response, whatever its status. It throws as
    ///   ``request(_:method:body:requestModifier:)`` does.
    public func trace(_ url: URL, requestModifier: @escaping RequestModifier) -> any AsynchronousUnitOfWork<Output> {
        request(url, method: .trace, body: nil, requestModifier: requestModifier)
    }

    /// A TRACE request to `url`, sent unchanged.
    ///
    /// The response to a TRACE echoes the request, so it carries none of the configuration's
    /// ``RESTServiceConfiguration/headerFields`` (RFC 9110 §9.3.8: a client MUST NOT generate
    /// fields with sensitive data in one), and no body.
    ///
    /// - Parameter url: The URL to send the request to.
    /// - Returns: Work that sends the request each time it is executed, until it is cancelled, and
    ///   gives the response, whatever its status. It throws as
    ///   ``request(_:method:body:requestModifier:)`` does.
    public func trace(_ url: URL) -> any AsynchronousUnitOfWork<Output> {
        trace(url, requestModifier: { $0 })
    }

    /// A CONNECT request to `url`, which is never sent.
    ///
    /// RFC 9110 §9.3.6 gives CONNECT a request-target "consisting of only the host and port number
    /// of the tunnel destination", and RFC 9112 §3.2.3 says a client "MUST send only the host and
    /// port". URLSession sends every method to a URL's path and can't send that form, and the
    /// work can't carry a tunnel. So rather than send a CONNECT that breaks the RFC, the work
    /// throws ``RESTServiceError/invalidRequest`` on every execution, after `requestModifier`
    /// runs, and sends nothing.
    ///
    /// - Parameters:
    ///   - url: The tunnel's URL.
    ///   - requestModifier: Runs on every execution; whatever it throws arrives unchanged.
    /// - Returns: Work that throws ``RESTServiceError/invalidRequest`` each time it is executed,
    ///   unless `requestModifier` throws first, or `CancellationError` once it is cancelled.
    public func connect(_ url: URL, requestModifier: @escaping RequestModifier) -> any AsynchronousUnitOfWork<Output> {
        request(url, method: .connect, body: nil, requestModifier: requestModifier)
    }

    /// A CONNECT request to `url`, which is never sent.
    ///
    /// URLSession can't send a CONNECT's request-target, the tunnel's host and port alone
    /// (RFC 9110 §9.3.6), so the work throws ``RESTServiceError/invalidRequest`` as
    /// ``connect(_:requestModifier:)`` explains.
    ///
    /// - Parameter url: The tunnel's URL.
    /// - Returns: Work that throws ``RESTServiceError/invalidRequest`` each time it is executed,
    ///   or `CancellationError` once it is cancelled.
    public func connect(_ url: URL) -> any AsynchronousUnitOfWork<Output> {
        connect(url, requestModifier: { $0 })
    }
}
