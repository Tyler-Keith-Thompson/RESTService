import DependencyInjection
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import HTTPTypes
import RESTService

extension RESTServiceConfiguration {
    // The transport is resolved from its factory rather than built here, so a test that registers
    // a transport on the factory replaces it, and one that sends without registering stops as
    // unregistered rather than reaching the network. It is resolved on the first request, not
    // here, so a test that mocks the client builds a configuration with nothing registered for
    // the transport. Every argument has a default, so `RESTServiceConfiguration()` means this
    // initializer: the core's requires a transport.
    /// A configuration with `baseURL`, `headerFields` and `userAgent` that sends its requests over
    /// `session`.
    ///
    /// ```swift
    /// let configuration = RESTServiceConfiguration(
    ///     baseURL: URL(string: "https://api.example.com/v1/"),
    ///     headerFields: [.accept: "application/json"],
    ///     session: session
    /// )
    /// let client = Container.RESTService(configuration)
    /// ```
    ///
    /// Requests go through the transport
    /// ``DependencyInjection/Container/RESTServiceURLSessionTransport`` resolves for `session`.
    /// It is resolved on the first request, in the container that was current when the
    /// configuration was made, and that one transport serves every later request, from wherever
    /// it is sent. Making the configuration resolves nothing. So inside `withTestContainer`, a
    /// test that sends registers a transport on that factory before the first request, or opts it
    /// into production with `useProduction()` and passes a session whose `URLProtocol` stubs the
    /// network. A test that registers a mock on `Container.RESTService` sends nothing through the
    /// transport, so it registers none.
    ///
    /// - Parameters:
    ///   - baseURL: The URL relative URLs resolve against; none by default, so a URL without a
    ///     scheme can't be sent.
    ///   - headerFields: The header fields a request to the base URL's origin starts with, or
    ///     every request when there is no base URL; none by default.
    ///   - userAgent: The `User-Agent` every request starts with, unless `headerFields` sets
    ///     one; ``/RESTService/UserAgent/restService`` by default. With `nil` the client adds
    ///     none, and the session sends its own.
    ///   - session: The session requests go over; `URLSession.shared` by default.
    public init(
        baseURL: URL? = nil,
        headerFields: HTTPFields = [:],
        userAgent: UserAgent? = .restService,
        session: URLSession = .shared
    ) {
        self.init(baseURL: baseURL, headerFields: headerFields, userAgent: userAgent, transport: ResolvingURLSessionTransport(session: session))
    }
}
