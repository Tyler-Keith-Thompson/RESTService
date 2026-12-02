import Foundation
import HTTPTypes
import RESTService
import Testing

@Suite("RateLimit")
struct RateLimitTests {
    // MARK: The draft's examples

    @Test("§3's default;a=50;w=30 is 50 units left under default for 30 seconds")
    func sectionThreeExample() throws {
        let expected = RateLimit([try ServiceLimit(policy: QuotaPolicy.Identifier("default"), availableQuota: 50, effectiveWindow: .seconds(30))])

        let actual = try RateLimit("default;a=50;w=30")

        #expect(actual == expected)
    }

    @Test("Appendix A's RateLimit values parse to their policy, available quota and effective window", arguments: [
        ("\"default\";a=0;w=50", "default", UInt64(0), Int64(50)),
        ("\"default\";a=0;w=48", "default", 0, 48),
        ("\"dayLimit\";a=100;w=36000", "dayLimit", 100, 36_000),
        ("\"basic\";a=60;w=58", "basic", 60, 58),
        ("\"basic\";a=20;w=56", "basic", 20, 56),
        ("\"default\";a=0;w=5", "default", 0, 5),
        ("\"fixedwindow\";a=99;w=50", "fixedwindow", 99, 50),
        ("\"dynamic\";a=9;w=50", "dynamic", 9, 50),
        ("\"dynamic\";a=0;w=20", "dynamic", 0, 20),
        ("\"dynamic\";a=15;w=40", "dynamic", 15, 40),
        ("\"day\";a=100;w=36000", "day", 100, 36_000),
        ("\"somepolicy\";a=10000;w=10", "somepolicy", 10_000, 10),
        ("\"problemPolicy\";a=0;w=10", "problemPolicy", 0, 10),
    ])
    func appendixExamples(fieldValue: String, policy: String, availableQuota: UInt64, seconds: Int64) throws {
        let expected = RateLimit([try ServiceLimit(policy: QuotaPolicy.Identifier(policy), availableQuota: availableQuota, effectiveWindow: .seconds(seconds))])

        let actual = try RateLimit(fieldValue)

        #expect(actual == expected)
    }

    @Test("§4.2's partition key :R0VUH2FsaWNl: is the bytes of GET, 0x1F and alice")
    func partitionKeyExample() throws {
        let expectedPartitionKey = Data("GET\u{1F}alice".utf8)
        let expected = RateLimit([try ServiceLimit(policy: QuotaPolicy.Identifier("api"), availableQuota: 99, effectiveWindow: .seconds(60), partitionKey: expectedPartitionKey)])

        let actual = try RateLimit("\"api\";a=99;w=60;pk=:R0VUH2FsaWNl:")

        #expect(actual == expected)
        #expect(actual.serviceLimits.first?.partitionKey == expectedPartitionKey)
    }

    @Test("The FAQ's RateLimit:\"default\";a=50;w=60, with no space after the colon, parses")
    func faqExample() throws {
        let fields: HTTPFields = [RateLimit.fieldName: "\"default\";a=50;w=60"]
        let expected = RateLimit([try ServiceLimit(policy: QuotaPolicy.Identifier("default"), availableQuota: 50, effectiveWindow: .seconds(60))])

        let actual = try fields.value(RateLimit.self)

        #expect(actual == expected)
    }

    @Test("A cost parameter c is read")
    func cost() throws {
        let expected = RateLimit([try ServiceLimit(policy: QuotaPolicy.Identifier("default"), availableQuota: 9, effectiveWindow: .seconds(50), cost: 3)])

        let actual = try RateLimit("default;a=9;w=50;c=3")

        #expect(actual == expected)
    }

    // MARK: Recipient rules

    @Test("Unknown parameters are ignored, as §3.1 says recipients MUST, whatever their type", arguments: [
        "\"sliding\";q=12;a=6;w=1", "\"sliding\";a=6;w=1;acme-burst=?1", "\"sliding\";a=6;x=\"y\";w=1;z=1.5", "\"sliding\";a=6;w=1;r=:AA==:;t=@1",
    ])
    func unknownParametersIgnored(fieldValue: String) throws {
        let expected = RateLimit([try ServiceLimit(policy: QuotaPolicy.Identifier("sliding"), availableQuota: 6, effectiveWindow: .seconds(1))])

        let actual = try RateLimit(fieldValue)

        #expect(actual == expected)
    }

