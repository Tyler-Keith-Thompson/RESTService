import HTTPTypes
import RESTService
import Testing

@Suite("Cache-Control parses hostile input in linear time", .timeLimit(.minutes(1)))
struct CacheControlLinearTimeTests {
    @Test("A Cache-Control of 1 MB of commas parses in linear time: twice the commas take less than three times as long")
    func commas() throws {
        // A run of empty list elements costs a byte test per comma, so 1 MB takes a few
        // milliseconds, long enough that timer noise and scheduling barely move the ratio.
        let length: Int = 1 << 20
        let comma: String = ","
        let runs: Int = 9
        let maximumRatio: Double = 3
        let fields = HTTPFields([HTTPField(name: .cacheControl, value: String(repeating: comma, count: length))])
        let doubledFields = HTTPFields([HTTPField(name: .cacheControl, value: String(repeating: comma, count: 2 * length))])
        // Elapsed time is what this test measures, not something it waits on, so it reads
        // ContinuousClock directly rather than a clock registered on Container.
        let clock = ContinuousClock()
        func parse(_ fields: HTTPFields) {
            _ = try? fields.value(CacheControl.self)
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

    @Test("A Cache-Control of 1 MB of commas parses in under 100 milliseconds")
    func commasDuration() throws {
        // A few milliseconds in release and some tens at most in debug; the fastest of several runs
        // keeps a busy machine from failing it.
        let length: Int = 1 << 20
        let comma: String = ","
        let runs: Int = 9
        let maximumDuration: Duration = .milliseconds(100)
        let fields = HTTPFields([HTTPField(name: .cacheControl, value: String(repeating: comma, count: length))])
        // Elapsed time is what this test measures, not something it waits on, so it reads
        // ContinuousClock directly rather than a clock registered on Container.
        let clock = ContinuousClock()
        func parse(_ fields: HTTPFields) {
            _ = try? fields.value(CacheControl.self)
        }
        parse(fields)

        let durations = (0 ..< runs).map { _ in clock.measure { parse(fields) } }

        let actual = try #require(durations.min())
        #expect(actual < maximumDuration, "1 MB took \(actual)")
    }
}
