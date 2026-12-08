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
        // Whether a `name*` attribute's value was sent as a quoted-string, which RFC 8187 §3.2.2
        // doesn't allow for an ext-value ("the quoted-string notation is not allowed"), so it is
        // never decoded. RFC 8288 Appendix B.3 unquotes every value before decoding, but it is
        // non-normative, and RFC 8187 is. Kept so the attribute is sent back quoted, as it came,
        // and so it differs from the same text sent as a token, which decodes. Internal: a caller
        // reads the outcome through ``WebLink/subscript(targetAttribute:)``.
        let isQuotedExtendedValue: Bool

        /// An attribute whose name and value the caller has already checked.
        init(uncheckedName name: String, value: String, isQuoted: Bool = false) {
            self.name = name
            self.value = value
            // An empty value is sent as `""`, being no token, and never decodes either way, so it
            // isn't told apart by how it came.
            isQuotedExtendedValue = isQuoted && name.hasSuffix("*") && !value.isEmpty
        }

        public static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.name.asciiLowercased == rhs.name.asciiLowercased && lhs.value.utf8.elementsEqual(rhs.value.utf8)
                && lhs.isQuotedExtendedValue == rhs.isQuotedExtendedValue
        }

        public func hash(into hasher: inout Hasher) {
            hasher.combine(name.asciiLowercased)
            hasher.combine(value.utf8.count)
            for byte in value.utf8 { hasher.combine(byte) }
            hasher.combine(isQuotedExtendedValue)
        }
    }
}

extension WebLink.TargetAttribute {
    /// The attribute as it is sent: `name=value`, with the value of `title` always quoted, as
    /// RFC 8288 §3 notes senders do for interoperability, and any other value quoted only when it
    /// is not a token. A `name*` value that came as a quoted-string goes back as one.
    var fieldValue: String {
        "\(name)=\(name.asciiLowercased == "title" || isQuotedExtendedValue ? value.quotedString : value.tokenOrQuotedString)"
    }
}