    @Test("Only a is required: w, pk and c are optional")
    func onlyAvailableQuotaRequired() throws {
        let expected = RateLimit([try ServiceLimit(policy: QuotaPolicy.Identifier("default"), availableQuota: 1)])

        let actual = try RateLimit("default;a=1")

        #expect(actual == expected)
        #expect(actual.serviceLimits.first?.effectiveWindow == nil)
        #expect(actual.serviceLimits.first?.partitionKey == nil)
        #expect(actual.serviceLimits.first?.cost == nil)
    }

    @Test("A parameter given twice reads as its last value, as RFC 9651 §4.2.3.2 keeps")
    func duplicateParameterLastWins() throws {
        let expected = RateLimit([try ServiceLimit(policy: QuotaPolicy.Identifier("default"), availableQuota: 2, effectiveWindow: .seconds(9))])

        let actual = try RateLimit("default;a=1;w=8;a=2;w=9")

        #expect(actual == expected)
    }

    @Test("The policy is the same whether written as a Token or a String, in any case, as §2.1 compares identifiers")
    func identifierFormAndCase() throws {
        let expected = try RateLimit("\"daily\";a=1")

        let actualToken = try RateLimit("daily;a=1")
        let actualUppercase = try RateLimit("DAILY;a=1")

        #expect(actualToken == expected)
        #expect(actualUppercase == expected)
    }

    @Test("Several service limits are kept in order")
    func severalServiceLimits() throws {
        let expectedPolicies = ["hour", "day", "hour"]

        let actual = try RateLimit("hour;a=1;w=60, day;a=2;w=600,hour;a=3")

        #expect(actual.serviceLimits.map(\.policy.name) == expectedPolicies)
    }

    @Test("Lines joined with a comma read as one list")
    func multipleLines() throws {
        var fields = HTTPFields()
        fields.append(HTTPField(name: RateLimit.fieldName, value: "hour;a=1;w=60"))
        fields.append(HTTPField(name: RateLimit.fieldName, value: "day;a=2;w=600"))
        let expectedPolicies = ["hour", "day"]

        let actual = try #require(try fields.value(RateLimit.self))

        #expect(actual.serviceLimits.map(\.policy.name) == expectedPolicies)
    }

    @Test("Spaces around the value, spaces or tabs around a comma, and spaces after a semicolon are allowed", arguments: [
        " a;a=1, b;a=2 ", "a;a=1,b;a=2", "a;a=1 ,\tb;a=2", "a;a=1\t,  b;a=2", "a; a=1, b;  a=2", "a;a=1, b;a=2\t",
    ])
    func whitespace(fieldValue: String) throws {
        let expectedPolicies = ["a", "b"]

        let actual = try RateLimit(fieldValue)

        #expect(actual.serviceLimits.map(\.policy.name) == expectedPolicies)
    }

    @Test("An empty value, or spaces alone, is the empty list", arguments: ["", " ", "   "])
    func emptyValue(fieldValue: String) throws {
        let expected = RateLimit([])

        let actual = try RateLimit(fieldValue)

        #expect(actual == expected)
    }

    @Test("Integers reach 0 and 999,999,999,999,999, the bounds of a Structured Fields Integer")
    func integerBounds() throws {
        let expected = RateLimit([
            try ServiceLimit(policy: QuotaPolicy.Identifier("low"), availableQuota: 0, effectiveWindow: .zero, cost: 0),
            try ServiceLimit(policy: QuotaPolicy.Identifier("high"), availableQuota: 999_999_999_999_999, effectiveWindow: .seconds(999_999_999_999_999), cost: 999_999_999_999_999),
        ])

        let actual = try RateLimit("low;a=0;w=0;c=0, high;a=999999999999999;w=999999999999999;c=999999999999999")

        #expect(actual == expected)
    }

