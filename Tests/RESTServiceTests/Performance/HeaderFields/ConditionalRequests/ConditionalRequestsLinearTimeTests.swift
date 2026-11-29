import HTTPTypes
import RESTService
import Testing

@Suite("Conditional request fields parse hostile input in linear time", .timeLimit(.minutes(1)))
struct ConditionalRequestsLinearTimeTests {
    @Test("An If-None-Match of 16 KiB of commas parses in linear time: twice the commas take less than three times as long")
    func ifNoneMatchCommas() throws {
        // Each empty list element costs microseconds where other bytes cost nanoseconds, so 1 MB
        // of commas would take seconds a run and overrun the time limit; 16 KiB still takes about
        // 90 milliseconds in release, and well inside the limit in debug on Linux.
        let length: Int = 1 << 14
        let comma: String = ","
        let runs: Int = 5
        let maximumRatio: Double = 3
        let fields = HTTPFields([HTTPField(name: .ifNoneMatch, value: String(repeating: comma, count: length))])
        let doubledFields = HTTPFields([HTTPField(name: .ifNoneMatch, value: String(repeating: comma, count: 2 * length))])
        // Elapsed time is what this test measures, not something it waits on, so it reads
        // ContinuousClock directly rather than a clock registered on Container.
        let clock = ContinuousClock()
        func parse(_ fields: HTTPFields) {
            _ = try? fields.value(IfNoneMatch.self)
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

    // A backslash is an etagc, so the tag closes at the third byte and the parse fails on the
    // stray quote after it: a run takes microseconds whatever the length, and the ratio stays
    // near 1, and below 3 while a change to the grammar keeps the parse linear in the run.
    @Test(#"An ETag of a quote and then 1 MB of \" pairs fails in linear time: twice the pairs take less than three times as long"#)
    func eTagEscapedQuotes() throws {
        let length: Int = 1 << 20
        let quote: String = "\""
        let escapedQuote: String = "\\\""
        let runs: Int = 5
        let maximumRatio: Double = 3
        let fields = HTTPFields([HTTPField(name: .eTag, value: quote + String(repeating: escapedQuote, count: length / 2))])
        let doubledFields = HTTPFields([HTTPField(name: .eTag, value: quote + String(repeating: escapedQuote, count: length))])
        // Elapsed time is what this test measures, not something it waits on, so it reads
        // ContinuousClock directly rather than a clock registered on Container.
        let clock = ContinuousClock()
        func parse(_ fields: HTTPFields) {
            _ = try? fields.value(EntityTag.self)
        }
        parse(fields)
        parse(doubledFields)

        let durations = (0 ..< runs).map { _ in clock.measure { parse(fields) } }
        let doubledDurations = (0 ..< runs).map { _ in clock.measure { parse(doubledFields) } }

        let fastest = try #require(durations.min())
        let doubledFastest = try #require(doubledDurations.min())
        let actual: Double = doubledFastest / fastest
        #expect(actual < maximumRatio, "Ratio \(actual): 1 MB took \(fastest), 2 MB took \(doubledFastest)")
    }
}
