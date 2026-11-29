import Afluent
import DependencyInjection
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import HTTPTypes
import HTTPTypesFoundation

// The leading underscore keeps the conformer out of autocomplete, so callers reach for the
// protocol and resolve it from `Container.RESTService`.
struct _RESTService: RESTService {
    @ConstructorInjected(Container.urlSession) var urlSession: URLSession

    func request(
        _ url: URL,
        method: HTTPRequest.Method,
        body: Data?,
        requestModifier: @escaping RequestModifier
    ) -> any AsynchronousUnitOfWork<Response> {
        let urlSession = urlSession
        return DeferredTask { try await requestModifier(Request(body: body, httpRequest: try HTTPRequest(method: method, checking: url))) }
            .tryMap { try URLRequest(sending: $0) }
            .flatMap { request in
                urlSession.deferredDataTask(for: request)
                    .tryMap { try Response(answering: request, body: $0.data, urlResponse: $0.response) }
            }
    }
}

extension Container {
    /// The default ``RESTService/RESTService``, sending its requests over ``urlSession``.
    ///
    /// Each resolution builds a client over the session ``urlSession`` resolves to then; clients
    /// hold no other state.
    public static let RESTService = Factory { _RESTService() as RESTService }
}

extension HTTPRequest {
    // HTTPTypes traps on a URL without a scheme (and on Linux on one URLComponents can't read),
    // so the URL is checked here, where a caller gets an error instead.
    fileprivate init(method: Method, checking url: URL) throws(URLError) {
        guard url.scheme != nil, URLComponents(url: url, resolvingAgainstBaseURL: true)?.string != nil else {
            throw URLError(.badURL)
        }
        self.init(method: method, url: url)
    }
}

extension URLRequest {
    // A request modifier may remove the scheme, authority or path, which leaves no URL to send to,
    // or supply the authority a URL like `https:///users` lacked. HTTPTypes gives an OPTIONS
    // request for `*` no URL either, and URLSession has no way to send one.
    fileprivate init(sending request: Request) throws(URLError) {
        // HTTPTypesFoundation turns an extended CONNECT for "websocket" into a GET to a ws: or
        // wss: URL, which would send a method other than the one asked for, and a data task can't
        // carry any extended CONNECT's stream; so every one throws rather than being rewritten.
        guard request.httpRequest.extendedConnectProtocol == nil else { throw URLError(.badURL) }
        guard var urlRequest = URLRequest(httpRequest: request.httpRequest) ?? URLRequest(connecting: request.httpRequest) else {
            throw URLError(.badURL)
        }
        urlRequest.httpBody = request.body
        self = urlRequest
    }

    // HTTPTypes gives a CONNECT request no URL, since RFC 9110 sends it to an authority alone,
    // which URLSession can't do: on Apple platforms and Linux it sends any method to the URL's
    // path. So a CONNECT is built as a GET would be, then given its method back, and the server
    // sees CONNECT to the path. Throwing for CONNECT was rejected: a server that answers a CONNECT
    // to a path gets one, and the method's limits are documented on `connect`.
    fileprivate init?(connecting request: HTTPRequest) {
        guard request.method == .connect else { return nil }
        var addressed = request
        addressed.method = .get
        guard var urlRequest = URLRequest(httpRequest: addressed) else { return nil }
        urlRequest.httpMethod = request.method.rawValue
        self = urlRequest
    }
}

extension Response {
    // Only an HTTP response has a status; any other URLResponse (a file: URL's, say) is no answer
    // to an HTTP request. A HEAD response has no content (RFC 9110 §9.3.2), so bytes a transport
    // delivers for one aren't its body.
    fileprivate init(answering request: URLRequest, body: Data, urlResponse: URLResponse) throws(URLError) {
        guard let httpResponse = (urlResponse as? HTTPURLResponse)?.httpResponse else {
            throw URLError(.badServerResponse)
        }
        self.init(body: request.httpMethod == HTTPRequest.Method.head.rawValue ? Data() : body, httpResponse: httpResponse)
    }
}
