import Foundation
import NIOCore
import NIOHTTP1
import NIOPosix

extension HTTP1TestServer {
    /// One connection a client made to the server: the request parts it sent, in order, and the
    /// response parts the test writes.
    struct Connection: Sendable {
        /// The connection's channel.
        let channel: any Channel
        let parts: Inbox<HTTPServerRequestPart>
        let outbound: NIOAsyncChannelOutboundWriter<HTTPServerResponsePart>

        /// Waits for the next request part.
        ///
        /// - Throws: ``HTTP1TestServer/Closed`` when the connection closed first.
        func receive() async throws -> HTTPServerRequestPart {
            guard let part = try await parts.next() else { throw Closed() }
            return part
        }

        /// Waits for a request's head, every part of its body and its end.
        ///
        /// - Returns: The request's head and its body, empty for none.
        /// - Throws: ``HTTP1TestServer/Closed`` when the connection closed first, and
        ///   ``UnexpectedPart`` when a part comes out of order.
        func receiveRequest() async throws -> (head: HTTPRequestHead, body: Data) {
            guard case .head(let head) = try await receive() else { throw UnexpectedPart() }
            var body = Data()
            while true {
                switch try await receive() {
                case .body(let buffer): body.append(contentsOf: buffer.readableBytesView)
                case .end: return (head, body)
                case .head: throw UnexpectedPart()
                }
            }
        }

        /// Writes one response part.
        ///
        /// - Parameter part: The part: a head, some of the body, or the end.
        /// - Throws: When the connection is closed.
        func write(_ part: HTTPServerResponsePart) async throws {
            try await outbound.write(part)
        }

        /// Writes a whole response: its head, with a `Content-Length` of the body's size, its
        /// body and its end.
        ///
        /// - Parameters:
        ///   - status: The response's status.
        ///   - headers: Its header fields, besides `Content-Length`.
        ///   - body: Its body.
        /// - Throws: When the connection is closed.
        func respond(status: HTTPResponseStatus = .ok, headers: HTTPHeaders = [:], body: Data = Data()) async throws {
            var headers = headers
            headers.replaceOrAdd(name: "Content-Length", value: "\(body.count)")
            // One write of every part, flushed together: written one by one, the client can have
            // the whole answer after the head, close the connection, and fail the write of the end.
            var parts: [HTTPServerResponsePart] = [.head(HTTPResponseHead(version: .http1_1, status: status, headers: headers))]
            if !body.isEmpty {
                parts.append(.body(.byteBuffer(ByteBuffer(bytes: body))))
            }
            parts.append(.end(nil))
            try await outbound.write(contentsOf: parts)
        }

        /// Writes `bytes` to the connection exactly as given, and flushes them.
        ///
        /// The bytes skip NIO's response encoder and its header validation, which refuse a field
        /// value holding CR, LF or NUL, so a test can answer with a response no
        /// `HTTPServerResponsePart` can carry, as a server that breaks RFC 9110 §5.5 would. Don't
        /// mix this with ``write(_:)`` or ``respond(status:headers:body:)`` on one connection: the
        /// encoder doesn't see these bytes, so it can't frame what follows them.
        ///
        /// - Parameter bytes: The bytes, a whole response or any part of one.
        /// - Throws: When the connection is closed.
        func writeUnencoded(_ bytes: Data) async throws {
            let channel = channel
            // The encoder sits next to the pipeline's head, below the header validator and the
            // async channel's handler, so a write from its context reaches the socket and no
            // handler that would read or refuse it. Removing the encoder would do the same, but
            // for the rest of the connection.
            try await channel.eventLoop.flatSubmit {
                do {
                    let context = try channel.pipeline.syncOperations.context(handlerType: HTTPResponseEncoder.self)
                    return context.writeAndFlush(NIOAny(ByteBuffer(bytes: bytes)))
                } catch {
                    return channel.eventLoop.makeFailedFuture(error)
                }
            }.get()
        }

        /// Closes the connection.
        func close() async throws {
            try await channel.close()
        }
    }

    /// A request part arrived out of order.
    struct UnexpectedPart: Error {}
}
