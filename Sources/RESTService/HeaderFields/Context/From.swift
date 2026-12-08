import HTTPTypes
internal import Parsing

/// The value of a `From` header field (RFC 9110 §10.1.2): the email address of the person who
/// controls the user agent that sent a request.
///
/// RFC 9110 §10.1.2 defines it:
///
/// > `From    = mailbox`
/// >
/// > `mailbox = <mailbox, see [RFC5322], Section 3.4>`
///
/// and says who sends it:
///
/// > A robotic user agent SHOULD send a valid From header field so that the person responsible
/// > for running the robot can be contacted if problems occur on servers
///
/// A mailbox is an address, such as `spider-admin@example.org`, with an optional display name
/// (RFC 5322 §3.4):
///
/// ```swift
/// request.headerFields.setValue(try From(address: "spider-admin@example.org", displayName: "Spider Admin"))
/// // From: Spider Admin <spider-admin@example.org>
/// ```
///
/// The client sends no `From` of its own; §10.1.2 has a user agent send one only when its user
/// configures it. Equality compares the address and the display name exactly.
public struct From: HTTPFieldValue {
    /// The address, an addr-spec (RFC 5322 §3.4.1) in the form it is sent, such as
    /// `spider-admin@example.org`: the local part as a dot-atom when it can be one and a
    /// quoted-string otherwise, then `@` and the domain, with no comments or whitespace.
    public let address: String
    /// The display name, such as `Spider Admin`, with each quoted-pair read as the character
    /// after the backslash, or `nil` for a mailbox sent as an address alone.
    public let displayName: String?

    /// A `From` value of `address`, with `displayName` when it has one.
    ///
    /// - Parameters:
    ///   - address: An addr-spec (RFC 5322 §3.4.1), `local-part "@" domain`, such as
    ///     `spider-admin@example.org`, read as ``init(_:context:)`` reads one. ``address`` holds
    ///     it in the form it is sent, so `"john"@example.org` becomes `john@example.org`.
    ///   - displayName: The name to show for the address, any text of visible ASCII characters,
    ///     spaces and tabs, or `nil` for none.
    /// - Throws: ``MalformedContextField`` when `address` is not an addr-spec, or `displayName`
    ///   holds a control character other than a horizontal tab, or a character beyond ASCII.
    /// - Complexity: O(*n*), where *n* is the length of `address` and `displayName` in UTF-8.
    public init(address: String, displayName: String? = nil) throws(MalformedContextField) {
        guard address.utf8.allSatisfy(\.isMailboxCharacter), displayName?.utf8.allSatisfy(\.isMailboxCharacter) ?? true else {
            throw MalformedContextField()
        }
        do {
            self.address = try AddressSpecification().parse(address)
        } catch {
            throw MalformedContextField()
        }
        self.displayName = displayName
    }
}

extension From {
    /// Parses a `From` field value, a mailbox (RFC 9110 §10.1.2, RFC 5322 §3.4).
    ///
    /// A mailbox is an addr-spec, `local-part "@" domain` (RFC 5322 §3.4.1), alone or in angle
    /// brackets after an optional display name, as in `spider-admin@example.org` and
    /// `Spider Admin <spider-admin@example.org>`. The local part is a dot-atom, such as
    /// `john.doe`, or a quoted-string; the domain a dot-atom, such as `example.org`, or a
    /// domain-literal, such as `[192.0.2.1]`. The display name is words, atoms or quoted-strings,
    /// read with a single space between each two. Comments and spaces may stand around each part
    /// (RFC 5322 §3.2.2's CFWS), and are dropped; comments nest at most 32 deep.
    ///
    /// RFC 5322 §4 has a receiver accept its obsolete syntax, "Though these syntactic forms MUST
    /// NOT be generated according to the grammar in section 3, they MUST be accepted and parsed by
    /// a conformant receiver." So these §4 forms read too, and ``address`` and ``displayName``
    /// hold them in §3's form:
    ///
    /// - CFWS between the words and periods of a local part or domain, and a local part of
    ///   quoted-strings and atoms joined with periods, as in `"john".doe@example . org`
    ///   (obs-local-part and obs-domain, §4.4);
    /// - periods in a display name after its first word, as in `John Q. Public` (obs-phrase,
    ///   §4.1);
    /// - a route before the address in angle brackets, as in `<@relay.example:john@example.org>`,
    ///   which is dropped, as §4.4 says "the route portion SHOULD be ignored" (obs-angle-addr);
    /// - a quoted-pair in a domain-literal, a backslash then a visible character, space or tab, as
    ///   in `a@[a\]b]` (obs-dtext, §4.4). ``address`` keeps the literal as written, backslashes
    ///   included, so it is sent as it was read.
    ///
    /// The rest of §4 is refused. Its control characters (obs-NO-WS-CTL in obs-ctext,
    /// obs-qtext, obs-dtext and obs-qp, §4.1 and §4.4) and the NUL, CR and LF of obs-qp are not
    /// field content that RFC 9110 §5.5 allows. Characters beyond ASCII throw too, as RFC 5322 has
    /// none.
    ///
    /// The field takes a single mailbox, so a `From` field on more than one line, which
    /// ``HTTPTypes/HTTPFields/value(_:context:)`` hands in joined with a comma and a space,
    /// throws.
    ///
    /// - Parameters:
    ///   - fieldValue: The field's value.
    ///   - context: Nothing; the field's text is all parsing needs.
    /// - Throws: ``MalformedContextField`` when `fieldValue` is not a mailbox, such as an address
    ///   with no `@`, an empty local part or domain, a display name without angle brackets after
    ///   it, an unclosed comment or quoted-string, or a character beyond ASCII.
    /// - Complexity: O(*n*), where *n* is the length of `fieldValue` in UTF-8.
    public init(_ fieldValue: String, context: Void = ()) throws(MalformedContextField) {
        // RFC 5322's grammar is ASCII, and RFC 9110 §5.5 allows no control character but HTAB
        // in a field value, so anything else throws before the grammar runs; the rules it uses
        // rely on that.
        guard fieldValue.utf8.allSatisfy(\.isMailboxCharacter) else { throw MalformedContextField() }
        do {
            // From = mailbox (RFC 9110 §10.1.2), mailbox = name-addr / addr-spec (RFC 5322
            // §3.4). Its CFWS covers RFC 9110's OWS around a field value. The string overload of
            // parse appends End().
            let (displayName, address) = try Mailbox().parse(fieldValue)
            self.address = address
            self.displayName = displayName
        } catch {
            throw MalformedContextField()
        }
    }

    /// The value as it is sent, in RFC 5322 §3.4's current syntax: ``address`` alone without a
    /// display name, as in RFC 9110 §10.1.2's example, and otherwise the display name, a space
    /// and the address in angle brackets. The display name is sent as atoms when it is words of
    /// atext separated by single spaces, and as one quoted-string otherwise, escaping only `"` and
    /// `\`.
    ///
    /// - Complexity: O(*n*), where *n* is the length of the result.
    public var fieldValue: String {
        guard let displayName else { return address }
        return "\(displayName.isAtoms ? displayName : displayName.quotedString) <\(address)>"
    }

    /// `From`.
    public static var fieldName: HTTPField.Name { .from }
}

extension String {
    /// Whether the text is atoms separated by single spaces, `1*atext *(SP 1*atext)`, a phrase
    /// RFC 5322 §3.2.5 sends without quotes.
    fileprivate var isAtoms: Bool {
        utf8.split(separator: 0x20, omittingEmptySubsequences: false).allSatisfy { atom in
            !atom.isEmpty && atom.allSatisfy(\.isAtomText)
        }
    }
}
