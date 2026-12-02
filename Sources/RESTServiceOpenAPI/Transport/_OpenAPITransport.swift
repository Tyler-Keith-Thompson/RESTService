import Foundation
import OpenAPIRuntime
// Container and the HTTP types come through RESTService's re-exports, so this module depends on
// RESTService and OpenAPIRuntime alone.
import RESTService

// The only ClientTransport this module has, and the only seam it adds to a generated client:
// there is no ClientMiddleware, now or later. Behavior a middleware would add (retries, waiting
// out a rate limit, a fresh token) composes onto the call as an operator on its unit of work.
//
// It sends each request as a streamed request of the RESTService client the configuration
// builds, rather than calling the configuration's transport itself, so the rules the client
// already keeps hold for generated clients without a second copy: the default header fields go
// only to the base URL's origin and never with a TRACE, the checks RFC 9110 sets for every
// transport, a 4xx or 5xx thrown with its body's first 1 MiB, a transport failure stated with its
// request, and the client's logging.
// The leading underscore keeps the conformer out of autocomplete, so callers reach for
// `RESTServiceConfiguration.openAPITransport`.
/// A swift-openapi-generator client's transport that sends through a ``RESTService`` client
/// built with its configuration.
struct _OpenAPITransport: ClientTransport {
    /// The configuration the client that sends each request is built with.
    let configuration: RESTServiceConfiguration

    func send(
        _ request: HTTPRequest,
        body: HTTPBody?,
        baseURL: URL,
        operationID: String
    ) async throws -> (HTTPResponse, HTTPBody?) {
        // Resolved here, where it is used, rather than when the transport is made: a generated
        // client is often kept for the app's life, and the client resolved now logs to the logger
        // registered in the container this call runs in.
        let client = Container.RESTService(configuration)
        let generatedFields = request.headerFields
        let streamed = try await client.streamRequest(
            try request.url(appendedTo: baseURL),
            method: request.method,
            body: body,
            requestModifier: { $0.replacingFields(with: generatedFields) },
            consumingResponse: { $0 }
        )
        .execute()
        return (streamed.response, streamed.body)
    }
}

extension HTTPRequest {
    // OpenAPI 3.1 §4.8.8 (Paths Object): "The path is appended (no relative URL resolution) to
    // the expanded URL from the Server Object's url field in order to construct the full URL." So
    // the path joins the server URL's path, as Apple's URLSession transport joins them, rather
    // than resolving as a relative reference, which would drop the server URL's path. A server
    // URL that ends in a slash doesn't double it, as every path starts with one. The path's query
    // replaces the server URL's. A relative server URL stays relative, so the client resolves it
    // against the configuration's base URL as it resolves any relative URL.
    // The request's path is split at its first `?` rather than read as a URL reference: a path
    // parameter rendered empty makes a path such as `//b`, which a URL reference reads as an
    // authority (RFC 3986 §4.2), losing the path.
    /// The URL this request's path and query name under `serverURL`.
    ///
    /// - Throws: ``RESTService/RESTServiceError/invalidRequest`` when the server URL isn't one
    ///   Foundation reads, or the path or query holds a character a URL can't (RFC 3986 §3.3,
    ///   §3.4).
    fileprivate func url(appendedTo serverURL: URL) throws(RESTServiceError) -> URL {
        let target = path ?? ""
        let questionMark = target.firstIndex(of: "?")
        let requestedPath = String(target[..<(questionMark ?? target.endIndex)])
        let requestedQuery = questionMark.map { String(target[target.index(after: $0)...]) }
        guard var components = URLComponents(url: serverURL, resolvingAgainstBaseURL: false),
              requestedPath.isPercentEncodedPath,
              requestedQuery?.isPercentEncodedQuery ?? true else { throw .invalidRequest }
        let serverPath = components.percentEncodedPath
        components.percentEncodedPath = (serverPath.hasSuffix("/") ? String(serverPath.dropLast()) : serverPath)
            + requestedPath
        components.percentEncodedQuery = requestedQuery
        guard let url = components.url else { throw .invalidRequest }
        return url
    }

    // The generated request's fields replace the configuration's defaults of the same name, as a
    // field a request modifier sets does, and every other default stays. Merging the two lists
    // was rejected: a default `Accept` beside the operation's own would ask for two media types.
    /// This request with every field named in `fields` replaced by the fields of that name there.
    fileprivate func replacingFields(with fields: HTTPFields) -> HTTPRequest {
        var request = self
        var replaced = Set<HTTPField.Name>()
        for field in fields where replaced.insert(field.name).inserted {
            request.headerFields[fields: field.name] = fields[fields: field.name]
        }
        return request
    }
}

// URLComponents' percent-encoded setters trap on text they can't take, so each part is checked
// first by URLComponents reading it under a fixed origin, where no path is read as an authority
// and the same RFC 3986 character rules apply.
extension String {
    /// Whether this text is a path URLComponents takes as percent-encoded, as written.
    fileprivate var isPercentEncodedPath: Bool {
        URLComponents(string: "https://example.com/" + self)?.percentEncodedPath == "/" + self
    }

    /// Whether this text is a query URLComponents takes as percent-encoded, as written.
    fileprivate var isPercentEncodedQuery: Bool {
        URLComponents(string: "https://example.com/?" + self)?.percentEncodedQuery == self
    }
}
