import AsyncHTTPClient
import DependencyInjection
import Foundation
import HTTPTypes
import RESTService

extension RESTServiceConfiguration {
    // The transport is resolved from its factory rather than built here, so a test that registers
    // a transport on the factory replaces it, and one that forgets stops as unregistered rather
    // than reaching the network. The HTTP client has no default, unlike the URLSession
    // initializer's session: an `HTTPClient` is the caller's to shut down, and with every argument
    // defaulted `RESTServiceConfiguration()` would be ambiguous wherever both transports are
    // imported.
    /// A configuration with `baseURL` and `headerFields` that sends its requests over
    /// `httpClient`.
    ///
    /// ```swift
    /// let configuration = RESTServiceConfiguration(
    ///     baseURL: URL(string: "https://api.example.com/v1/"),
    ///     headerFields: [.accept: "application/json"],
    ///     httpClient: .shared
    /// )
    /// let client = Container.RESTService(configuration)
    /// ```
    ///
    /// The transport is the one ``DependencyInjection/Container/RESTServiceAsyncHTTPClientTransport``
    /// resolves for `httpClient`, resolved when the configuration is made. So inside
    /// `withTestContainer`, a test registers a transport on that factory, or opts it into
    /// production with `useProduction()` and passes a client that reaches a server the test runs.
    /// A test that registers a mock on `Container.RESTService` still registers a transport,
    /// because making the configuration resolves one.
    ///
    /// Make the configuration where the client is resolved: in an initializer, a computed
    /// property or the injection's argument. A stored `static let` resolves the transport once,
    /// in whichever container reads it first.
    ///
    /// - Parameters:
    ///   - baseURL: The URL relative URLs resolve against; none by default, so a URL without a
    ///     scheme can't be sent.
    ///   - headerFields: The header fields a request to the base URL's origin starts with, or
    ///     every request when there is no base URL; none by default.
    ///   - httpClient: The client requests go over. The caller shuts it down, after the last
    ///     request; `HTTPClient.shared` needs no shutdown.
    public init(
        baseURL: URL? = nil,
        headerFields: HTTPFields = [:],
        httpClient: HTTPClient
    ) {
        self.init(baseURL: baseURL, headerFields: headerFields, transport: Container.RESTServiceAsyncHTTPClientTransport(httpClient))
    }
}
