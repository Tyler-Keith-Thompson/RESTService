import HTTPTypes
import RESTService
import Testing

@Suite("From")
struct FromTests {
    // MARK: Parsing

    @Test("RFC 9110 §10.1.2's example parses to its address, with no display name")
    func rfcExample() throws {
        let expectedAddress: String = "spider-admin@example.org"

        let actual = try From("spider-admin@example.org")

        #expect(actual.address == expectedAddress)
        #expect(actual.displayName == nil)
    }

    @Test("A name-addr parses to its display name and address (RFC 5322 §3.4)", arguments: [
        ("Spider Admin <spider-admin@example.org>", "Spider Admin"),
        ("\"Spider Admin\" <spider-admin@example.org>", "Spider Admin"),
        ("\"Admin, Spider\" <spider-admin@example.org>", "Admin, Spider"),
        ("Spider \"the\" Admin <spider-admin@example.org>", "Spider the Admin"),
        ("\"\" <spider-admin@example.org>", ""),
        ("\"a \\\"b\\\" \\\\c\" <spider-admin@example.org>", "a \"b\" \\c"),
        ("Spider   Admin<spider-admin@example.org>", "Spider Admin"),
    ])
    func nameAddress(fieldValue: String, expectedDisplayName: String) throws {
        let expectedAddress: String = "spider-admin@example.org"

        let actual = try From(fieldValue)

        #expect(actual.displayName == expectedDisplayName)
        #expect(actual.address == expectedAddress)
    }

    @Test("An angle-addr without a display name has none")
    func angleAddressAlone() throws {
        let expectedAddress: String = "a@example.org"

        let actual = try From(" <a@example.org> ")

        #expect(actual.address == expectedAddress)
        #expect(actual.displayName == nil)
    }

    @Test("A local part is a dot-atom or a quoted-string, and a domain a dot-atom or a domain-literal (RFC 5322 §3.4.1)", arguments: [
        ("john.q.public@example.com", "john.q.public@example.com"),
        ("!#$%&'*+-/=?^_`{|}~@example.com", "!#$%&'*+-/=?^_`{|}~@example.com"),
        ("\"john q\"@example.com", "\"john q\"@example.com"),
        ("\"john\"@example.com", "john@example.com"),
        ("\"a@b\"@example.com", "\"a@b\"@example.com"),
        ("\"a\\\"b\"@example.com", "\"a\\\"b\"@example.com"),
        ("\"\"@example.com", "\"\"@example.com"),
        ("a@[192.0.2.1]", "a@[192.0.2.1]"),
        ("a@[IPv6:2001:db8::1]", "a@[IPv6:2001:db8::1]"),
        ("a@[]", "a@[]"),
        ("a@localhost", "a@localhost"),
    ])
    func addressSpecification(fieldValue: String, expectedAddress: String) throws {
        let actual = try From(fieldValue)

        #expect(actual.address == expectedAddress)
    }

    @Test("Comments and whitespace around each part are dropped (RFC 5322 §3.2.2)", arguments: [
        ("(robot) a@example.org (Robot Admin)", "a@example.org", nil),
        ("\t a@example.org \t", "a@example.org", nil),
        ("Robot (the (nested) one) Admin <a@example.org> (x)", "a@example.org", "Robot Admin"),
        ("<(c) a@example.org (c)>", "a@example.org", nil),
        ("a@ (c) example.org", "a@example.org", nil),
        ("a@(c)[192.0.2.1](c)", "a@[192.0.2.1]", nil),
    ])
    func commentsAndWhitespace(fieldValue: String, expectedAddress: String, expectedDisplayName: String?) throws {
        let actual = try From(fieldValue)

        #expect(actual.address == expectedAddress)
        #expect(actual.displayName == expectedDisplayName)
    }

