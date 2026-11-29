extension CacheControl {
    /// A cache directive ``CacheControl/Directive`` has no case for: a name and an optional
    /// argument, such as `community="UCI"` (RFC 9111 §5.2.3) or a defined directive whose
    /// argument its definition doesn't allow, such as `max-age=soon`.
    ///
    /// It is sent as it was received: its name in the case it was written in, and its argument in
    /// the form it came in, a token or a quoted-string. An extension's definition may require one
    /// form, and RFC 9111 §5.2 has a proxy pass every directive through. A built one sends its
    /// argument as a token when the argument is one, and as a quoted-string otherwise, escaping
    /// only `"` and `\` (RFC 9110 §5.6.4).
    ///
    /// Equality compares names case-insensitively (RFC 9111 §5.2) and arguments exactly, without
    /// their quotes, as only an extension's definition can say its arguments are
    /// case-insensitive. The form an argument came in doesn't matter, as §5.2 reads both alike, so
    /// `community=UCI` equals `community="UCI"`.
    public struct Extension: Hashable, Sendable {
        /// The directive's name, a token, as it was written.
        public let name: String
        /// The directive's argument, without the quotes and backslashes a quoted-string sends it
        /// with, or `nil` when it has none. It may be empty, which is sent as `""`.
        public let argument: String?
        /// Whether the argument is sent as a quoted-string rather than a token.
        let isQuoted: Bool

        /// An extension directive named `name` with `argument`.
        ///
        /// - Parameters:
        ///   - name: The name, a token (RFC 9110 §5.6.2).
        ///   - argument: The argument, or `nil` for none, the default. It may be empty, and may
        ///     hold any character but the controls a quoted-string can't carry: everything below a
        ///     space except a horizontal tab, and DEL (RFC 9110 §5.6.4).
        /// - Throws: ``MalformedCacheControl`` when `name` is not a token, `argument` holds a
        ///   control character a quoted-string can't carry, or the two are a directive
        ///   ``CacheControl/Directive`` has a case for, such as `max-age` with `"5"`, which would
        ///   parse back as that case.
        /// - Complexity: O(*n*), where *n* is the length of `name` and `argument` in UTF-8.
        public init(name: String, argument: String? = nil) throws(MalformedCacheControl) {
            let received = argument.map { CacheControl.Directive.Argument(value: $0, isQuoted: !$0.utf8.isToken) }
            guard name.utf8.isToken,
                  argument?.utf8.allSatisfy(\.isQuotable) ?? true,
                  CacheControl.Directive.defined(name: name, argument: received) == nil
            else { throw MalformedCacheControl() }
            self.init(uncheckedName: name, argument: received)
        }

        /// An extension directive whose name and argument the caller has already checked.
        init(uncheckedName name: String, argument: CacheControl.Directive.Argument?) {
            self.name = name
            self.argument = argument?.value
            self.isQuoted = argument?.isQuoted ?? false
        }

        public static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.name.asciiLowercased == rhs.name.asciiLowercased && lhs.argument == rhs.argument
        }

        public func hash(into hasher: inout Hasher) {
            hasher.combine(name.asciiLowercased)
            hasher.combine(argument)
        }
    }
}

extension CacheControl.Extension {
    /// The directive as it is sent: its name, then `=` and its argument when it has one, in the
    /// form it came in.
    var fieldValue: String {
        guard let argument else { return name }
        return "\(name)=\(isQuoted ? argument.quotedString : argument)"
    }
}
