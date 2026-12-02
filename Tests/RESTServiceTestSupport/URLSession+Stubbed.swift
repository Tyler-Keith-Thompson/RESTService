import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import HTTPTypes

extension URLSession {
    /// A session that answers every request from `stubs` and makes no real request.
    ///
    /// Each request takes the first stub that matches it. When more than one stub matches, that
    /// first one is used up, so stubs for the same request answer in order and the last one
    /// answers every request after it. A stub made with `fail:` fails its request with that
    /// error's code instead of answering, and one made with `respondWithoutHTTP:` answers with a
    /// plain `URLResponse`, which has no status. A request no stub matches fails with a
    /// `URLError` of code `resourceUnavailable` whose description names the request.
    /// Each session has its own stubs, so tests with sessions of their own run in parallel.
    ///
    /// - Parameter stubs: The stubs that answer the session's requests, in order.
    /// - Returns: An ephemeral session whose requests go to `stubs`.
    public static func stubbed(_ stubs: NetworkStub...) -> URLSession {
        stubbed(stubs)
    }

    /// A session that answers every request from `stubs`, an array built at run time, as the
    /// variadic `stubbed(_:)` does.
    ///
    /// - Parameter stubs: The stubs that answer the session's requests, in order.
    /// - Returns: An ephemeral session whose requests go to `stubs`.
    public static func stubbed(_ stubs: [NetworkStub]) -> URLSession {
        stubbed(stubs, delegate: nil)
    }

    /// A session that answers every request from `stubs`, as `stubbed(_:)` does, and whose
    /// delegate is `delegate`.
    ///
    /// - Parameters:
    ///   - stubs: The stubs that answer the session's requests, in order.
    ///   - delegate: The session's delegate.
    /// - Returns: An ephemeral session whose requests go to `stubs`.
    public static func stubbed(_ stubs: [NetworkStub], delegate: (any URLSessionDelegate)?) -> URLSession {
        let protocolClass = StubRegistry.register(stubs)
        let configuration = URLSessionConfiguration.stubbed(by: protocolClass)
        #if canImport(Darwin)
        // The stub needs each redirect's decision, which only the delegate sees.
        let delegate = StubSessionDelegate(passingTo: delegate, protocolClass: ObjectIdentifier(protocolClass))
        #endif
        let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
        StubRegistry.attach(session, to: ObjectIdentifier(protocolClass))
        return session
    }

    /// The requests a session from ``stubbed(_:)`` has received, oldest first, whether a stub
    /// matched them or not; none for any other session.
    ///
    /// A request is recorded when the session starts loading it, so work that hasn't run has
    /// recorded nothing.
    public var receivedRequests: [HTTPRequest] {
        guard let protocolClass = configuration.protocolClasses?.first else { return [] }
        return StubRegistry.receivedRequests(session: ObjectIdentifier(protocolClass))
    }

    /// The bodies of the requests ``receivedRequests`` lists, in the same order; none for a
    /// session that isn't from ``stubbed(_:)``.
    ///
    /// A request sent without a body has an empty one, because URLSession hands a stub nothing
    /// for a `nil` body or an empty one.
    public var receivedBodies: [Data] {
        guard let protocolClass = configuration.protocolClasses?.first else { return [] }
        return StubRegistry.receivedBodies(session: ObjectIdentifier(protocolClass))
    }

    /// The URLRequests behind the requests ``receivedRequests`` lists, in the same order, as
    /// URLSession handed them to the stub; none for a session that isn't from ``stubbed(_:)``.
    ///
    /// They carry what an `HTTPRequest` doesn't, such as `httpShouldHandleCookies`. On Apple
    /// platforms the system's HTTP protocol adds the session's stored cookies, and a stub stands
    /// in for it, so a stub never sees them there; that flag is what decides whether they go.
    public var receivedURLRequests: [URLRequest] {
        guard let protocolClass = configuration.protocolClasses?.first else { return [] }
        return StubRegistry.receivedURLRequests(session: ObjectIdentifier(protocolClass))
    }
}

extension URLSessionConfiguration {
    fileprivate static func stubbed(by protocolClass: URLProtocol.Type) -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [protocolClass]
        return configuration
    }
}
