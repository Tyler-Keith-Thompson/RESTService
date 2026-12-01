import Afluent
import AsyncHTTPClient
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation
import HTTPTypes
import NIOCore
import NIOHTTP1
import NIOPosix
import OpenAPIRuntime
import RESTService

// The leading underscore keeps the conformer out of autocomplete, so callers reach for the
// protocol and resolve it from `Container.RESTServiceAsyncHTTPClientTransport`.
/// The transport that sends requests over an AsyncHTTPClient `HTTPClient`.
struct _AsyncHTTPClientTransport: RESTServiceTransport {
    /// The client requests go over.
    let client: HTTPClient

    /// A transport sending requests over `client`.
    init(client: HTTPClient) {
        self.client = client
    }

    // The deadline is the distant future, so the exchange is bounded by what the caller's client
    // is configured with (its connect, read and write timeouts) and by whoever runs the work: the
    // client's `timeout` operator cancels the task, which cancels the request. A deadline of the
    // transport's own was rejected: every caller would have to agree on one, where the client's
    // configuration is already where AsyncHTTPClient's users set theirs.
    func send(_ request: HTTPRequest, body: Data?) async throws -> RESTServiceResponse {
        let clientRequest = try HTTPClientRequest(sending: request, body: body)
        // HTTPClientRequest(sending:) builds the request from this same URL and throws when there
        // is none, so this never throws; it is checked rather than unwrapped so a bridge that
        // changes can't trap.
        guard let sentURL = request.url else { throw RESTServiceError.invalidRequest }
        do {
            let response = try await client.execute(clientRequest, deadline: .distantFuture)
            // The body is read in full here: the client's answer is a value, and AsyncHTTPClient
            // holds the connection until its body is consumed.
            let data = try await response.body.collect(upTo: .max)
            return RESTServiceResponse(
                data: Data(data.readableBytesView),
                response: try HTTPResponse(response),
                // The URL of the last request AsyncHTTPClient sent, the one a redirect ended at;
                // AsyncHTTPClient's own history always holds it, and the URL the request was
                // sent to stands in should a later AsyncHTTPClient leave it out.
                url: response.url ?? sentURL
            )
        } catch {
            throw error.failure
        }
    }

    // AsyncHTTPClient streams both bodies itself: it reads the request's body as it writes it, and
    // returns from `execute` once the response's head arrives, with a body that arrives as it is
    // read. Dropping that body, or cancelling the task reading it, cancels the request, which
    // closes the connection. A redirect that would send a streamed body again isn't followed:
    // AsyncHTTPClient answers with the redirect when the body can't be sent twice.
    func stream(_ request: HTTPRequest, body: HTTPBody?) async throws -> RESTServiceStreamedResponse {
        let clientRequest = try HTTPClientRequest(sending: request, streaming: body)
        guard let sentURL = request.url else { throw RESTServiceError.invalidRequest }
        do {
            let response = try await client.execute(clientRequest, deadline: .distantFuture)
            let httpResponse = try HTTPResponse(response)
            // AsyncHTTPClient hands the body on as it was sent, encoded or not.
            let length = httpResponse.announcedBodyLength(answering: request.method, decodingContent: false)
            let received = response.body
                .map { ArraySlice($0.readableBytesView) }
                .mapError { $0.failure }
            return RESTServiceStreamedResponse(
                response: httpResponse,
                body: HTTPBody(received, length: length, iterationBehavior: .single),
                url: response.url ?? sentURL
            )
        } catch {
            throw error.failure
        }
    }
}

extension HTTPClientRequest {
    // AsyncHTTPClient takes a URL string, so a request that has none can't be sent, and nor can
    // one AsyncHTTPClient would refuse before connecting. Each is refused here, so it throws
    // `invalidRequest` whatever AsyncHTTPClient's error for it.
    fileprivate init(sending request: HTTPRequest, body: Data?) throws(RESTServiceError) {
        // RFC 9110 §9.3.6 gives CONNECT a request-target "consisting of only the host and port
        // number of the tunnel destination", and RFC 9112 §3.2.3 says a client "MUST send only the
        // host and port". AsyncHTTPClient sends every method to a URL's path and has no tunnel
        // to hand back. So every CONNECT throws. The client refuses one before it reaches a
        // transport; this transport refuses one too, as anyone may call it directly.
        guard request.method != .connect else { throw .invalidRequest }
        // An empty authority (`https:///users`) names no host, nor a socket for http+unix.
        guard request.authority?.isEmpty != true else { throw .invalidRequest }
        // HTTPTypes gives a request with no scheme, authority or path no URL, nor an OPTIONS
        // request for `*`, which a URL can't carry.
        guard let url = request.url else { throw .invalidRequest }
        guard let scheme = request.scheme, Self.schemes.contains(scheme.lowercased()) else { throw .invalidRequest }
        // HTTPTypes lets a lenient value keep control characters other than CR, LF and NUL,
        // which AsyncHTTPClient refuses (RFC 9110 §5.5) with an error that carries the values.
        guard request.headerFields.allSatisfy(\.isSendable) else { throw .invalidRequest }
        self.init(url: url.absoluteString)
        method = HTTPMethod(rawValue: request.method.rawValue)
        headers = HTTPHeaders(request.headerFields.map { ($0.name.rawName, $0.value) })
        // An empty body is sent as no body, as a nil one is, so the two can't differ on the wire.
        if let body, !body.isEmpty {
            self.body = .bytes(ByteBuffer(bytes: body))
        }
    }

