// Modeled on swift-nio's NIOHTTP1TestServer, over NIOAsyncChannel rather than blocking queues: the
// test takes each connection, reads each request part and writes each response part itself, so
// nothing is answered until the test says so, and it can drop the connection at any point.
//
// It listens on a Unix domain socket rather than a TCP port: no port to pick or collide on, and
// nothing reachable from outside the process. AsyncHTTPClient reaches it through an `http+unix`
// URL, which names the socket in the authority (`URL(httpURLWithSocketPath:uri:)`).

import AsyncHTTPClient
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation
import NIOCore
import NIOHTTP1
import NIOPosix

/// An HTTP/1.1 server on a Unix domain socket, in the test's own process, whose test reads every
/// request part and writes every response part.
struct HTTP1TestServer: Sendable {
    /// The event loops the server runs on, which a test's `HTTPClient` can share.
    let eventLoopGroup: MultiThreadedEventLoopGroup
    /// The path of the socket the server listens on.
    let socketPath: String
    private let connections: Inbox<Connection>

    /// The `http+unix` URL that reaches this server with `target`, the path and query the
    /// request is sent to.
    ///
    /// - Parameter target: The request's path and query, such as `/users?page=2`.
    /// - Returns: The URL, or `nil` for a target a URL can't hold.
    func url(_ target: String) -> URL? {
        URL(httpURLWithSocketPath: socketPath, uri: target)
    }

    /// Waits for the next connection a client makes.
    ///
    /// - Throws: ``Closed`` when the server stopped first.
    func accept() async throws -> Connection {
        guard let connection = try await connections.next() else { throw Closed() }
        return connection
    }

    /// Runs `body` with a server listening on a socket in a directory of its own under `/tmp`,
    /// then stops the server, closes its connections, shuts its event loops down and removes the
    /// directory, whether `body` returns or throws.
    ///
    /// - Parameter body: The test, given the server.
    /// - Returns: What `body` returns.
    /// - Throws: What `body` throws, or why the server couldn't start or stop.
    static func withServer<Result: Sendable>(_ body: (HTTP1TestServer) async throws -> Result) async throws -> Result {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(atPath: directory) }
        let socketPath = "\(directory)/http.sock"
        // Throws when the path is longer than `sun_path` holds: 104 bytes on Darwin, 108 on
        // Linux. A directory directly under /tmp keeps it far shorter than either, where the
        // test's own temporary directory under Bazel or Xcode may not.
        _ = try SocketAddress(unixDomainSocketPath: socketPath)
        return try await MultiThreadedEventLoopGroup.withEventLoopGroup(numberOfThreads: 1) { eventLoopGroup in
            try await serving(on: socketPath, eventLoopGroup: eventLoopGroup, body)
        }
    }

    private static func serving<Result: Sendable>(
        on socketPath: String,
        eventLoopGroup: MultiThreadedEventLoopGroup,
        _ body: (HTTP1TestServer) async throws -> Result
    ) async throws -> Result {
        let listener = try await ServerBootstrap(group: eventLoopGroup)
            .bind(unixDomainSocketPath: socketPath) { channel in
                channel.eventLoop.makeCompletedFuture {
                    // No pipelining assistance or error handling: the test sees each part as the
                    // client sent it and writes each part of the answer, a malformed one included.
                    try channel.pipeline.syncOperations.configureHTTPServerPipeline(withPipeliningAssistance: false, withErrorHandling: false)
                    return try NIOAsyncChannel<HTTPServerRequestPart, HTTPServerResponsePart>(wrappingChannelSynchronously: channel)
                }
            }
        let (accepted, acceptor) = AsyncThrowingStream.makeStream(of: Connection.self)
        let server = HTTP1TestServer(eventLoopGroup: eventLoopGroup, socketPath: socketPath, connections: Inbox(accepted))
        return try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
                defer { acceptor.finish() }
                try await listener.executeThenClose { inbound in
                    try await withThrowingDiscardingTaskGroup { connections in
                        for try await channel in inbound {
                            connections.addTask { try? await serve(channel, to: acceptor) }
                        }
                    }
                }
            }
            // Cancelling the listener ends its loop and every connection's, which closes them.
            defer { group.cancelAll() }
            return try await body(server)
        }
    }

    // Hands the connection to the test, then forwards each request part to it until the client's
    // side ends or the server stops; the connection closes when this returns.
    private static func serve(
        _ channel: NIOAsyncChannel<HTTPServerRequestPart, HTTPServerResponsePart>,
        to acceptor: AsyncThrowingStream<Connection, any Error>.Continuation
    ) async throws {
        try await channel.executeThenClose { inbound, outbound in
            let (parts, receiver) = AsyncThrowingStream.makeStream(of: HTTPServerRequestPart.self)
            acceptor.yield(Connection(channel: channel.channel, parts: Inbox(parts), outbound: outbound))
            do {
                for try await part in inbound {
                    receiver.yield(part)
                }
                receiver.finish()
            } catch let error as IOError where error.errnoCode == ECONNRESET {
                // A client that closes its end with response bytes still unread sends a reset
                // rather than a FIN, as Linux does, so the read fails rather than ends. Either way
                // the client ended the connection, which a test waiting for a part sees as Closed.
                receiver.finish()
            } catch {
                receiver.finish(throwing: error)
            }
        }
    }

    // mkdtemp, under /tmp, never the current directory, which the process shares.
    private static func temporaryDirectory() throws -> String {
        var template = Array("/tmp/restservice.XXXXXX".utf8CString)
        let made = template.withUnsafeMutableBufferPointer { $0.baseAddress.flatMap { mkdtemp($0) } }
        guard let made else { throw IOError(errnoCode: errno, reason: "mkdtemp") }
        return String(cString: made)
    }

    /// The server stopped, or the connection closed, before the part a test waited for.
    struct Closed: Error, Equatable {}
}
