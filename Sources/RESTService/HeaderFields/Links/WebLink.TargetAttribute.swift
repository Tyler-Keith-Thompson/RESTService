extension WebLink {
    /// A target attribute (RFC 8288 §2.2, §3.4): a link-param other than `rel` and `anchor`,
    /// describing the link or its target, such as `type="text/html"` or `hreflang=de`.
    ///
    /// The ones RFC 8288 §3.4.1 defines are `hreflang`, `media`, `title`, `title*` and `type`;
    /// any other, the deprecated `rev` included, is an extension attribute (§3.4.2). Names compare
    /// case-insensitively, as §2.2 requires, and values exactly.
    public struct TargetAttribute: Hashable, Sendable {
        /// The attribute's name, a token, as it was written.
        public let name: String
        /// The attribute's value, without the quotes and backslashes a quoted-string sends it
        /// with (RFC 9110 §5.6.4), and with an `ext-value` (RFC 8187 §3.2) left encoded. A
        /// parameter written with no value, such as `; crossorigin`, has the empty string, as
        /// RFC 8288 Appendix B.3 reads one.
        public let value: String

        /// An attribute whose name and value the caller has already checked.
        init(uncheckedName name: String, value: String) {
            self.name = name
            self.value = value
        }

        public static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.name.asciiLowercased == rhs.name.asciiLowercased && lhs.value.utf8.elementsEqual(rhs.value.utf8)
        }

        public func hash(into hasher: inout Hasher) {
            hasher.combine(name.asciiLowercased)
            hasher.combine(value.utf8.count)
            for byte in value.utf8 { hasher.combine(byte) }
        }
    }
}

extension WebLink.TargetAttribute {
    /// The attribute as it is sent: `name=value`, with the value of `title` always quoted, as
    /// RFC 8288 §3 notes senders do for interoperability, and any other value quoted only when it
    /// is not a token.
    var fieldValue: String {
        "\(name)=\(name.asciiLowercased == "title" ? value.quotedString : value.tokenOrQuotedString)"
    }
}
