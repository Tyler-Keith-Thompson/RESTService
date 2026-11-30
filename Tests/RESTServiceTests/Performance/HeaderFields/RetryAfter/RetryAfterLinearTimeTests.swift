import Foundation
import HTTPTypes
import RESTService
import Testing

@Suite("Retry-After parses hostile input in linear time", .timeLimit(.minutes(1)))
struct RetryAfterLinearTimeTests {
    // A day name is read as at most nine letters, so the parse fails within the first dozen
    // bytes: a run takes microseconds whatever the length, and the ratio stays near 1, and below 3
    // while a change to the grammar keeps the parse linear in the run.
    @Test("A Retry-After of Sun and then 1 MB of letters fails in linear time: twice the letters take less than three times as long")
    func dayNameThenLetters() throws {
        let length: Int = 1 << 20
        let dayName: String = "Sun"
        let letter: String = "a"
        let runs: Int = 9
        let maximumRatio: Double = 3
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)
        let fields = HTTPFields([HTTPField(name: .retryAfter, value: dayName + String(repeating: letter, count: length))])
        let doubledFields = HTTPFields([HTTPField(name: .retryAfter, value: dayName + String(repeating: letter, count: 2 * length))])
        // Elapsed time is what this test measures, not something it waits on, so it reads
        // ContinuousClock directly rather than a clock registered on Container.
        let clock = ContinuousClock()
        func parse(_ fields: HTTPFields) {
            _ = try? fields.value(RetryAfter.self, context: receivedAt)
        }
        parse(fields)
        parse(doubledFields)

        // Each round times both sizes back to back, so a burst of load from elsewhere slows both
        // sizes' runs alike rather than one size's, and the fastest of each still escapes it.
        let rounds = (0 ..< runs).map { _ in (clock.measure { parse(fields) }, clock.measure { parse(doubledFields) }) }
        let durations = rounds.map(\.0)
        let doubledDurations = rounds.map(\.1)

        let fastest = try #require(durations.min())
        let doubledFastest = try #require(doubledDurations.min())
        let actual: Double = doubledFastest / fastest
        #expect(actual < maximumRatio, "Ratio \(actual): 1 MB took \(fastest), 2 MB took \(doubledFastest)")
    }
}
