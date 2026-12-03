extension UserAgent {
    // No version: neither Bazel nor SwiftPM gives the library its release number at compile time,
    // and a hand-kept one would drift from the tag. RFC 9110 §10.1.5 also asks a user agent not to
    // generate "needlessly fine-grained detail", and the name alone tells a server which client
    // sent the request. A caller that wants a version, its app's product or a comment sets its own.
    /// The `User-Agent` a client sends by default: the product `RESTService`, with no version.
    ///
    /// ```swift
    /// request.headerFields.setValue(UserAgent.restService)
    /// // User-Agent: RESTService
    /// ```
    public static let restService = UserAgent(product: Product(uncheckedName: "RESTService", version: nil))

    // A value of one product, which needs no check: only a comment in the rest can be malformed.
    private init(product: Product) {
        self.product = product
        self.rest = []
    }
}
