import HTTPTypes
import RESTService
import Testing

@Suite("Conditional request fields parse hostile input in linear time", .timeLimit(.minutes(1)))
struct ConditionalRequestsLinearTimeTests {
    @Test("An If-None-Match of 16 KB of commas parses in linear time: sixteen times the commas take less than 64 times as long", .disabled(if: _isDebugAssertConfiguration(), "Timed only in an optimized build"))
    func ifNoneMatchCommas() throws {
        // A run of empty list elements costs a byte test per comma, so 16 KB takes tens of
        // microseconds, which the clock still resolves finely enough that timer noise barely moves
        // the ratio.
        let length: Int = 1 << 14
        let comma: String = ","
        let runs: Int = 15
        let maximumRatio: Double = 64
        let fields = HTTPFields([HTTPField(name: .ifNoneMatch, value: String(repeating: comma, count: length))])
        let largerFields = HTTPFields([HTTPField(name: .ifNoneMatch, value: String(repeating: comma, count: 16 * length))])
        // Elapsed time is what this test measures, not something it waits on, so it reads
        // ContinuousClock directly rather than a clock registered on Container.
        let clock = ContinuousClock()
        func parse(_ fields: HTTPFields) {
            _ = try? fields.value(IfNoneMatch.self)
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

    @Test("An If-None-Match of 1 MB of commas parses in under 100 milliseconds")
    func ifNoneMatchCommasDuration() throws {
        // A few milliseconds in release and some tens at most in debug; the fastest of several runs
        // keeps a busy machine from failing it.
        let length: Int = 1 << 20
        let comma: String = ","
        let runs: Int = 9
        let maximumDuration: Duration = .milliseconds(100)
        let fields = HTTPFields([HTTPField(name: .ifNoneMatch, value: String(repeating: comma, count: length))])
        // Elapsed time is what this test measures, not something it waits on, so it reads
        // ContinuousClock directly rather than a clock registered on Container.
        let clock = ContinuousClock()
        func parse(_ fields: HTTPFields) {
            _ = try? fields.value(IfNoneMatch.self)
        }
        parse(fields)

        let durations = (0 ..< runs).map { _ in clock.measure { parse(fields) } }

        let actual = try #require(durations.min())
        #expect(actual < maximumDuration, "1 MB took \(actual)")
    }

    // A backslash is an etagc, so the tag closes at the third byte and the parse fails on the
    // stray quote after it: a run takes microseconds whatever the length, and the ratio stays
    // near 1, and below 64 while a change to the grammar keeps the parse linear in the run.
    @Test(#"An ETag of a quote and then 16 KB of \" pairs fails in linear time: sixteen times the pairs take less than 64 times as long"#, .disabled(if: _isDebugAssertConfiguration(), "Timed only in an optimized build"))
    func eTagEscapedQuotes() throws {
        let length: Int = 1 << 14
        let quote: String = "\""
        let escapedQuote: String = "\\\""
        let runs: Int = 15
        let maximumRatio: Double = 64
        let fields = HTTPFields([HTTPField(name: .eTag, value: quote + String(repeating: escapedQuote, count: length / 2))])
        let largerFields = HTTPFields([HTTPField(name: .eTag, value: quote + String(repeating: escapedQuote, count: 8 * length))])
        // Elapsed time is what this test measures, not something it waits on, so it reads
        // ContinuousClock directly rather than a clock registered on Container.
        let clock = ContinuousClock()
        func parse(_ fields: HTTPFields) {
            _ = try? fields.value(EntityTag.self)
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
