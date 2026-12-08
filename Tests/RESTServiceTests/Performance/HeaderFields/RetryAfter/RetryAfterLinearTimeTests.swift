import Foundation
import HTTPTypes
import RESTService
import Testing

@Suite("Retry-After parses hostile input in linear time", .timeLimit(.minutes(1)))
struct RetryAfterLinearTimeTests {
    // A day name is read as at most nine letters, so the parse fails within the first dozen
    // bytes: a run takes microseconds whatever the length, and the ratio stays near 1, and below 64
    // while a change to the grammar keeps the parse linear in the run.
    @Test("A Retry-After of Sun and then 16 KB of letters fails in linear time: sixteen times the letters take less than 64 times as long", .disabled(if: _isDebugAssertConfiguration(), "Timed only in an optimized build"))
    func dayNameThenLetters() throws {
        let length: Int = 1 << 14
        let dayName: String = "Sun"
        let letter: String = "a"
        let runs: Int = 15
        let maximumRatio: Double = 64
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)
        let fields = HTTPFields([HTTPField(name: .retryAfter, value: dayName + String(repeating: letter, count: length))])
        let largerFields = HTTPFields([HTTPField(name: .retryAfter, value: dayName + String(repeating: letter, count: 16 * length))])
        // Elapsed time is what this test measures, not something it waits on, so it reads
        // ContinuousClock directly rather than a clock registered on Container.
        let clock = ContinuousClock()
        func parse(_ fields: HTTPFields) {
            _ = try? fields.value(RetryAfter.self, context: receivedAt)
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