    // A body known to be empty is no content, sent as no body, as an empty Data body is.
    fileprivate init(sending request: HTTPRequest, streaming body: HTTPBody?) throws(RESTServiceError) {
        try self.init(sending: request, body: nil)
        guard let body, body.length != .known(0) else { return }
        let length: Body.Length = switch body.length {
        case .known(let length): .known(length)
        case .unknown: .unknown
        }
        // The body's own error is marked, so it reaches the caller unchanged rather than as the
        // transport failure AsyncHTTPClient's error would be read as.
        self.body = .stream(body.map { ByteBuffer(bytes: $0) }.mapError { RequestBodyFailure(underlying: $0) }, length: length)
    }

    // The schemes AsyncHTTPClient sends to a host or a Unix domain socket named by the authority.
    // Its `unix` scheme names the socket in the path, which an HTTPRequest's path can't be.
    private static let schemes: Set<String> = ["http", "https", "http+unix", "https+unix"]
}

extension HTTPField {
    // AsyncHTTPClient's check of a field value: no ASCII control character but HTAB.
    fileprivate var isSendable: Bool {
        value.utf8.allSatisfy { $0 == UInt8(ascii: "\t") || ($0 >= 0x20 && $0 != 0x7F) }
    }
}

extension HTTPResponse {
    // NIO's parser accepts only a three-digit status and token field names, so neither check
    // fails for an answer it parsed; each throws rather than traps, should one ever get through.
    fileprivate init(_ response: HTTPClientResponse) throws(TransportFailure) {
        let code = Int(response.status.code)
        guard (0 ... 999).contains(code) else { throw .other }
        var fields = HTTPFields()
        for (name, value) in response.headers {
            guard let fieldName = HTTPField.Name(name) else { throw .other }
            fields.append(HTTPField(name: fieldName, value: value))
        }
        self.init(status: Status(code: code, reasonPhrase: response.status.reasonPhrase), headerFields: fields)
    }
}

extension Error {
    // What a caller acts on is whether the request may have reached the server, which decides
    // whether it can be sent again (RFC 9110 §9.2.2). So `notSent` is only a failure that leaves
    // no doubt: AsyncHTTPClient writes a request only to a connection it has finished making
    // (TCP or the Unix domain socket, then the proxy's CONNECT and TLS handshakes), so a failure
    // to make one means no byte of the request left. Once a request is on a connection, a lost
    // connection or a timeout may follow its arrival, and the rest can't say.
    //
    // When the task sending the request was cancelled, the caller gets the CancellationError
    // cancellation means everywhere else, which Afluent's `retry` never retries, whatever
    // AsyncHTTPClient failed with as it stopped: `cancelled`, or the error of a connection it
    // was still making.
    fileprivate var failure: any Error {
        if Task.isCancelled { return CancellationError() }
        return switch self {
        // RESTService has an HTTPClientError of its own, the 4xx answer.
        case let error as AsyncHTTPClient.HTTPClientError: error.failure
        case is CancellationError, is RESTServiceError, is TransportFailure: self
        // The request's body threw while AsyncHTTPClient read it, which isn't the connection's
        // doing.
        case let error as RequestBodyFailure: error.underlying
        // A host's name didn't resolve, or every address it resolved to refused the connection.
        case is NIOConnectionError: TransportFailure.notSent
        case let error as ChannelError: error.failure
        case let error as IOError: error.errnoCode.failure
        // The connection ended before the response its framing promised did: a body shorter
        // than its Content-Length, or a chunked body with no last chunk.
        case let error as HTTPParserError where error == .invalidEOFState: TransportFailure.connectionLost
        #if canImport(Network)
        // Network.framework's POSIX errors, when the client runs on NIOTransportServices.
        case let error as HTTPClient.NWPOSIXError: error.errorCode.rawValue.failure
        #endif
        default: TransportFailure.other
        }
    }
}

extension AsyncHTTPClient.HTTPClientError {
    fileprivate var failure: any Error {
        switch self {
        // Refused before any connection was asked for.
        case .invalidURL, .emptyHost, .emptyScheme, .missingSocketPath, .traceRequestWithBody:
            RESTServiceError.invalidRequest
        // No connection was made, or none was handed to the request: the client was shut down,
        // connecting or a handshake before the request (TLS, SOCKS, a proxy's CONNECT) timed out
        // or failed, or no connection came free in time.
        case .alreadyShutdown, .connectTimeout, .getConnectionFromPoolTimeout, .tlsHandshakeTimeout,
             .socksHandshakeTimeout, .httpProxyHandshakeTimeout, .proxyAuthenticationRequired, .invalidProxyResponse:
            TransportFailure.notSent
        case .readTimeout, .writeTimeout, .deadlineExceeded:
            TransportFailure.timedOut
        case .remoteConnectionClosed:
            TransportFailure.connectionLost
        // `cancelled` the task didn't ask for (the client was shut down while the request was
        // out), a redirect limit or cycle, a response AsyncHTTPClient couldn't read, and the rest.
        default:
            TransportFailure.other
        }
    }
}

extension ChannelError {
    fileprivate var failure: TransportFailure {
        switch self {
        case .connectTimeout: .notSent
        case .ioOnClosedChannel, .alreadyClosed, .outputClosed, .inputClosed, .eof: .connectionLost
        default: .other
        }
    }
}

extension CInt {
    // A POSIX error from a socket. Only those a connect alone reports count as never sent: no
    // socket file, or none listening at the address. A reset or a broken pipe means the peer
    // closed a connection the request may have been written to.
    fileprivate var failure: TransportFailure {
        switch self {
        case ENOENT, ECONNREFUSED: .notSent
        case ETIMEDOUT: .timedOut
        case ECONNRESET, ECONNABORTED, EPIPE, ENOTCONN: .connectionLost
        default: .other
        }
    }
}

/// An error a streamed request's body threw while AsyncHTTPClient read it.
private struct RequestBodyFailure: Error {
    /// The error the body threw.
    let underlying: any Error
}
