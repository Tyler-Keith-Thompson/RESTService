import AsyncHTTPClient
import DependencyInjection
import Foundation
import HTTPTypes
import RESTService

extension RESTServiceConfiguration {
    // The transport is resolved from its factory rather than built here, so a test that registers
    // a transport on the factory replaces it, and one that sends without registering stops as
    // unregistered rather than reaching the network. It is resolved on the first request, not
    // here, so a test that mocks the client builds a configuration with nothing registered for
    // the transport. The HTTP client has no default, unlike the URLSession
    // initializer's session: an `HTTPClient` is the caller's to shut down, and with every argument
    // defaulted `RESTServiceConfiguration()` would be ambiguous wherever both transports are
    // imported.
    /// A configuration with `baseURL`, `headerFields` and `userAgent` that sends its requests
    /// over `httpClient`.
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
    /// Requests go through the transport
    /// ``DependencyInjection/Container/RESTServiceAsyncHTTPClientTransport`` resolves for
    /// `httpClient`. It is resolved on the first request, in the container that was current when
    /// the configuration was made, and that one transport serves every later request, from
    /// wherever it is sent. Making the configuration resolves nothing. So inside
    /// `withTestContainer`, a test that sends registers a transport on that factory before the
    /// first request, or opts it into production with `useProduction()` and passes a client that
    /// reaches a server the test runs. A test that registers a mock on `Container.RESTService`
    /// sends nothing through the transport, so it registers none.
    ///
    /// - Parameters:
    ///   - baseURL: The URL relative URLs resolve against; none by default, so a URL without a
    ///     scheme can't be sent.
    ///   - headerFields: The header fields a request to the base URL's origin starts with, or
    ///     every request when there is no base URL; none by default.
    ///   - userAgent: The `User-Agent` every request starts with, unless `headerFields` sets
    ///     one; ``/RESTService/UserAgent/restService`` by default. With `nil` the client adds
    ///     none, and AsyncHTTPClient adds none either.
    ///   - httpClient: The client requests go over. The caller shuts it down, after the last
    ///     request; `HTTPClient.shared` needs no shutdown.
    public init(
        baseURL: URL? = nil,
        headerFields: HTTPFields = [:],
        userAgent: UserAgent? = .restService,
        httpClient: HTTPClient
    ) {
        self.init(baseURL: baseURL, headerFields: headerFields, userAgent: userAgent, transport: ResolvingAsyncHTTPClientTransport(httpClient: httpClient))
    }
}
