import Foundation

extension WebLink {
    /// A link relation type (RFC 8288 §2.1): what a link's target is to its context, such as the
    /// `next` page of a collection.
    ///
    /// A type is a registered name (§2.1.1), such as `next`, or an extension type (§2.1.2), a URI
    /// such as `https://example.com/rel/owner`. Both compare case-insensitively, character by
    /// character, as §2.1.1 and §2.1.2 require, so `Next` equals ``next``.
    public struct RelationType: Hashable, Sendable {
        /// The registered name in lowercase, the form RFC 8288 §3.3's reg-rel-type allows, or the
        /// extension type's URI as it was written.
        public let name: String

        /// The relation type `name`, a registered name lowercased.
        ///
        /// - Parameter name: A registered name, a letter followed by letters, digits, `.` and `-`
        ///   (RFC 8288 §3.3's reg-rel-type, read in any case), or an extension type, a URI with a
        ///   scheme (RFC 3986 §3).
        /// - Throws: ``MalformedWebLink`` when `name` is neither.
        /// - Complexity: O(*n*), where *n* is the length of `name`.
        public init(_ name: String) throws(MalformedWebLink) {
            // RFC 8288 §3.3 allows a registered name only in lowercase, and Appendix B.2 step 17.1
            // reads every relation type as "Case-normalise relation_type to lowercase." An
            // extension type's URI keeps the case it was written in: §2.1.2 compares it
            // case-insensitively, as == does, and asks the URI's owner, not its readers, to make
            // it lowercase.
            if name.utf8.isRegisteredRelationTypeName {
                self.init(uncheckedName: name.asciiLowercased)
            } else if URL(uri: name) != nil {
                self.init(uncheckedName: name)
            } else {
                throw MalformedWebLink()
            }
        }

        /// A relation type whose name the caller has already checked.
        init(uncheckedName name: String) {
            self.name = name
        }

        public static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.name.asciiLowercased == rhs.name.asciiLowercased
        }

        public func hash(into hasher: inout Hasher) {
            hasher.combine(name.asciiLowercased)
        }

        /// `first`: the furthest preceding resource in a series, registered by RFC 8288 in IANA's
        /// Link Relations registry.
        public static let first = RelationType(uncheckedName: "first")
        /// `last`: the furthest following resource in a series, registered by RFC 8288 in IANA's
        /// Link Relations registry.
        public static let last = RelationType(uncheckedName: "last")
        /// `next`: the next resource in the series the context is part of, registered by HTML in
        /// IANA's Link Relations registry.
        public static let next = RelationType(uncheckedName: "next")
        /// `prev`: the previous resource in the series the context is part of, registered by
        /// HTML in IANA's Link Relations registry. The registry's `previous` is a separate name.
        public static let prev = RelationType(uncheckedName: "prev")
    }
}

extension String.UTF8View {
    /// Whether the text is a registered relation type's name in any case: a letter, then
    /// letters, digits, `.` and `-` (RFC 8288 §3.3's reg-rel-type, whose letters are lowercase,
    /// with §2.1.1's case-insensitive comparison).
    fileprivate var isRegisteredRelationTypeName: Bool {
        guard let first, first.isLetter else { return false }
        return allSatisfy { $0.isLetter || (0x30 ... 0x39).contains($0) || $0 == UInt8(ascii: ".") || $0 == UInt8(ascii: "-") }
    }
}

extension UInt8 {
    fileprivate var isLetter: Bool { (0x41 ... 0x5A).contains(self) || (0x61 ... 0x7A).contains(self) }
}
