import RESTService
import Testing

// Each value sits in an unknown parameter, `x`, which both fields must parse and then ignore, so
// it parses or fails as RFC 9651 §4.2 has the whole field do.
@Suite("RateLimit and RateLimit-Policy at RFC 9651's parsing edge cases")
struct RateLimitStructuredFieldEdgeCaseTests {
    // MARK: Keys

    @Test("A key may start with an asterisk and hold lowercase letters, digits, underscores, hyphens, periods and asterisks, as RFC 9651 §4.2.3.3 reads", arguments: [
        "x1", "x_y", "x.y", "x*y", "x-y", "*", "*x", "a0_-.*", "x9",
    ])
    func validKeys(key: String) throws {
        let expected = RateLimit([try ServiceLimit(policy: QuotaPolicy.Identifier("default"), availableQuota: 1)])
        let expectedPolicy = RateLimitPolicy([try QuotaPolicy(QuotaPolicy.Identifier("default"), quota: 1)])

        let actual = try RateLimit("default;a=1;\(key)=1")
        let actualPolicy = try RateLimitPolicy("default;q=1;\(key)=1")

        #expect(actual == expected)
        #expect(actualPolicy == expectedPolicy)
    }

    @Test("A key starting with a digit, an underscore, a hyphen or a period, or holding an uppercase letter, fails the whole field (RFC 9651 §4.2.3.3)", arguments: [
        "1x", "_x", "-x", ".x", "xY", "X",
    ])
    func invalidKeys(key: String) {
        let fieldValue = "default;a=1;\(key)=1"
        let policyFieldValue = "default;q=1;\(key)=1"

        #expect(throws: MalformedRateLimit()) { try RateLimit(fieldValue) }
        #expect(throws: MalformedRateLimit()) { try RateLimitPolicy(policyFieldValue) }
    }

    // MARK: Integers and Decimals

    @Test("Integers of up to 15 digits and Decimals of up to 12 integer and 3 fractional digits are read and ignored (RFC 9651 §4.2.4)", arguments: [
        "999999999999999", "-999999999999999", "123456789012.123", "-123456789012.123", "1.123", "0.0", "-0.5",
    ])
    func validNumbers(number: String) throws {
        let expected = RateLimit([try ServiceLimit(policy: QuotaPolicy.Identifier("default"), availableQuota: 1)])
        let expectedPolicy = RateLimitPolicy([try QuotaPolicy(QuotaPolicy.Identifier("default"), quota: 1)])

        let actual = try RateLimit("default;a=1;x=\(number)")
        let actualPolicy = try RateLimitPolicy("default;q=1;x=\(number)")

        #expect(actual == expected)
        #expect(actualPolicy == expectedPolicy)
    }

    @Test("A sign alone, a sign before a non-digit, 16 Integer digits, 13 integer or 4 fractional Decimal digits, or a trailing . fails the whole field (RFC 9651 §4.2.4)", arguments: [
        "-", "-a", "1000000000000000", "-1000000000000000", "1234567890123.5", "123456789012.1234", "1.", "-1.", "1.2345", "1..2",
    ])
    func invalidNumbers(number: String) {
        let fieldValue = "default;a=1;x=\(number)"
        let policyFieldValue = "default;q=1;x=\(number)"

        #expect(throws: MalformedRateLimit()) { try RateLimit(fieldValue) }
        #expect(throws: MalformedRateLimit()) { try RateLimitPolicy(policyFieldValue) }
    }

    // MARK: Strings

    @Test("A String ending in a lone backslash, escaping a character other than a quote or a backslash, or holding a character outside VCHAR and SP fails the whole field (RFC 9651 §4.2.5)", arguments: [
        "\"a\\", "\"a\\b\"", "\"a\\n\"", "\"\\'\"", "\"a\tb\"", "\"a\u{1}b\"", "\"a\u{7F}b\"", "\"café\"",
    ])
    func invalidStrings(string: String) {
        let fieldValue = "default;a=1;x=\(string)"
        let policyFieldValue = "default;q=1;x=\(string)"

        #expect(throws: MalformedRateLimit()) { try RateLimit(fieldValue) }
        #expect(throws: MalformedRateLimit()) { try RateLimitPolicy(policyFieldValue) }
    }

    @Test("A policy written as a String with a bad escape, a lone trailing backslash or a tab fails the whole field (RFC 9651 §4.2.5)", arguments: [
        "\"a\\b\"", "\"a\tb\"", "\"a\\",
    ])
    func invalidStringPolicies(policy: String) {
        let fieldValue = "\(policy);a=1"
        let policyFieldValue = "\(policy);q=1"

        #expect(throws: MalformedRateLimit()) { try RateLimit(fieldValue) }
        #expect(throws: MalformedRateLimit()) { try RateLimitPolicy(policyFieldValue) }
    }

    // MARK: Byte Sequences

