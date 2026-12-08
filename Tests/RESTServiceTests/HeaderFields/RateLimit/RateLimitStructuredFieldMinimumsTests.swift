import Foundation
import RESTService
import Testing

@Suite("RateLimit and RateLimit-Policy at RFC 9651's minimum sizes")
struct RateLimitStructuredFieldMinimumsTests {
    // MARK: §3.1 Lists

    @Test("A RateLimit of 1024 service limits, the fewest List members RFC 9651 §3.1 has a parser support, parses to all of them in order")
    func rateLimitOfMinimumListLength() throws {
        let memberCount = 1_024
        let fieldValue = (0 ..< memberCount).map { "p\($0);a=\($0);w=\($0 + 1)" }.joined(separator: ", ")
        let expected = RateLimit(try (0 ..< memberCount).map { index throws(MalformedRateLimit) in
            try ServiceLimit(policy: QuotaPolicy.Identifier("p\(index)"), availableQuota: UInt64(index), effectiveWindow: .seconds(index + 1))
        })

        let actual = try RateLimit(fieldValue)

        #expect(actual == expected)
        #expect(actual.serviceLimits.count == memberCount)
    }

    @Test("A RateLimit-Policy of 1024 policies, the fewest List members RFC 9651 §3.1 has a parser support, parses to all of them in order")
    func rateLimitPolicyOfMinimumListLength() throws {
        let memberCount = 1_024
        let fieldValue = (0 ..< memberCount).map { "p\($0);q=\($0);w=\($0 + 1)" }.joined(separator: ",")
        let expected = RateLimitPolicy(try (0 ..< memberCount).map { index throws(MalformedRateLimit) in
            try QuotaPolicy(QuotaPolicy.Identifier("p\(index)"), quota: UInt64(index), window: .seconds(index + 1))
        })

        let actual = try RateLimitPolicy(fieldValue)

        #expect(actual == expected)
        #expect(actual.policies.count == memberCount)
    }

    // MARK: §3.1.2 Parameters

    @Test("An item with 256 parameters, the fewest RFC 9651 §3.1.2 has a parser support, reads its known ones and ignores the rest")
    func minimumParameterCount() throws {
        let parameterCount = 256
        let knownParameters = ["a=7", "w=30", "pk=:YQ==:", "c=2"]
        let unknownParameters = (0 ..< parameterCount - knownParameters.count).map { "x\($0)=\($0)" }
        let fieldValue = (["default"] + knownParameters + unknownParameters).joined(separator: ";")
        let expected = RateLimit([try ServiceLimit(policy: QuotaPolicy.Identifier("default"), availableQuota: 7, effectiveWindow: .seconds(30), partitionKey: Data("a".utf8), cost: 2)])

        let actual = try RateLimit(fieldValue)

        #expect(actual == expected)
    }

    @Test("A policy with 256 parameters, the fewest RFC 9651 §3.1.2 has a parser support, reads its known ones and ignores the rest")
    func minimumParameterCountOfPolicy() throws {
        let parameterCount = 256
        let knownParameters = ["q=100", "qu=\"content-bytes\"", "w=60", "pk=:YQ==:"]
        let unknownParameters = (0 ..< parameterCount - knownParameters.count).map { "x\($0)=?1" }
        let fieldValue = (["burst"] + unknownParameters + knownParameters).joined(separator: ";")
        let expected = RateLimitPolicy([try QuotaPolicy(QuotaPolicy.Identifier("burst"), quota: 100, quotaUnit: .contentBytes, window: .seconds(60), partitionKey: Data("a".utf8))])

        let actual = try RateLimitPolicy(fieldValue)

        #expect(actual == expected)
    }

    @Test("Parameter keys of 64 characters, the longest RFC 9651 §3.1.2 has a parser support, are read and ignored", arguments: [
        "k" + String(repeating: "x", count: 63),
        "*" + String(repeating: "a0_-.*", count: 10) + "z9_",
    ])
    func minimumKeyLength(key: String) throws {
        let keyLength = 64
        let expected = RateLimit([try ServiceLimit(policy: QuotaPolicy.Identifier("default"), availableQuota: 3)])
        let expectedPolicy = RateLimitPolicy([try QuotaPolicy(QuotaPolicy.Identifier("default"), quota: 3)])

        let actual = try RateLimit("default;\(key)=1;a=3")
        let actualPolicy = try RateLimitPolicy("default;\(key)=1;q=3")

        #expect(key.count == keyLength)
        #expect(actual == expected)
        #expect(actualPolicy == expectedPolicy)
    }

    // MARK: §3.3.3 Strings

