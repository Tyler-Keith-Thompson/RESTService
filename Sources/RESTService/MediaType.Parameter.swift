extension MediaType {
    /// A media type's parameter (RFC 9110 §5.6.6): a name and its value, such as `charset=utf-8`.
    ///
    /// Equality follows RFC 9110: names compare case-insensitively (§5.6.6), and so does the value
    /// of a `charset` parameter (§8.3.2). Every other value compares exactly, as only a
    /// parameter's definition can say its values are case-insensitive (§8.3.1).
    public struct Parameter: Hashable, Sendable {
        /// The parameter's name, a token, as it was written.
        public let name: String
        /// The parameter's value, without the quotes and backslashes a quoted-string sends it
        /// with (RFC 9110 §5.6.4).
        public let value: String

        /// A parameter named `name` with `value`.
        ///
        /// Any value can be sent: one that is not a token is quoted when the media type is
        /// serialized, its `"` and `\` escaped.
        ///
        /// - Parameters:
        ///   - name: The name, a token (RFC 9110 §5.6.2).
        ///   - value: The value. It may be empty, and may hold any character but the controls a
        ///     quoted-string can't carry: everything below a space except a horizontal tab, and
        ///     DEL (RFC 9110 §5.6.4).
        /// - Throws: ``MalformedMediaType`` when `name` is not a token or `value` holds a control
        ///   character a quoted-string can't carry.
        /// - Complexity: O(*n*), where *n* is the length of `name` and `value` in UTF-8.
        public init(name: String, value: String) throws(MalformedMediaType) {
            guard name.utf8.isToken, value.utf8.allSatisfy(\.isQuotable) else { throw MalformedMediaType() }
            self.init(uncheckedName: name, value: value)
        }

        /// A parameter whose name and value the caller has already checked.
        init(uncheckedName name: String, value: String) {
            self.name = name
            self.value = value
        }

        public static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.name.asciiLowercased == rhs.name.asciiLowercased && lhs.comparableValue == rhs.comparableValue
        }

        public func hash(into hasher: inout Hasher) {
            hasher.combine(name.asciiLowercased)
            hasher.combine(comparableValue)
        }
    }
}

extension MediaType.Parameter {
    /// The parameter as it is sent: `name=value`, the value quoted when it is not a token.
    ///
    /// A quoted value escapes only `"` and `\`, as RFC 9110 §5.6.4 has a sender do.
    var fieldValue: String {
        guard !value.utf8.isToken else { return "\(name)=\(value)" }
        var quoted = "\""
        for character in value.unicodeScalars {
            if character == "\"" || character == "\\" { quoted.unicodeScalars.append("\\") }
            quoted.unicodeScalars.append(character)
        }
        quoted += "\""
        return "\(name)=\(quoted)"
    }

    /// The value as equality reads it: lowercased for `charset`, whose values RFC 9110 §8.3.2
    /// matches case-insensitively, and as written for every other name.
    fileprivate var comparableValue: String {
        name.asciiLowercased == "charset" ? value.asciiLowercased : value
    }
}

extension UInt8 {
    /// Whether a quoted-string can carry the byte, escaped or not: a horizontal tab, a space, a
    /// visible character or obs-text (RFC 9110 §5.6.4).
    fileprivate var isQuotable: Bool { self == 0x09 || self == 0x20 || (0x21 ... 0x7E).contains(self) || self >= 0x80 }
}
