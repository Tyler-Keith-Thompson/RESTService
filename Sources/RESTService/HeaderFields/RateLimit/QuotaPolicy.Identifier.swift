extension QuotaPolicy {
    /// The name of a quota policy (draft-ietf-httpapi-ratelimit-headers-12 §2.1), such as `daily`,
    /// which ties a ``ServiceLimit`` in a `RateLimit` field to the ``QuotaPolicy`` of the same name
    /// in `RateLimit-Policy`.
    ///
    /// The draft compares identifiers "case-insensitively by their character value. The bare item
    /// type is not part of the identifier. For example, daily, DAILY, and "daily" all identify the
    /// same policy." So equality ignores ASCII case, and a parsed identifier keeps only its text,
    /// not whether it was written as a Token or a String.
    public struct Identifier: Hashable, Sendable {
        /// The identifier's text, as it was written.
        public let name: String

        /// The identifier `name`.
        ///
        /// - Parameter name: The identifier: any printable ASCII characters, spaces included, the
        ///   characters a Structured Fields String can hold (RFC 9651 §3.3.3), or none.
        /// - Throws: ``MalformedRateLimit`` when `name` holds a control character or a
        ///   character outside ASCII, which neither a Token nor a String can carry.
        /// - Complexity: O(*n*), where *n* is the length of `name` in UTF-8.
        public init(_ name: String) throws(MalformedRateLimit) {
            guard name.utf8.allSatisfy(\.isStructuredFieldStringCharacter) else { throw MalformedRateLimit() }
            self.init(uncheckedName: name)
        }

        /// An identifier whose name the caller has already checked.
        init(uncheckedName name: String) {
            self.name = name
        }

        public static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.name.asciiLowercased == rhs.name.asciiLowercased
        }

        public func hash(into hasher: inout Hasher) {
            hasher.combine(name.asciiLowercased)
        }
    }
}

extension UInt8 {
    /// Whether the byte may appear in a Structured Fields String, escaped or not: `%x20-7E`
    /// (RFC 9651 §3.3.3).
    var isStructuredFieldStringCharacter: Bool {
        (0x20 ... 0x7E).contains(self)
    }
}