    @Test("A quoted-pair may escape a space or a tab, which reads as itself (RFC 5322 §3.2.1)")
    func quotedPairOfWhitespace() throws {
        let expectedDisplayName: String = "a b\tc"
        let expectedAddress: String = "\"a b\"@example.org"

        let actual = try From("\"a\\ b\\\tc\" <\"a\\ b\"@example.org>")

        #expect(actual.displayName == expectedDisplayName)
        #expect(actual.address == expectedAddress)
    }

    @Test("A comment nested 32 deep parses, and one nested 33 deep throws MalformedContextField")
    func commentDepthLimit() throws {
        let expectedAddress: String = "a@example.org"
        let atLimit: String = "a@example.org " + String(repeating: "(", count: 32) + "x" + String(repeating: ")", count: 32)
        let pastLimit: String = "a@example.org " + String(repeating: "(", count: 33) + "x" + String(repeating: ")", count: 33)

        let actual = try From(atLimit)

        #expect(actual.address == expectedAddress)
        #expect(throws: MalformedContextField()) { try From(pastLimit) }
    }

    // MARK: Obsolete syntax

    @Test("An obs-local-part and obs-domain read, with CFWS between words, in §3's form (RFC 5322 §4.4)", arguments: [
        ("john . doe@example.org", "john.doe@example.org"),
        ("\"john\".doe@example.org", "john.doe@example.org"),
        ("\"john q\".doe@example.org", "\"john q.doe\"@example.org"),
        ("john.doe@example . org", "john.doe@example.org"),
        ("john.doe@example(c).(c)org", "john.doe@example.org"),
    ])
    func obsoleteAddress(fieldValue: String, expectedAddress: String) throws {
        let actual = try From(fieldValue)

        #expect(actual.address == expectedAddress)
    }

    @Test("Periods may follow a display name's first word (RFC 5322 §4.1's obs-phrase)", arguments: [
        ("John Q. Public <jqp@example.org>", "John Q. Public"),
        ("J.R.R. Tolkien <jrr@example.org>", "J.R.R. Tolkien"),
        ("\"Dr\". Who <who@example.org>", "Dr. Who"),
    ])
    func obsoletePhrase(fieldValue: String, expectedDisplayName: String) throws {
        let actual = try From(fieldValue)

        #expect(actual.displayName == expectedDisplayName)
    }

    @Test("A route before the address is dropped (RFC 5322 §4.4's obs-angle-addr)", arguments: [
        "<@relay.example:a@example.org>",
        "Name <@relay.example,@other.example:a@example.org>",
        "< , ,@relay.example, ,@other.example (c) : a@example.org>",
    ])
    func obsoleteRoute(fieldValue: String) throws {
        let expectedAddress: String = "a@example.org"

        let actual = try From(fieldValue)

        #expect(actual.address == expectedAddress)
    }

    @Test("A quoted-pair in a domain-literal reads, and the literal is kept as written (RFC 5322 §4.4's obs-dtext)")
    func obsoleteDomainTextQuotedPair() throws {
        let expectedAddress: String = "a@[a\\b]"

        let actual = try From("a@[a\\b]")

        #expect(actual.address == expectedAddress)
    }

    @Test("A domain-literal's quoted-pairs of a bracket, a backslash, a space or a tab are kept as written, and the value is sent as it was read (RFC 5322 §4.4's obs-dtext)", arguments: [
        ("a@[\\[]", "a@[\\[]"), ("a@[\\]]", "a@[\\]]"), ("a@[\\\\]", "a@[\\\\]"), ("a@[192.0.2.1\\]]", "a@[192.0.2.1\\]]"),
        ("a@[\\[a\\]\\\\b]", "a@[\\[a\\]\\\\b]"), ("a@[a\\ b]", "a@[a\\ b]"), ("a@[a\\\tb]", "a@[a\\\tb]"), ("a@[\\a]", "a@[\\a]"),
        ("a@ (c) [\\]] (c)", "a@[\\]]"), ("Name <a@[\\\\]>", "a@[\\\\]"),
    ])
    func obsoleteDomainTextRoundTrip(fieldValue: String, expectedAddress: String) throws {
        let sut = try From(fieldValue)
        let expectedFieldValue: String = sut.displayName == nil ? expectedAddress : "Name <" + expectedAddress + ">"

        let actual = sut.fieldValue

        #expect(sut.address == expectedAddress)
        #expect(actual == expectedFieldValue)
        #expect(try From(actual) == sut)
    }

