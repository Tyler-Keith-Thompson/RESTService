import HTTPTypes
import RESTService
import Testing

// The tests run one at a time: run side by side, the timed parses slow one another several times
// over, enough to fail a bound on a busy machine.
@Suite("Authorization parses hostile input in linear time", .serialized, .timeLimit(.minutes(1)))
struct AuthorizationLinearTimeTests {
    // The token68 is letters, then padding, then an `x` no token68 may hold after padding: the
    // token68 alternative reads the whole run before giving way, and the auth-param alternative
    // reads it again as a name followed by `=`, so this is the input where both read the most.
    @Test("Basic credentials of 16 KB of token68 characters and then x fail in linear time: sixteen times the characters take less than 64 times as long", .disabled(if: _isDebugAssertConfiguration(), "Timed only in an optimized build"))
    func token68ThenStrayByte() throws {
        let length: Int = 1 << 14
        let scheme: String = "Basic "
        let letter: String = "a"
        let padding: String = "="
        let strayByte: String = "x"
        let runs: Int = 15
        let maximumRatio: Double = 64
        let value: String = scheme + String(repeating: letter, count: length / 2) + String(repeating: padding, count: length / 2) + strayByte
        let largerValue: String = scheme + String(repeating: letter, count: 8 * length) + String(repeating: padding, count: 8 * length) + strayByte
        let fields = HTTPFields([HTTPField(name: .authorization, value: value)])
        let largerFields = HTTPFields([HTTPField(name: .authorization, value: largerValue)])
        // Elapsed time is what this test measures, not something it waits on, so it reads
        // ContinuousClock directly rather than a clock registered on Container.
        let clock = ContinuousClock()
        func parse(_ fields: HTTPFields) {
            _ = try? fields.value(Authorization.self)
        }
        parse(fields)
        parse(largerFields)

        // Each round times both sizes back to back, so a burst of load from elsewhere slows both
        // sizes' runs alike rather than one size's, and the fastest of each still escapes it.
        // The larger input is sixteen times the smaller: a linear parse takes about 16 times as long,
        // a quadratic one about 256, and 64, their geometric mean, leaves a factor of 4 either way.
        // The larger input stays at 256 KB, which held steady on a busy Linux host while 1 MB inputs
        // swung by up to four times; steps of two and four times up to 1 MB both proved too narrow
        // (a CI runner hit 3.07 against 3, a busy Linux host 16 against 8). A least-squares fit over
        // several sizes is more machinery than the job needs. Fifteen runs cost little at these sizes
        // and give each size's fastest run more chances to land between bursts.
        let rounds = (0 ..< runs).map { _ in (clock.measure { parse(fields) }, clock.measure { parse(largerFields) }) }
        let durations = rounds.map(\.0)
        let largerDurations = rounds.map(\.1)

        let fastest = try #require(durations.min())
        let largerFastest = try #require(largerDurations.min())
        let actual: Double = largerFastest / fastest
        #expect(actual < maximumRatio, "Ratio \(actual): 16 KB took \(fastest), 256 KB took \(largerFastest)")
    }

    // Half the auth-params have a token value and half a quoted-string, the two cases a
    // quoted-string tried before a token, or one that ended its content on a thrown failure, would
    // pay a throw for.
    @Test("Authorization of a scheme and 20,000 auth-params parses in under 200 ms", .disabled(if: _isDebugAssertConfiguration(), "Timed only in an optimized build"))
    func manyParametersDuration() throws {
        // The fastest of several runs keeps a busy machine from failing it.
        let expectedCount: Int = 20_000
        let runs: Int = 5
        // About 14 ms in release on an M-series Mac and on Linux, and under 150 ms with the other
        // timing tests running beside it on Linux; a thrown failure per token-valued auth-param and
        // per quoted-string took 76 ms on the Mac and 400 ms on Linux, where the bound is set to
        // catch it.
        let maximumDuration: Duration = .milliseconds(200)
        func parameter(_ index: Int) -> String {
            index.isMultiple(of: 2) ? "a\(index)=b" : "a\(index)=\"b\""
        }
        let value: String = "Digest " + (0 ..< expectedCount).map(parameter).joined(separator: ", ")
        // Elapsed time is what this test measures, not something it waits on, so it reads
        // ContinuousClock directly rather than a clock registered on Container.
        let clock = ContinuousClock()
        func parse(_ value: String) {
            _ = try? Authorization(value)
        }
        let actualCount = try Authorization(value).credentials.parameters.count

        let durations = (0 ..< runs).map { _ in clock.measure { parse(value) } }

        let actual = try #require(durations.min())
        #expect(actualCount == expectedCount)
        #expect(actual < maximumDuration, "20,000 auth-params took \(actual)")
    }

    // Each comma after the first auth-param starts an empty list element, which a list that read
    // an optional auth-param after every comma would find by a thrown failure, once per comma.
    @Test("Authorization of a scheme, an auth-param and 100,000 empty list elements parses in under 100 ms", .disabled(if: _isDebugAssertConfiguration(), "Timed only in an optimized build"))
    func emptyElementsDuration() throws {
        // The fastest of several runs keeps a busy machine from failing it.
        let runs: Int = 5
        // About 11 ms in release on an M-series Mac and on Linux; a thrown failure per comma took
        // 460 ms on the Mac and 2.7 seconds on Linux.
        let maximumDuration: Duration = .milliseconds(100)
        let value: String = "Digest realm=a" + String(repeating: ",", count: 100_000)
        let expected: Credentials = try Credentials(scheme: "Digest", parameters: [AuthenticationParameter(name: "realm", value: "a")])
        // Elapsed time is what this test measures, not something it waits on, so it reads
        // ContinuousClock directly rather than a clock registered on Container.
        let clock = ContinuousClock()
        func parse(_ value: String) {
            _ = try? Authorization(value)
        }
        let parsed = try Authorization(value).credentials

        let durations = (0 ..< runs).map { _ in clock.measure { parse(value) } }

        let actual = try #require(durations.min())
        #expect(parsed == expected)
        #expect(actual < maximumDuration, "100,000 empty elements took \(actual)")
    }
}
