import HTTPTypes
import RESTService
import Testing

@Suite("Authorization parses hostile input in linear time", .timeLimit(.minutes(1)))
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
}
