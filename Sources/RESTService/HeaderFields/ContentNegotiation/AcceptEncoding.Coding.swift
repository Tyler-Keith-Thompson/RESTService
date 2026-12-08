internal import Parsing

extension AcceptEncoding {
    /// What an `Accept-Encoding` preference is for (RFC 9110 §12.5.3): a content coding, `identity`
    /// for no encoding, or `*` for any content coding the field doesn't list.
    ///
    /// RFC 9110 §12.5.3 defines it:
    ///
    /// > `codings = content-coding / "identity" / "*"`
    /// >
    /// > An "identity" token is used as a synonym for "no encoding" in order to communicate when no
    /// > encoding is preferred.
    ///
    /// A content coding compares as ``ContentCoding`` does: ignoring ASCII case, with `x-gzip`
    /// equal to ``ContentCoding/gzip`` and `x-compress` to ``ContentCoding/compress``. Since
    /// `identity` and `*` are tokens too, a ``contentCoding(_:)`` named `identity` in any case
    /// equals ``identity``, and one named `*` equals ``any``: each is sent as `identity` or `*`
    /// and read back as that case.
    public enum Coding: Hashable, Sendable {
        /// A content coding (RFC 9110 §8.4.1), such as ``ContentCoding/gzip``.
        case contentCoding(ContentCoding)
        /// `identity`: no encoding (RFC 9110 §12.5.3).
        case identity
        /// `*`: any content coding the field doesn't list (RFC 9110 §12.5.3).
        case any

        public static func == (lhs: Self, rhs: Self) -> Bool {
            switch (lhs.reserved, rhs.reserved) {
            case let (.contentCoding(left), .contentCoding(right)): left == right
            case (.identity, .identity), (.any, .any): true
            default: false
            }
        }

        public func hash(into hasher: inout Hasher) {
            switch reserved {
            case let .contentCoding(coding):
                hasher.combine(0)
                hasher.combine(coding)
            case .identity: hasher.combine(1)
            case .any: hasher.combine(2)
            }
        }

        /// The coding as it is sent: `identity`, `*`, or the content coding's name as it was
        /// written. A content coding named `identity` in any case is sent as `identity`, so a
        /// coding sends the same text after a round trip.
        var fieldValue: String {
            switch reserved {
            case let .contentCoding(coding): coding.name
            case .identity: "identity"
            case .any: "*"
            }
        }
    }
}

extension AcceptEncoding.Coding {
    /// Reads `codings = content-coding / "identity" / "*"` (RFC 9110 §12.5.3).
    static func parser() -> some Parser<Substring.UTF8View, AcceptEncoding.Coding> {
        // content-coding = token (§8.4.1). `identity` is a token and `*` a tchar, so every
        // alternative is a token: read the whole token once, then name it. Reading `*` alone
        // would refuse a content coding such as `*x`, which the token alternative allows, and
        // trying the alternatives in turn would read each element more than once.
        Token().map { (name: String) in
            AcceptEncoding.Coding.contentCoding(ContentCoding(uncheckedName: name)).reserved
        }
    }

    /// The coding with a content coding named `identity` (in any case, as RFC 5234 §2.3 reads the
    /// literal) or `*` read as the case RFC 9110 §12.5.3 reserves the name for.
    fileprivate var reserved: Self {
        guard case let .contentCoding(coding) = self else { return self }
        switch coding.name.asciiLowercased {
        case "identity": return .identity
        case "*": return .any
        default: return self
        }
    }
}
