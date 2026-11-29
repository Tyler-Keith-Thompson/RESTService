import Foundation

extension URLSession {
    /// A session that answers every request from `stubs` and makes no real request.
    ///
    /// Each request takes the first stub that matches it. When more than one stub matches, that
    /// first one is used up, so stubs for the same request answer in order and the last one
    /// answers every request after it. A request no stub matches fails with a
    /// `URLError` of code `resourceUnavailable` whose description names the request.
    /// Each session has its own stubs, so tests with sessions of their own run in parallel.
    ///
    /// - Parameter stubs: The stubs that answer the session's requests, in order.
    /// - Returns: An ephemeral session whose requests go to `stubs`.
    public static func stubbed(_ stubs: NetworkStub...) -> URLSession {
        URLSession(configuration: .stubbed(stubs))
    }
}

extension URLSessionConfiguration {
    fileprivate static func stubbed(_ stubs: [NetworkStub]) -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        configuration.httpAdditionalHeaders = [StubURLProtocol.sessionHeader: StubURLProtocol.register(stubs)]
        return configuration
    }
}
