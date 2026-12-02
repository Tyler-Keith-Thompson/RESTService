import Foundation
import HTTPTypes
import RESTService
import Testing

@Suite("RateLimitPolicy")
struct RateLimitPolicyTests {
    // MARK: The draft's examples

    @Test("§2's burst;q=100;w=60,\"daily\";q=1000;w=86400 is two policies of requests")
    func sectionTwoExample() throws {
        let expected = RateLimitPolicy([
            try QuotaPolicy(QuotaPolicy.Identifier("burst"), quota: 100, window: .seconds(60)),
            try QuotaPolicy(QuotaPolicy.Identifier("daily"), quota: 1_000, window: .seconds(86_400)),
        ])
        let expectedUnits: [QuotaPolicy.QuotaUnit] = [.requests, .requests]

        let actual = try RateLimitPolicy("burst;q=100;w=60,\"daily\";q=1000;w=86400")

        #expect(actual == expected)
        #expect(actual.policies.map(\.quotaUnit) == expectedUnits)
    }

    @Test("Appendix A.3.1's \"hour\";q=1000;w=3600, \"day\";q=5000;w=86400 is the hourly and daily policies")
    func multipleWindowsExample() throws {
        let expected = RateLimitPolicy([
            try QuotaPolicy(QuotaPolicy.Identifier("hour"), quota: 1_000, window: .seconds(3_600)),
            try QuotaPolicy(QuotaPolicy.Identifier("day"), quota: 5_000, window: .seconds(86_400)),
        ])

        let actual = try RateLimitPolicy("\"hour\";q=1000;w=3600, \"day\";q=5000;w=86400")

        #expect(actual == expected)
    }

    @Test("Appendix A's single policies parse to their quota and window", arguments: [
        ("\"basic\";q=100;w=60", "basic", UInt64(100), Int64(60)),
        ("\"fixedwindow\";q=100;w=60", "fixedwindow", 100, 60),
        ("\"dynamic\";q=100;w=60", "dynamic", 100, 60),
        ("\"dynamic\";q=15;w=20", "dynamic", 15, 20),
        ("\"somepolicy\";q=10000;w=1000", "somepolicy", 10_000, 1_000),
        ("\"sliding\";q=12;w=1", "sliding", 12, 1),
    ])
    func appendixExamples(fieldValue: String, identifier: String, quota: UInt64, seconds: Int64) throws {
        let expected = RateLimitPolicy([try QuotaPolicy(QuotaPolicy.Identifier(identifier), quota: quota, window: .seconds(seconds))])

        let actual = try RateLimitPolicy(fieldValue)

        #expect(actual == expected)
    }

    @Test("The FAQ's two RateLimit-Policy lines with an unknown burst parameter read as both policies, burst ignored")
    func faqExample() throws {
        var fields = HTTPFields()
        fields.append(HTTPField(name: RateLimitPolicy.fieldName, value: "\"sliding\";q=100;w=60;burst=1000"))
        fields.append(HTTPField(name: RateLimitPolicy.fieldName, value: "\"fixed\";q=5000;w=3600;burst=0"))
        let expected = RateLimitPolicy([
            try QuotaPolicy(QuotaPolicy.Identifier("sliding"), quota: 100, window: .seconds(60)),
            try QuotaPolicy(QuotaPolicy.Identifier("fixed"), quota: 5_000, window: .seconds(3_600)),
        ])

        let actual = try fields.value(RateLimitPolicy.self)

        #expect(actual == expected)
    }

    @Test("qu names the quota unit as a String, the draft's three units and any other")
    func quotaUnits() throws {
        let expectedUnits: [QuotaPolicy.QuotaUnit] = [.requests, .contentBytes, .concurrentRequests, try QuotaPolicy.QuotaUnit("acme-tokens")]

        let actual = try RateLimitPolicy("a;q=1;qu=\"requests\", b;q=1;qu=\"content-bytes\", c;q=1;qu=\"concurrent-requests\", d;q=1;qu=\"acme-tokens\"")

        #expect(actual.policies.map(\.quotaUnit) == expectedUnits)
    }

    @Test("A partition key is read from its Byte Sequence")
    func partitionKey() throws {
        let expected = Data("GET\u{1F}alice".utf8)

        let actual = try RateLimitPolicy("api;q=100;w=60;pk=:R0VUH2FsaWNl:")

        #expect(actual.policies.first?.partitionKey == expected)
    }

    @Test("A Byte Sequence that decodes, overridden by a later value of the same key, parses to the later value (RFC 9651 §4.2.3.2)")
    func overriddenByteSequenceDecodes() throws {
        let expected = RateLimitPolicy([try QuotaPolicy(QuotaPolicy.Identifier("day"), quota: 1)])

        let actual = try RateLimitPolicy("\"day\";q=:YQ==:;q=1")

        #expect(actual == expected)
    }

