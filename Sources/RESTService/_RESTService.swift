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

    func get(_ url: URL, requestModifier: @escaping RequestModifier) -> any AsynchronousUnitOfWork<Response> {
        let urlSession = urlSession
        return DeferredTask { try await requestModifier(try HTTPRequest(get: url)) }
            .tryMap { try URLRequest(sending: $0) }
            .flatMap { urlSession.deferredDataTask(for: $0) }
            .tryMap { try Response(body: $0.data, urlResponse: $0.response) }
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
    fileprivate init(get url: URL) throws(URLError) {
        guard url.scheme != nil, URLComponents(url: url, resolvingAgainstBaseURL: true)?.string != nil else {
            throw URLError(.badURL)
        }
        self.init(method: .get, url: url)
    }
}

extension URLRequest {
    // A request modifier may remove the scheme, authority or path, which leaves no URL to send to,
    // or supply the authority a URL like `https:///users` lacked.
    fileprivate init(sending request: HTTPRequest) throws(URLError) {
        guard let urlRequest = URLRequest(httpRequest: request) else { throw URLError(.badURL) }
        self = urlRequest
    }
}

extension Response {
    // Only an HTTP response has a status; any other URLResponse (a file: URL's, say) is no answer
    // to an HTTP request.
    fileprivate init(body: Data, urlResponse: URLResponse) throws(URLError) {
        guard let httpResponse = (urlResponse as? HTTPURLResponse)?.httpResponse else {
            throw URLError(.badServerResponse)
        }
        self.init(body: body, httpResponse: httpResponse)
    }
}
