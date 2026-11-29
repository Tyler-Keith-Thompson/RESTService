import HTTPTypes
import RESTService
import Testing

@Suite("Cache-Control parses hostile input in linear time", .timeLimit(.minutes(1)))
struct CacheControlLinearTimeTests {
    @Test("A Cache-Control of 16 KiB of commas parses in linear time: twice the commas take less than three times as long")
    func commas() throws {
        // Each empty list element costs microseconds where other bytes cost nanoseconds, so 1 MB
        // of commas would take seconds a run and overrun the time limit; 16 KiB still takes tens of
        // milliseconds in release, and well inside the limit in debug on Linux.
        let length: Int = 1 << 14
        let comma: String = ","
        let runs: Int = 5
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

        let durations = (0 ..< runs).map { _ in clock.measure { parse(fields) } }
        let doubledDurations = (0 ..< runs).map { _ in clock.measure { parse(doubledFields) } }

        let fastest = try #require(durations.min())
        let doubledFastest = try #require(doubledDurations.min())
        let actual: Double = doubledFastest / fastest
        #expect(actual < maximumRatio, "Ratio \(actual): 16 KiB took \(fastest), 32 KiB took \(doubledFastest)")
    }
}