    @Test("An address built with a quoted-pair in its domain-literal keeps it as written")
    func builtObsoleteDomainText() throws {
        let expectedAddress: String = "a@[\\]]"

        let actual = try From(address: "a@[\\]]")

        #expect(actual.address == expectedAddress)
        #expect(actual.fieldValue == expectedAddress)
    }

    // MARK: Building and serializing

    @Test("A mailbox is sent as its address alone without a display name, and as the name and the address in angle brackets with one")
    func serializing() throws {
        let bare = try From(address: "spider-admin@example.org")
        let named = try From(address: "spider-admin@example.org", displayName: "Spider Admin")
        let expectedBare: String = "spider-admin@example.org"
        let expectedNamed: String = "Spider Admin <spider-admin@example.org>"
        var fields = HTTPFields()

        fields.setValue(named)

        #expect(bare.fieldValue == expectedBare)
        #expect(named.fieldValue == expectedNamed)
        #expect(fields[.from] == expectedNamed)
    }

    @Test("A display name that isn't atoms separated by single spaces is sent quoted, escaping only \" and \\", arguments: [
        ("Admin, Spider", "\"Admin, Spider\""), ("J. Doe", "\"J. Doe\""), ("a  b", "\"a  b\""), (" a", "\" a\""), ("", "\"\""),
        ("say \"hi\" \\o/", "\"say \\\"hi\\\" \\\\o/\""), ("a\tb", "\"a\tb\""),
    ])
    func serializingQuotedDisplayName(displayName: String, expectedPhrase: String) throws {
        let sut = try From(address: "a@example.org", displayName: displayName)
        let expected: String = expectedPhrase + " <a@example.org>"

        let actual = sut.fieldValue

        #expect(actual == expected)
        #expect(try From(actual) == sut)
    }

    @Test("A built address is kept in the form it is sent")
    func builtAddressForm() throws {
        let expectedAddress: String = "john.doe@example.org"

        let actual = try From(address: "\"john\" . doe @ example.org")

        #expect(actual.address == expectedAddress)
    }

    @Test("A From reads through HTTPFields, and a request without one reads as nil")
    func readThroughFields() throws {
        let fields: HTTPFields = [.from: "spider-admin@example.org"]
        let empty: HTTPFields = [.accept: "*/*"]
        let expected = try From(address: "spider-admin@example.org")

        let actual = try fields.value(From.self)

        #expect(actual == expected)
        #expect(try empty.value(From.self) == nil)
    }

    @Test("Values compare their address and display name exactly")
    func equality() throws {
        let sut = try From("Spider Admin <a@example.org>")
        let respelled = try From("\"Spider Admin\" < a@example.org >")
        let otherName = try From("spider admin <a@example.org>")
        let unnamed = try From("a@example.org")

        #expect(sut == respelled)
        #expect(sut.hashValue == respelled.hashValue)
        #expect(sut != otherName)
        #expect(sut != unnamed)
    }

    // MARK: Errors