    @Test("A colon inside a String, a Display String or a Token doesn't begin a Byte Sequence, so the value parses", arguments: [
        "\"day\";q=1;b=\"x:y:\"", "\"day\";q=1;b=\"x\\\":y\\\\:\"", "\"day\";q=1;b=%\"a:b\"", "\"day\";q=1;b=x:y", "\"day\";q=1;b=*:/:",
        "day:x;q=1", "\"d:a:y\";q=1",
    ])
    func colonOutsideByteSequence(fieldValue: String) throws {
        let expectedQuota: UInt64 = 1

        let actual = try RateLimitPolicy(fieldValue)

        #expect(actual.policies.map(\.quota) == [expectedQuota])
    }

    @Test("A Byte Sequence that decodes in an unknown parameter is read and ignored")
    func unknownByteSequenceDecodes() throws {
        let expected = RateLimitPolicy([try QuotaPolicy(QuotaPolicy.Identifier("day"), quota: 1)])

        let actual = try RateLimitPolicy("day;q=1;acme=:YWI=:")

        #expect(actual == expected)
    }

    // MARK: Recipient rules

    @Test("Only q is required: qu defaults to requests, and w and pk are optional")
    func onlyQuotaRequired() throws {
        let expected = RateLimitPolicy([try QuotaPolicy(QuotaPolicy.Identifier("default"), quota: 10)])

        let actual = try RateLimitPolicy("default;q=10")

        #expect(actual == expected)
        #expect(actual.policies.first?.quotaUnit == .requests)
        #expect(actual.policies.first?.window == nil)
        #expect(actual.policies.first?.partitionKey == nil)
    }

    @Test("An item whose parameters break §2.1 is left out and the others kept, as §2.1 has a recipient ignore it", arguments: [
        // No q, or a q that isn't a non-negative Integer.
        "bad;w=60", "bad", "bad;q=-1", "bad;q=1.5", "bad;q=\"5\"", "bad;q", "bad;q=?1",
        // A qu that isn't a String.
        "bad;q=1;qu=requests", "bad;q=1;qu=1", "bad;q=1;qu=:AA==:",
        // A w that isn't a positive Integer: §2.1.3 has it "non-negative, non-zero".
        "bad;q=1;w=0", "bad;q=1;w=-60", "bad;q=1;w=1.5", "bad;q=1;w",
        // A pk that isn't a Byte Sequence.
        "bad;q=1;pk=abc", "bad;q=1;pk=\"YQ==\"",
    ])
    func malformedItemIgnored(badItem: String) throws {
        let expected = RateLimitPolicy([
            try QuotaPolicy(QuotaPolicy.Identifier("before"), quota: 1),
            try QuotaPolicy(QuotaPolicy.Identifier("after"), quota: 2),
        ])

        let actual = try RateLimitPolicy("before;q=1, \(badItem), after;q=2")

        #expect(actual == expected)
    }

    @Test("A value whose every item is malformed is the empty list")
    func everyItemMalformed() throws {
        let expected = RateLimitPolicy([])

        let actual = try RateLimitPolicy("a;w=60, b;q=-1")

        #expect(actual == expected)
    }

    @Test("Unknown parameters are ignored, as §2.1 says recipients MUST")
    func unknownParametersIgnored() throws {
        let expected = RateLimitPolicy([try QuotaPolicy(QuotaPolicy.Identifier("sliding"), quota: 100, window: .seconds(60))])

        let actual = try RateLimitPolicy("sliding;acme-burst=1000;q=100;x=?0;w=60;a=5")

        #expect(actual == expected)
    }

    @Test("A parameter given twice reads as its last value, so a bad first value doesn't drop the item")
    func duplicateParameterLastWins() throws {
        let expected = RateLimitPolicy([try QuotaPolicy(QuotaPolicy.Identifier("default"), quota: 2, window: .seconds(9))])

        let actual = try RateLimitPolicy("default;q=-1;w=0;q=2;w=9")

        #expect(actual == expected)
    }

    @Test("Policy identifiers compare case-insensitively, whether a Token or a String, as §2.1 says: daily, DAILY and \"daily\"")
    func identifierComparison() throws {
        let daily = try QuotaPolicy.Identifier("daily")
        let expected = [daily, daily, daily]
        let expectedNames: [String] = ["DAILY", "daily", "daily"]
        let expectedDistinct: Int = 1

        let actual = try RateLimitPolicy("DAILY;q=1, \"daily\";q=1, daily;q=1").policies.map(\.identifier)

        #expect(actual == expected)
        #expect(actual.map(\.name) == expectedNames)
        #expect(Set(actual).count == expectedDistinct)
    }

    @Test("An empty value is the empty list")
    func emptyValue() throws {
        let expected = RateLimitPolicy([])

        let actual = try RateLimitPolicy("")

        #expect(actual == expected)
    }

