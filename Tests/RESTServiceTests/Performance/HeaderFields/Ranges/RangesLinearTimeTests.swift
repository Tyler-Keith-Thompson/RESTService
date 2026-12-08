import Foundation
import RESTService
import Testing

@Suite("Range request fields parse long input in linear time", .timeLimit(.minutes(1)))
struct RangesLinearTimeTests {
    // Every range is followed by another, so each one runs the list's separator and is split once
    // into its numbers; a parse that read the rest of the field again for either would be
    // quadratic.
    @Test("Range of 16 KB of ranges parses in linear time: sixteen times the ranges take less than 64 times as long", .disabled(if: _isDebugAssertConfiguration(), "Timed only in an optimized build"))
    func ranges() throws {
        let length: Int = 1 << 14
        let element: String = "500-999, -5, 7-, "
        let runs: Int = 15
        let maximumRatio: Double = 64
        let value: String = "bytes=" + String(repeating: element, count: length / element.utf8.count) + "0-1"
        let largerValue: String = "bytes=" + String(repeating: element, count: 16 * length / element.utf8.count) + "0-1"
        // Elapsed time is what this test measures, not something it waits on, so it reads
        // ContinuousClock directly rather than a clock registered on Container.
        let clock = ContinuousClock()
        func parse(_ value: String) {
            _ = try? RangesSpecifier(value)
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

    // One range of 16 KB of digits: the numbers are folded once, left to right, and the first one
    // past UInt64.max ends the fold; a fold that went back over the digits would be quadratic.
    @Test("Range of one 16 KB position fails in linear time: sixteen times the digits take less than 64 times as long", .disabled(if: _isDebugAssertConfiguration(), "Timed only in an optimized build"))
    func longPosition() throws {
        let length: Int = 1 << 14
        let runs: Int = 15
        let maximumRatio: Double = 64
        let value: String = "bytes=" + String(repeating: "9", count: length) + "-"
        let largerValue: String = "bytes=" + String(repeating: "9", count: 16 * length) + "-"
        // Elapsed time is what this test measures, so it reads ContinuousClock directly.
        let clock = ContinuousClock()
        func parse(_ value: String) {
            _ = try? RangesSpecifier(value)
        }
        #expect(throws: MalformedRangeRequestField()) { try RangesSpecifier(value) }
        parse(largerValue)

        // As in ranges: both sizes each round, sixteen times apart, bound 64.
        let rounds = (0 ..< runs).map { _ in (clock.measure { parse(value) }, clock.measure { parse(largerValue) }) }
        let fastest = try #require(rounds.map(\.0).min())
        let largerFastest = try #require(rounds.map(\.1).min())

        let actual: Double = largerFastest / fastest
        #expect(actual < maximumRatio, "Ratio \(actual): 16 KB took \(fastest), 256 KB took \(largerFastest)")
    }

    @Test("Accept-Ranges of 16 KB of units parses in linear time: sixteen times the units take less than 64 times as long", .disabled(if: _isDebugAssertConfiguration(), "Timed only in an optimized build"))
    func units() throws {
        let length: Int = 1 << 14
        let element: String = "bytes , "
        let runs: Int = 15
        let maximumRatio: Double = 64
        let value: String = String(repeating: element, count: length / element.utf8.count)
        let largerValue: String = String(repeating: element, count: 16 * length / element.utf8.count)
        // Elapsed time is what this test measures, so it reads ContinuousClock directly.
        let clock = ContinuousClock()
        func parse(_ value: String) {
            _ = try? AcceptRanges(value)
        }
        parse(value)
        parse(largerValue)

        // As in ranges: both sizes each round, sixteen times apart, bound 64.
        let rounds = (0 ..< runs).map { _ in (clock.measure { parse(value) }, clock.measure { parse(largerValue) }) }
        let fastest = try #require(rounds.map(\.0).min())
        let largerFastest = try #require(rounds.map(\.1).min())

        let actual: Double = largerFastest / fastest
        #expect(actual < maximumRatio, "Ratio \(actual): 16 KB took \(fastest), 256 KB took \(largerFastest)")
    }

    // Timed only in an optimized build: a debug build doesn't specialize swift-parsing's generics,
    // so on Linux it takes seconds however the parser is written, while what this bound catches,
    // a parser that throws per element, shows only in release (`just test-release`).
    @Test("Range of 256 KB of byte ranges parses in under two seconds", .disabled(if: _isDebugAssertConfiguration(), "Timed only in an optimized build"))
    func rangesDuration() throws {
        // A thrown failure per element would take seconds on Linux. The fastest of several runs
        // keeps a busy machine from failing it.
        let length: Int = 1 << 18
        let element: String = "0-1,"
        let runs: Int = 5
        let maximumDuration: Duration = .seconds(2)
        let expectedCount: Int = length / element.utf8.count
        let value: String = "bytes=" + String(repeating: element, count: expectedCount)
        // Elapsed time is what this test measures, so it reads ContinuousClock directly.
        let clock = ContinuousClock()
        func parse(_ value: String) {
            _ = try? RangesSpecifier(value)
        }
        let actualCount = try RangesSpecifier(value).rangeSet.count

        let durations = (0 ..< runs).map { _ in clock.measure { parse(value) } }

        let actual = try #require(durations.min())
        #expect(actualCount == expectedCount)
        #expect(actual < maximumDuration, "256 KB took \(actual)")
    }

    // Other-ranges are read as a run and classified without trying an int-range first, which
    // would throw and catch a parsing error for each.
    // Timed only in an optimized build: a debug build doesn't specialize swift-parsing's generics,
    // so on Linux it takes seconds however the parser is written, while what this bound catches,
    // a parser that throws per element, shows only in release (`just test-release`).
    @Test("Range of 256 KB of other-ranges parses in under two seconds", .disabled(if: _isDebugAssertConfiguration(), "Timed only in an optimized build"))
    func otherRangesDuration() throws {
        // The fastest of several runs keeps a busy machine from failing it.
        let length: Int = 1 << 18
        let element: String = "a,1x,"
        let runs: Int = 5
        let maximumDuration: Duration = .seconds(2)
        let expectedCount: Int = 2 * (length / element.utf8.count)
        let value: String = "items=" + String(repeating: element, count: length / element.utf8.count)
        // Elapsed time is what this test measures, so it reads ContinuousClock directly.
        let clock = ContinuousClock()
        func parse(_ value: String) {
            _ = try? RangesSpecifier(value)
        }
        let actualCount = try RangesSpecifier(value).rangeSet.count

        let durations = (0 ..< runs).map { _ in clock.measure { parse(value) } }

        let actual = try #require(durations.min())
        #expect(actualCount == expectedCount)
        #expect(actual < maximumDuration, "256 KB took \(actual)")
    }

    // Timed only in an optimized build: a debug build doesn't specialize swift-parsing's generics,
    // so on Linux it takes seconds however the parser is written, while what this bound catches,
    // a parser that throws per element, shows only in release (`just test-release`).
    @Test("Accept-Ranges of 256 KB of units parses in under two seconds", .disabled(if: _isDebugAssertConfiguration(), "Timed only in an optimized build"))
    func unitsDuration() throws {
        // The fastest of several runs keeps a busy machine from failing it.
        let length: Int = 1 << 18
        let element: String = "bytes,"
        let runs: Int = 5
        let maximumDuration: Duration = .seconds(2)
        let expectedCount: Int = length / element.utf8.count
        let value: String = String(repeating: element, count: expectedCount)
        // Elapsed time is what this test measures, so it reads ContinuousClock directly.
        let clock = ContinuousClock()
        func parse(_ value: String) {
            _ = try? AcceptRanges(value)
        }
        let actualCount = try AcceptRanges(value).units.count

        let durations = (0 ..< runs).map { _ in clock.measure { parse(value) } }

        let actual = try #require(durations.min())
        #expect(actualCount == expectedCount)
        #expect(actual < maximumDuration, "256 KB took \(actual)")
    }
}