    @Test("A partition key with its padding left out, or non-zero pad bits, decodes, as RFC 9651 §4.2.7 has a parser accept", arguments: [
        ("default;a=1;pk=:YQ:", [UInt8(0x61)]), ("default;a=1;pk=:YQ=:", [0x61]), ("default;a=1;pk=:YQ==:", [0x61]), ("default;a=1;pk=:YR==:", [0x61]),
        ("default;a=1;pk=:YWI:", [0x61, 0x62]), ("default;a=1;pk=::", []),
    ])
    func unpaddedPartitionKey(fieldValue: String, bytes: [UInt8]) throws {
        let expected = Data(bytes)

        let actual = try RateLimit(fieldValue)

        #expect(actual.serviceLimits.first?.partitionKey == expected)
    }

    @Test("A Byte Sequence that decodes, overridden by a later value of the same key, parses to the later value (RFC 9651 §4.2.3.2)")
    func overriddenByteSequenceDecodes() throws {
        let expected = RateLimit([try ServiceLimit(policy: QuotaPolicy.Identifier("day"), availableQuota: 1)])

        let actual = try RateLimit("\"day\";a=:YQ==:;a=1")

        #expect(actual == expected)
    }

    @Test("A colon inside a String, a Display String or a Token doesn't begin a Byte Sequence, so the value parses", arguments: [
        "\"day\";a=1;b=\"x:y:\"", "\"day\";a=1;b=\"x\\\":y\\\\:\"", "\"day\";a=1;b=%\"a:b\"", "\"day\";a=1;b=x:y", "\"day\";a=1;b=*:/:",
        "day:x;a=1", "\"d:a:y\";a=1", "\"day\";a=1;b=%\"x\\\"",
    ])
    func colonOutsideByteSequence(fieldValue: String) throws {
        let expectedAvailableQuota: UInt64 = 1

        let actual = try RateLimit(fieldValue)

        #expect(actual.serviceLimits.map(\.availableQuota) == [expectedAvailableQuota])
    }

    @Test("A Byte Sequence that decodes in an unknown parameter is read and ignored")
    func unknownByteSequenceDecodes() throws {
        let expected = RateLimit([try ServiceLimit(policy: QuotaPolicy.Identifier("day"), availableQuota: 1)])

        let actual = try RateLimit("day;a=1;acme=:YWI=:")

        #expect(actual == expected)
    }

    // MARK: Errors

    @Test("A malformed item makes the whole value malformed, as §7 says malformed RateLimit fields MUST be ignored", arguments: [
        // No a, or an a that isn't a non-negative Integer.
        "default;w=30", "default", "default;a=-1", "default;a=1.5", "default;a=\"5\"", "default;a", "default;a=?0", "default;a=five",
        // A w or c that isn't a non-negative Integer.
        "default;a=1;w=-1", "default;a=1;w=1.0", "default;a=1;w", "default;a=1;c=-1", "default;a=1;c=\"1\"",
        // A pk that isn't a Byte Sequence that decodes.
        "default;a=1;pk=abc", "default;a=1;pk=\"abc\"", "default;a=1;pk=:YQ=a:", "default;a=1;pk=:Y:", "default;a=1;pk=:YQ===:",
        // A Byte Sequence that doesn't decode fails the parse even in an unknown parameter (RFC 9651 §4.2.7).
        "default;a=1;acme=:YQ=a:",
        // Or in a value a later value of the same key overrides, as §4.2.3.2 parses every value.
        "\"day\";a=:YQ=a:;a=1", "day;a=1;pk=:Y:;pk=:YQ==:", "day;a=1;acme=:YQ===:;acme=x",
        // Or after a String, Display String or Token holding a colon.
        "day;a=1;b=\"x:\";acme=:YQ=a:", "day;a=1;b=%\"x:\";acme=:Y:", "day;a=1;b=x:y;acme=:Y:",
        // Or after a Boolean, a Date and a Decimal, or a Display String ending in a backslash,
        // which a Display String, having no escapes, may.
        "day;a=1;b=?1;c=@1;d=-1.5;acme=:Y:", "day;a=1;b=%\"x\\\";acme=:Y:",
        // One bad item among good ones.
        "good;a=1, bad;a=-1", "bad;w=5, good;a=1",
    ])
    func malformedParameters(fieldValue: String) {
        #expect(throws: MalformedRateLimit()) { try RateLimit(fieldValue) }
    }

