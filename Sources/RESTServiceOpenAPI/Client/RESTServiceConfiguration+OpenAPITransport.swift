// Re-exported as the transport modules re-export it, so `import RESTServiceOpenAPI` brings the
// configuration, the errors and the operators a generated client's calls use.
@_exported import RESTService
import OpenAPIRuntime

// A property on the configuration rather than a factory on Container: the transport holds nothing
// but the configuration, and the seam a test replaces is the configuration's own transport (a
// `MockRESTServiceTransport`), or the client the adapter resolves from `Container.RESTService`.
extension RESTServiceConfiguration {
    /// A transport for a client swift-openapi-generator generates, sending each request through a
    /// ``/RESTService/RESTService`` client built with this configuration.
    ///
    /// Pass it as the generated client's `transport`, with the server URL it sends to, and call
    /// the client inside ``Afluent/DeferredTask/init(_:operation:)``:
    ///
    /// ```swift
    /// let api = Client(serverURL: try Servers.Server1.url(), transport: configuration.openAPITransport)
    /// let user = try await DeferredTask(api) { try await $0.getUser(path: .init(id: 42)) }
    ///     .execute()
    /// ```
    ///
    /// Each request goes out as a streamed request of the client `Container.RESTService` resolves
    /// for this configuration, in the container current when the generated client sends it. So
    /// it starts with the configuration's
    /// header fields, under the same rules as any request of the client, with the operation's own
    /// fields replacing defaults of the same name, and goes through the configuration's
    /// transport. Its URL is the operation's path appended to the server URL, as OpenAPI 3.1
    /// §4.8.8 has a path appended to the server's URL rather than resolved against it; a server
    /// URL ending in a slash doesn't double it. A relative server URL is resolved against the
    /// configuration's base URL.
    ///
    /// A 4xx throws ``/RESTService/HTTPClientError`` and a 5xx ``/RESTService/HTTPServerError``,
    /// as the client's requests do, even for a status the document describes, so the generated
    /// client sees only 1xx, 2xx and 3xx responses. The response's body streams as it arrives.
    /// The generated client wraps what the transport throws in its `ClientError`;
    /// ``Afluent/DeferredTask/init(_:operation:)`` unwraps it.
    ///
    /// There is no middleware: the generated client's `middlewares` stay empty, and retries,
    /// waits and other behavior compose onto the call's unit of work as operators.
    public var openAPITransport: some ClientTransport {
        _OpenAPITransport(configuration: self)
    }
}
