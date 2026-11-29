extension Credentials {
    /// The user-id and password Basic credentials carry, their user-pass (RFC 7617 §2), as
    /// ``Credentials/userPass`` decodes them.
    ///
    /// Its ``description``, `debugDescription` and mirror redact both, as they are personal data
    /// and a secret.
    public struct UserPass: Hashable, Sendable {
        /// The user-id: the text before the user-pass's first colon, so it holds none.
        public let userID: String
        /// The password: the text after the first colon, which may hold more.
        public let password: String
    }
}

// Redacted for the reason Credentials is.
extension Credentials.UserPass: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    /// `UserPass(<redacted>)`.
    public var description: String { "UserPass(<redacted>)" }

    /// The same as ``description``.
    public var debugDescription: String { description }

    /// A mirror with no children.
    public var customMirror: Mirror {
        Mirror(self, children: [], displayStyle: .struct)
    }
}