    @Test("A String policy of 1024 characters after decoding, the longest RFC 9651 §3.3.3 has a parser support, is read whole, escapes decoded")
    func minimumStringLength() throws {
        let stringLength = 1_024
        let expectedName = String(repeating: "a \"\\", count: stringLength / 4)
        let escaped = expectedName.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let expectedAvailableQuota: UInt64 = 1
        let expectedQuota: UInt64 = 2

        let actual = try RateLimit("\"\(escaped)\";a=1")
        let actualPolicy = try RateLimitPolicy("\"\(escaped)\";q=2")

        #expect(expectedName.count == stringLength)
        #expect(actual.serviceLimits.map(\.policy.name) == [expectedName])
        #expect(actual.serviceLimits.map(\.availableQuota) == [expectedAvailableQuota])
        #expect(actualPolicy.policies.map(\.identifier.name) == [expectedName])
        #expect(actualPolicy.policies.map(\.quota) == [expectedQuota])
    }

    @Test("A qu String of 1024 characters, the longest RFC 9651 §3.3.3 has a parser support, is read whole as the quota unit")
    func minimumStringLengthOfQuotaUnit() throws {
        let stringLength = 1_024
        let unitName = String(repeating: "unit-", count: stringLength / 5) + String(repeating: "u", count: stringLength % 5)
        let expected = RateLimitPolicy([try QuotaPolicy(QuotaPolicy.Identifier("day"), quota: 5, quotaUnit: QuotaPolicy.QuotaUnit(unitName))])

        let actual = try RateLimitPolicy("day;q=5;qu=\"\(unitName)\"")

        #expect(unitName.count == stringLength)
        #expect(actual == expected)
        #expect(actual.policies.map(\.quotaUnit.name) == [unitName])
    }

    // MARK: §3.3.4 Tokens

    @Test("A Token policy of 512 characters, the longest RFC 9651 §3.3.4 has a parser support, is read whole")
    func minimumTokenLength() throws {
        let tokenLength = 512
        let tokenCharacters = "a1!#$%&'*+-.^_`|~:/Z"
        let expectedName = "T" + String(String(repeating: tokenCharacters, count: tokenLength / tokenCharacters.count + 1).prefix(tokenLength - 1))
        let expectedAvailableQuota: UInt64 = 4
        let expectedQuota: UInt64 = 8

        let actual = try RateLimit("\(expectedName);a=4")
        let actualPolicy = try RateLimitPolicy("\(expectedName);q=8")

        #expect(expectedName.count == tokenLength)
        #expect(actual.serviceLimits.map(\.policy.name) == [expectedName])
        #expect(actual.serviceLimits.map(\.availableQuota) == [expectedAvailableQuota])
        #expect(actualPolicy.policies.map(\.identifier.name) == [expectedName])
        #expect(actualPolicy.policies.map(\.quota) == [expectedQuota])
    }

    // MARK: §3.3.5 Byte Sequences

    @Test("A partition key of 16384 octets, the longest Byte Sequence RFC 9651 §3.3.5 has a parser support, decodes whole")
    func minimumByteSequenceLength() throws {
        let octetCount = 16_384
        let expectedPartitionKey = Data((0 ..< octetCount).map { UInt8(truncatingIfNeeded: $0 &* 7) })
        let base64 = expectedPartitionKey.base64EncodedString()

        let actual = try RateLimit("default;a=1;pk=:\(base64):")
        let actualPolicy = try RateLimitPolicy("default;q=1;pk=:\(base64):")

        #expect(actual.serviceLimits.map(\.partitionKey) == [expectedPartitionKey])
        #expect(actualPolicy.policies.map(\.partitionKey) == [expectedPartitionKey])
    }

    // MARK: §3.3.7 Dates

    @Test("Dates at -62,135,596,800 and 253,402,214,400 seconds, the bounds of years 1 to 9999 RFC 9651 §3.3.7 has a parser support, are read and ignored", arguments: [
        "@-62135596800", "@253402214400", "@0",
    ])
    func dateBounds(date: String) throws {
        let expected = RateLimit([try ServiceLimit(policy: QuotaPolicy.Identifier("default"), availableQuota: 2, effectiveWindow: .seconds(10))])
        let expectedPolicy = RateLimitPolicy([try QuotaPolicy(QuotaPolicy.Identifier("default"), quota: 2, window: .seconds(10))])

        let actual = try RateLimit("default;a=2;t=\(date);w=10")
        let actualPolicy = try RateLimitPolicy("default;q=2;t=\(date);w=10")

        #expect(actual == expected)
        #expect(actualPolicy == expectedPolicy)
    }
}