    @Test("A Byte Sequence without its closing colon, or holding a character outside base64's alphabet or a line feed, fails the whole field (RFC 9651 §4.2.7)", arguments: [
        ":YQ==", ":", ":YQ-_:", ":YQ\n==:", ":YQ ==:", ":YQ.=:", ":YQ%3D:",
    ])
    func invalidByteSequences(byteSequence: String) {
        let fieldValue = "default;a=1;pk=\(byteSequence)"
        let policyFieldValue = "default;q=1;pk=\(byteSequence)"
        let unknownFieldValue = "default;a=1;x=\(byteSequence)"

        #expect(throws: MalformedRateLimit()) { try RateLimit(fieldValue) }
        #expect(throws: MalformedRateLimit()) { try RateLimitPolicy(policyFieldValue) }
        #expect(throws: MalformedRateLimit()) { try RateLimit(unknownFieldValue) }
    }

    // MARK: Booleans

    @Test("?0 and ?1 are read and ignored (RFC 9651 §4.2.8)", arguments: ["?0", "?1"])
    func validBooleans(boolean: String) throws {
        let expected = RateLimit([try ServiceLimit(policy: QuotaPolicy.Identifier("default"), availableQuota: 1)])
        let expectedPolicy = RateLimitPolicy([try QuotaPolicy(QuotaPolicy.Identifier("default"), quota: 1)])

        let actual = try RateLimit("default;a=1;x=\(boolean)")
        let actualPolicy = try RateLimitPolicy("default;q=1;x=\(boolean)")

        #expect(actual == expected)
        #expect(actualPolicy == expectedPolicy)
    }

    @Test("? followed by anything but 0 or 1 fails the whole field (RFC 9651 §4.2.8)", arguments: ["?2", "?", "?a", "?true", "?01"])
    func invalidBooleans(boolean: String) {
        let fieldValue = "default;a=1;x=\(boolean)"
        let policyFieldValue = "default;q=1;x=\(boolean)"

        #expect(throws: MalformedRateLimit()) { try RateLimit(fieldValue) }
        #expect(throws: MalformedRateLimit()) { try RateLimitPolicy(policyFieldValue) }
    }

    // MARK: Dates

    @Test("A Date written as a Decimal, or with no Integer, fails the whole field (RFC 9651 §4.2.9)", arguments: [
        "@1.5", "@-1.5", "@", "@a", "@1000000000000000",
    ])
    func invalidDates(date: String) {
        let fieldValue = "default;a=1;t=\(date)"
        let policyFieldValue = "default;q=1;t=\(date)"

        #expect(throws: MalformedRateLimit()) { try RateLimit(fieldValue) }
        #expect(throws: MalformedRateLimit()) { try RateLimitPolicy(policyFieldValue) }
    }

    // MARK: Display Strings

    @Test("A Display String of printable ASCII and lowercase pct-encoded UTF-8 is read and ignored (RFC 9651 §4.2.10)", arguments: [
        "%\"\"", "%\"plain text\"", "%\"caf%c3%a9\"", "%\"%f0%9f%98%80\"", "%\"a\\b\"", "%\"100%25\"", "%\"%22\"", "%\"%00%7f\"",
    ])
    func validDisplayStrings(displayString: String) throws {
        let expected = RateLimit([try ServiceLimit(policy: QuotaPolicy.Identifier("default"), availableQuota: 1, effectiveWindow: .seconds(5))])
        let expectedPolicy = RateLimitPolicy([try QuotaPolicy(QuotaPolicy.Identifier("default"), quota: 1, window: .seconds(5))])

        let actual = try RateLimit("default;a=1;x=\(displayString);w=5")
        let actualPolicy = try RateLimitPolicy("default;q=1;x=\(displayString);w=5")

        #expect(actual == expected)
        #expect(actualPolicy == expectedPolicy)
    }

    @Test("A Display String without % then a quote, with uppercase or short pct-encoding, invalid UTF-8, a character outside VCHAR and SP, or no closing quote fails the whole field (RFC 9651 §4.2.10)", arguments: [
        // Steps 1 and 5: the opening and closing quotes.
        "%abc\"", "%", "%\"abc", "%\"",
        // Step 4.2: a character outside VCHAR and SP.
        "%\"a\tb\"", "%\"a\u{7F}\"", "%\"café\"",
        // Steps 4.3.1 and 4.3.2: two lowercase hex digits after each %.
        "%\"%C3%A9\"", "%\"%Ff\"", "%\"%\"", "%\"%a\"", "%\"%a", "%\"%g0\"",
        // Step 4.4.1: bytes that aren't UTF-8.
        "%\"%ff\"", "%\"%c3\"", "%\"%c0%80\"", "%\"%ed%a0%80\"",
    ])
    func invalidDisplayStrings(displayString: String) {
        let fieldValue = "default;a=1;x=\(displayString)"
        let policyFieldValue = "default;q=1;x=\(displayString)"

        #expect(throws: MalformedRateLimit()) { try RateLimit(fieldValue) }
        #expect(throws: MalformedRateLimit()) { try RateLimitPolicy(policyFieldValue) }
    }
}
