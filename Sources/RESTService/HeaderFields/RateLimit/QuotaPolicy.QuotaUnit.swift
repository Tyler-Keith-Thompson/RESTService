extension QuotaPolicy {
    /// What a quota policy counts (draft-ietf-httpapi-ratelimit-headers-12 §2.1.2): requests,
    /// bytes of content, or requests in flight at once.
    ///
    /// The draft sends it as the `qu` parameter, a String whose allowed values are those of the
    /// RateLimit Quota Units registry (§11.3), and defines ``requests``, ``contentBytes`` and
    /// ``concurrentRequests``. A unit the registry may add later is kept by name. Equality compares
    /// names exactly, as the draft says nothing of case.
    public struct QuotaUnit: Hashable, Sendable {
        /// The unit's name, such as `content-bytes`.
        public let name: String

        /// The unit `name`.
        ///
        /// - Parameter name: The unit's name: printable ASCII characters, which a Structured Fields
        ///   String can hold (RFC 9651 §3.3.3).
        /// - Throws: ``MalformedRateLimit`` when `name` holds a control character or a character
        ///   outside ASCII.
        /// - Complexity: O(*n*), where *n* is the length of `name` in UTF-8.
        public init(_ name: String) throws(MalformedRateLimit) {
            guard name.utf8.allSatisfy(\.isStructuredFieldStringCharacter) else { throw MalformedRateLimit() }
            self.init(uncheckedName: name)
        }

        /// A unit whose name the caller has already checked.
        init(uncheckedName name: String) {
            self.name = name
        }

        // §2.1.2 spells the name `requests` and the registry of §11.3 lists `request`; the
        // default the draft states in §2.1, "The default quota unit is "requests"", settles it.
        /// `requests`: the number of requests the server processes, the unit a policy without a
        /// `qu` parameter counts in. Whether a given request consumes a unit is up to the server.
        public static let requests = QuotaUnit(uncheckedName: "requests")
        /// `content-bytes`: the number of bytes of content the server processes.
        public static let contentBytes = QuotaUnit(uncheckedName: "content-bytes")
        /// `concurrent-requests`: the number of requests the server processes at once.
        public static let concurrentRequests = QuotaUnit(uncheckedName: "concurrent-requests")
    }
}
