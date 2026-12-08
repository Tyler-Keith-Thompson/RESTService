import RESTService
import Testing

@Suite("RateLimit parses long input in linear time", .timeLimit(.minutes(1)))
struct RateLimitLinearTimeTests {
    // A String of escapes is where the Byte Sequence scan reads the most per byte: each `\"` and
    // `\\` is a two-byte step, and a String that read its escapes again on each one would be
    // quadratic.
    @Test("RateLimit with a 16 KB String parameter of escapes parses in linear time: sixteen times the characters take less than 64 times as long", .disabled(if: _isDebugAssertConfiguration(), "Timed only in an optimized build"))
    func escapedString() throws {
        let length: Int = 1 << 14
        let prefix: String = #""day";a=1;b=""#
        let escapes: String = #"\"\\"#
        let suffix: String = #"""#
        let runs: Int = 15
        let maximumRatio: Double = 64
        let value: String = prefix + String(repeating: escapes, count: length / 4) + suffix
        let largerValue: String = prefix + String(repeating: escapes, count: 4 * length) + suffix
        // Elapsed time is what this test measures, not something it waits on, so it reads
        // ContinuousClock directly rather than a clock registered on Container.
        let clock = ContinuousClock()
        func parse(_ value: String) {
            _ = try? RateLimit(value)
        }
        parse(value)
        parse(largerValue)

        // Each round times both sizes back to back, so a burst of load from elsewhere slows both
        // alike. The larger input is sixteen times the smaller: a linear parse takes about 16
        // times as long, a quadratic one about 256, and 64, their geometric mean, leaves a factor
        // of 4 either way.
        let rounds = (0 ..< runs).map { _ in (clock.measure { parse(value) }, clock.measure { parse(largerValue) }) }
        let fastest = try #require(rounds.map(\.0).min())
        let largerFastest = try #require(rounds.map(\.1).min())

        let actual: Double = largerFastest / fastest
        #expect(actual < maximumRatio, "Ratio \(actual): 16 KB took \(fastest), 256 KB took \(largerFastest)")
    }

    // A token's later characters may be `:`, so a scan that took each one for a Byte Sequence's
    // start would try, and fail, to read one at every other byte.
    @Test("RateLimit with a 16 KB Token parameter of a: pairs parses in linear time: sixteen times the characters take less than 64 times as long", .disabled(if: _isDebugAssertConfiguration(), "Timed only in an optimized build"))
    func tokenOfColons() throws {
        let length: Int = 1 << 14
        let prefix: String = #""day";a=1;b=x"#
        let pair: String = "a:"
        let runs: Int = 15
        let maximumRatio: Double = 64
        let value: String = prefix + String(repeating: pair, count: length / 2)
        let largerValue: String = prefix + String(repeating: pair, count: 8 * length)
        // Elapsed time is what this test measures, so it reads ContinuousClock directly.
        let clock = ContinuousClock()
        func parse(_ value: String) {
            _ = try? RateLimit(value)
        }
        parse(value)
        parse(largerValue)

        // As in escapedString: both sizes each round, sixteen times apart, bound 64.
        let rounds = (0 ..< runs).map { _ in (clock.measure { parse(value) }, clock.measure { parse(largerValue) }) }
        let fastest = try #require(rounds.map(\.0).min())
        let largerFastest = try #require(rounds.map(\.1).min())

        let actual: Double = largerFastest / fastest
        #expect(actual < maximumRatio, "Ratio \(actual): 16 KB took \(fastest), 256 KB took \(largerFastest)")
    }

    // Every parameter holds a Byte Sequence to decode, so the scan decodes once per parameter.
    @Test("RateLimit with about 16 KB of Byte Sequence parameters parses in linear time: sixteen times the parameters take less than 64 times as long", .disabled(if: _isDebugAssertConfiguration(), "Timed only in an optimized build"))
    func manyByteSequences() throws {
        let count: Int = (1 << 14) / 10
        let prefix: String = #""day";a=1"#
        let parameter: String = ";k=:YQ==:"
        let runs: Int = 15
        let maximumRatio: Double = 64
        let value: String = prefix + String(repeating: parameter, count: count)
        let largerValue: String = prefix + String(repeating: parameter, count: 16 * count)
        // Elapsed time is what this test measures, so it reads ContinuousClock directly.
        let clock = ContinuousClock()
        func parse(_ value: String) {
            _ = try? RateLimit(value)
        }
        parse(value)
        parse(largerValue)

        // As in escapedString: both sizes each round, sixteen times apart, bound 64.
        let rounds = (0 ..< runs).map { _ in (clock.measure { parse(value) }, clock.measure { parse(largerValue) }) }
        let fastest = try #require(rounds.map(\.0).min())
        let largerFastest = try #require(rounds.map(\.1).min())

        let actual: Double = largerFastest / fastest
        #expect(actual < maximumRatio, "Ratio \(actual): 16 KB took \(fastest), 256 KB took \(largerFastest)")
    }
}