    @Test("A member that is neither a Token nor a String throws", arguments: [
        "5;a=1", "1.5;a=1", "?1;a=1", ":YQ==:;a=1", "@1659578233;a=1", "%\"x\";a=1", "(a b);a=1", "();a=1",
    ])
    func memberType(fieldValue: String) {
        #expect(throws: MalformedRateLimit()) { try RateLimit(fieldValue) }
    }

    @Test("A value that isn't a Structured Fields List throws", arguments: [
        "default;a=1,", ",default;a=1", "default;a=1,,b;a=1", "default;a=1 b;a=1", "\"default;a=1", "default;a=1000000000000000",
        "default;A=1", "default ;a=1", "\tdefault;a=1", "défault;a=1", "default;a=1\n", "default;a=01x",
        "default;a=1;", "default;=1",
    ])
    func notAList(fieldValue: String) {
        #expect(throws: MalformedRateLimit()) { try RateLimit(fieldValue) }
    }

    @Test("A service limit out of range, or with a fraction of a second, throws", arguments: [
        (UInt64(1_000_000_000_000_000), Duration?.none, UInt64?.none),
        (1, .seconds(1_000_000_000_000_000), nil),
        (1, .milliseconds(1_500), nil),
        (1, .seconds(-1), nil),
        (1, nil, 1_000_000_000_000_000),
    ])
    func serviceLimitOutOfRange(availableQuota: UInt64, effectiveWindow: Duration?, cost: UInt64?) throws {
        let policy = try QuotaPolicy.Identifier("default")

        #expect(throws: MalformedRateLimit()) { try ServiceLimit(policy: policy, availableQuota: availableQuota, effectiveWindow: effectiveWindow, cost: cost) }
    }

    // MARK: Serializing

    @Test("A value serializes each limit as its policy, a, then w, pk and c when present, separated by a comma and a space")
    func serializes() throws {
        let expected = "default;a=50;w=30, \"my policy\";a=0;pk=:R0VUH2FsaWNl:;c=2, \"say \\\"hi\\\"\";a=1"
        let value = RateLimit([
            try ServiceLimit(policy: QuotaPolicy.Identifier("default"), availableQuota: 50, effectiveWindow: .seconds(30)),
            try ServiceLimit(policy: QuotaPolicy.Identifier("my policy"), availableQuota: 0, partitionKey: Data("GET\u{1F}alice".utf8), cost: 2),
            try ServiceLimit(policy: QuotaPolicy.Identifier("say \"hi\""), availableQuota: 1),
        ])

        let actual = value.fieldValue

        #expect(actual == expected)
    }

    @Test("The empty list serializes as an empty value")
    func serializesEmpty() {
        let expected = ""

        let actual = RateLimit([]).fieldValue

        #expect(actual == expected)
    }

    @Test("The field is named RateLimit")
    func fieldName() throws {
        let expected = try #require(HTTPField.Name("RateLimit"))

        let actual = RateLimit.fieldName

        #expect(actual == expected)
    }

    // MARK: Reading from a response

    @Test("A response's rateLimit() is its RateLimit field, or nil without one")
    func fromResponse() throws {
        let response = HTTPResponse(status: .ok, headerFields: [RateLimit.fieldName: "\"default\";a=0;w=50"])
        let expected = RateLimit([try ServiceLimit(policy: QuotaPolicy.Identifier("default"), availableQuota: 0, effectiveWindow: .seconds(50))])

        let actual = try response.rateLimit()
        let actualWithout = try HTTPResponse(status: .ok).rateLimit()

        #expect(actual == expected)
        #expect(actualWithout == nil)
    }

    @Test("A response's malformed RateLimit field throws MalformedRateLimit")
    func malformedFromResponse() {
        let response = HTTPResponse(status: .ok, headerFields: [RateLimit.fieldName: "default;a=-1"])

        #expect(throws: MalformedRateLimit()) { try response.rateLimit() }
    }
}