    @Test("The window and quota reach their bounds: 1 and 999,999,999,999,999 seconds, 0 and 999,999,999,999,999 units")
    func bounds() throws {
        let expected = RateLimitPolicy([
            try QuotaPolicy(QuotaPolicy.Identifier("low"), quota: 0, window: .seconds(1)),
            try QuotaPolicy(QuotaPolicy.Identifier("high"), quota: 999_999_999_999_999, window: .seconds(999_999_999_999_999)),
        ])

        let actual = try RateLimitPolicy("low;q=0;w=1, high;q=999999999999999;w=999999999999999")

        #expect(actual == expected)
    }

    // MARK: Errors

    @Test("A member that is neither a Token nor a String, a Byte Sequence that doesn't decode, or a value that isn't a List, throws", arguments: [
        "a;q=1;pk=:Y:", "a;q=1;pk=:YQ=a:", "a;q=1, b;q=1;acme=:YQ===:", "\"day\";q=:YQ=a:;q=1", "a;q=1;pk=:Y:;pk=:YQ==:", "a;q=1;b=\"x:\";acme=:Y:", "a;q=1;b=?1;c=@1;d=-1.5;acme=:Y:", "a;q=1;b=%\"x\\\";acme=:Y:", "5;q=1", ":YQ==:;q=1", "?1;q=1", "(a b);q=1", "a;q=1,", "a;q=1 b;q=1", "\"a;q=1", "a;q=1000000000000000", "a;Q=1", "\ta;q=1", "é;q=1",
    ])
    func malformedValue(fieldValue: String) {
        #expect(throws: MalformedRateLimit()) { try RateLimitPolicy(fieldValue) }
    }

    @Test("A policy out of range, with a window of zero or a fraction of a second, throws", arguments: [
        (UInt64(1_000_000_000_000_000), Duration?.none), (1, .zero), (1, .milliseconds(500)), (1, .seconds(-60)), (1, .seconds(1_000_000_000_000_000)),
    ])
    func policyOutOfRange(quota: UInt64, window: Duration?) throws {
        let identifier = try QuotaPolicy.Identifier("default")

        #expect(throws: MalformedRateLimit()) { try QuotaPolicy(identifier, quota: quota, window: window) }
    }

    @Test("An identifier or quota unit with a control character or a character outside ASCII throws", arguments: ["dé", "a\tb", "a\nb", "\u{7F}", "日"])
    func unsendableNames(name: String) {
        #expect(throws: MalformedRateLimit()) { try QuotaPolicy.Identifier(name) }
        #expect(throws: MalformedRateLimit()) { try QuotaPolicy.QuotaUnit(name) }
    }

    @Test("An identifier may be empty or hold spaces and any printable ASCII", arguments: ["", " ", "my policy", "say \"hi\"", "a\\b", "~!@#$%^&*()"])
    func printableNames(name: String) throws {
        let expected = name

        let actual = try QuotaPolicy.Identifier(name).name

        #expect(actual == expected)
    }

    // MARK: Serializing

    @Test("A value serializes each policy as its identifier, q, then qu unless requests, w and pk, separated by a comma and a space")
    func serializes() throws {
        let expected = "burst;q=100;w=60, \"daily quota\";q=1000;qu=\"content-bytes\";pk=:YQ==:, \"\";q=0"
        let value = RateLimitPolicy([
            try QuotaPolicy(QuotaPolicy.Identifier("burst"), quota: 100, quotaUnit: .requests, window: .seconds(60)),
            try QuotaPolicy(QuotaPolicy.Identifier("daily quota"), quota: 1_000, quotaUnit: .contentBytes, partitionKey: Data([0x61])),
            try QuotaPolicy(QuotaPolicy.Identifier(""), quota: 0),
        ])

        let actual = value.fieldValue

        #expect(actual == expected)
    }

    @Test("The field is named RateLimit-Policy")
    func fieldName() throws {
        let expected = try #require(HTTPField.Name("RateLimit-Policy"))

        let actual = RateLimitPolicy.fieldName

        #expect(actual == expected)
    }

    // MARK: Reading from a response

    @Test("A response's rateLimitPolicy() is its RateLimit-Policy field, or nil without one")
    func fromResponse() throws {
        let response = HTTPResponse(status: .ok, headerFields: [RateLimitPolicy.fieldName: "\"fixedwindow\";q=100;w=60"])
        let expected = RateLimitPolicy([try QuotaPolicy(QuotaPolicy.Identifier("fixedwindow"), quota: 100, window: .seconds(60))])

        let actual = try response.rateLimitPolicy()
        let actualWithout = try HTTPResponse(status: .ok).rateLimitPolicy()

        #expect(actual == expected)
        #expect(actualWithout == nil)
    }
}