    @Test("A value that isn't a mailbox throws MalformedContextField", arguments: [
        "", " ", "a", "a@", "@example.org", "a@@example.org", "a b@example.org", "a@example..org", ".a@example.org", "a.@example.org",
        "a..b@example.org", "a@.example.org", "a@example.org.", "Name a@example.org", "Name <a@example.org", "Name a@example.org>", "<>",
        "Name <>", ". Name <a@example.org>", "<a@example.org> x", "a@example.org, b@example.org", "Name <a@example.org>, b@example.org",
        "a@\"example\".org", "a@[1[2]", "\"a@example.org", "a(@example.org", "(a@example.org", "a@example.org (",
        "<@relay.example a@example.org>", "<@:a@example.org>", "a@example.org;", "caf\u{E9}@example.org", "a@ex\u{E1}mple.org",
        "N\u{E9} <a@example.org>", "a\u{01}@example.org", "a@example.org\u{7F}", "a@example.org\r\n", "\"a\u{00}\"@example.org",
        "\"a\\\u{01}\"@example.org", "a@example.org (\u{01})",
    ])
    func malformed(fieldValue: String) {
        #expect(throws: MalformedContextField()) { try From(fieldValue) }
    }

    @Test("A group, an address list, or a mailbox list with null members throws MalformedContextField, as From is one mailbox", arguments: [
        "Friends: a@example.org;", "Friends:;", "Friends: a@example.org, b@example.org;", ", a@example.org", "a@example.org,",
        "a@example.org,,b@example.org",
    ])
    func groupsAndLists(fieldValue: String) {
        #expect(throws: MalformedContextField()) { try From(fieldValue) }
    }

    @Test("RFC 5322 §4.1's control characters in a comment, a quoted-string or a quoted-pair, and a quoted NUL, CR or LF, throw MalformedContextField", arguments: [
        "a@example.org (\u{01})", "a@example.org (\u{7F})", "\"a\u{01}\"@example.org", "\"a\u{0B}\" <a@example.org>", "\"a\u{1F}\"@example.org",
        "\"a\\\u{01}\"@example.org", "\"a\\\u{7F}\" <a@example.org>", "\"a\\\u{00}\"@example.org", "\"a\\\r\"@example.org", "\"a\\\n\"@example.org",
        "a@[\u{01}]", "a@[192.0.2.1\u{7F}]",
    ])
    func obsoleteControlCharacters(fieldValue: String) {
        #expect(throws: MalformedContextField()) { try From(fieldValue) }
    }

    @Test("A domain-literal holding a control character, an unescaped bracket, or a backslash with no visible character, space or tab after it throws MalformedContextField (RFC 5322 §4.4's obs-dtext)", arguments: [
        "a@[\u{01}]", "a@[a\u{7F}]", "a@[a\\]", "a@[\\]", "a@[a\\", "a@[\\", "a@[a\\\u{01}]", "a@[a\\\u{7F}]", "a@[\\\u{00}]", "a@[a\\\r]",
        "a@[a\\\n]", "a@[a\\\u{E9}]", "a@[a]b]", "a@[a[b]", "a@[a\\]b", "a@[[]",
    ])
    func malformedDomainLiteral(fieldValue: String) {
        #expect(throws: MalformedContextField()) { try From(fieldValue) }
    }

    @Test("Folding white space's CRLF throws MalformedContextField, as a field value holds no CR or LF", arguments: [
        "Spider\r\n Admin <a@example.org>", "a@\r\n example.org", "a@example.org\r\n (c)", "a@example.org (\r\n c)", "\"a\r\n b\"@example.org",
    ])
    func foldingWhitespace(fieldValue: String) {
        #expect(throws: MalformedContextField()) { try From(fieldValue) }
    }

    @Test("An address that isn't an addr-spec throws MalformedContextField when built", arguments: [
        "", "a", "Name <a@example.org>", "<a@example.org>", "a@", "a@b@c", "caf\u{E9}@example.org", "a@example.org\n",
    ])
    func buildingMalformedAddress(address: String) {
        #expect(throws: MalformedContextField()) { try From(address: address) }
    }

    @Test("A display name with a control character other than a tab, or beyond ASCII, throws MalformedContextField when built", arguments: [
        "\u{00}", "a\nb", "\r", "\u{7F}", "Ren\u{E9}", "\u{1F600}",
    ])
    func buildingMalformedDisplayName(displayName: String) {
        #expect(throws: MalformedContextField()) { try From(address: "a@example.org", displayName: displayName) }
    }
}
