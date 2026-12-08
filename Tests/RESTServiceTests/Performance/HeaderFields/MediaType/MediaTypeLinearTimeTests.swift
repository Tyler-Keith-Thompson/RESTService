import RESTService
import Testing

// Timed only in an optimized build: a debug build doesn't specialize swift-parsing's generics, so
// on Linux it takes seconds however the parser is written, while what these bounds catch, a parser
// that throws per parameter, shows only in release (`just test-release`). The tests run one at a
// time: each times parsing hundreds of thousands of bytes, and run side by side they slow one
// another several times over, enough to fail a bound on a busy machine.
@Suite("Media type fields parse long input in linear time", .serialized, .timeLimit(.minutes(1)))
struct MediaTypeLinearTimeTests {
    // Every parameter value is a token, the case a quoted-string tried first would fail on, and
    // every parameter is followed by another, so the parameter loop's lookahead runs once per
    // parameter. Names are distinct, as RFC 6838 §4.3 makes a repeated one an error, so the value
    // is valid and the check for repeated names runs over all of them.
    @Test("Content-Type of text/plain and 100,000 token-valued parameters parses in under 300 ms", .disabled(if: _isDebugAssertConfiguration(), "Timed only in an optimized build"))
    func manyParametersDuration() throws {
        // The fastest of several runs keeps a busy machine from failing it.
        let expectedCount: Int = 100_000
        let runs: Int = 5
        // About 55 ms in release on an M-series Mac; a thrown failure per parameter took 760 ms
        // there, and takes seconds on Linux.
        let maximumDuration: Duration = .milliseconds(300)
        let value: String = "text/plain" + (0 ..< expectedCount).map { ";a\($0)=b" }.joined()
        // Elapsed time is what this test measures, not something it waits on, so it reads
        // ContinuousClock directly rather than a clock registered on Container.
        let clock = ContinuousClock()
        func parse(_ value: String) {
            _ = try? MediaType(value)
        }
        let actualCount = try MediaType(value).parameters.count

        let durations = (0 ..< runs).map { _ in clock.measure { parse(value) } }

        let actual = try #require(durations.min())
        #expect(actualCount == expectedCount)
        #expect(actual < maximumDuration, "100,000 parameters took \(actual)")
    }

    // Every parameter value is a quoted-string, whose closing quote a quoted-string that ended its
    // content on a thrown failure would pay for once per parameter.
    @Test("Content-Type of text/plain and 100,000 quoted parameters parses in under 300 ms", .disabled(if: _isDebugAssertConfiguration(), "Timed only in an optimized build"))
    func manyQuotedParametersDuration() throws {
        // The fastest of several runs keeps a busy machine from failing it.
        let expectedCount: Int = 100_000
        let runs: Int = 5
        // About 65 ms in release on an M-series Mac and on Linux; a thrown failure per
        // quoted-string took 510 ms on the Mac and 2.9 seconds on Linux.
        let maximumDuration: Duration = .milliseconds(300)
        let value: String = "text/plain" + (0 ..< expectedCount).map { ";a\($0)=\"b\"" }.joined()
        // Elapsed time is what this test measures, so it reads ContinuousClock directly.
        let clock = ContinuousClock()
        func parse(_ value: String) {
            _ = try? MediaType(value)
        }
        let actualCount = try MediaType(value).parameters.count

        let durations = (0 ..< runs).map { _ in clock.measure { parse(value) } }

        let actual = try #require(durations.min())
        #expect(actualCount == expectedCount)
        #expect(actual < maximumDuration, "100,000 quoted parameters took \(actual)")
    }

    // Each `;` has no parameter after it, so every one runs the loop's lookahead and finds no
    // token character; a loop that ended each item on a thrown failure would pay a throw per `;`.
    @Test("Content-Type of text/plain and 100,000 bare semicolons parses in under 100 ms", .disabled(if: _isDebugAssertConfiguration(), "Timed only in an optimized build"))
    func emptyParametersDuration() throws {
        // The fastest of several runs keeps a busy machine from failing it.
        let runs: Int = 5
        // About 10 ms in release on an M-series Mac; a thrown failure per `;` took 300 ms there,
        // and takes seconds on Linux.
        let maximumDuration: Duration = .milliseconds(100)
        let value: String = "text/plain" + String(repeating: ";", count: 100_000)
        let expected: MediaType = try MediaType(type: "text", subtype: "plain")
        // Elapsed time is what this test measures, so it reads ContinuousClock directly.
        let clock = ContinuousClock()
        func parse(_ value: String) {
            _ = try? MediaType(value)
        }
        let parsed = try MediaType(value)

        let durations = (0 ..< runs).map { _ in clock.measure { parse(value) } }

        let actual = try #require(durations.min())
        #expect(parsed == expected)
        #expect(actual < maximumDuration, "100,000 semicolons took \(actual)")
    }

    // Every media type ends where no `;` follows its last parameter, which a `Many` would find by
    // a thrown failure, once per media type.
    @Test("Accept-Patch of 20,000 media types with token-valued parameters parses in under 300 ms", .disabled(if: _isDebugAssertConfiguration(), "Timed only in an optimized build"))
    func manyMediaTypesDuration() throws {
        // The fastest of several runs keeps a busy machine from failing it.
        let expectedCount: Int = 20_000
        let element: String = "application/merge-patch+json;charset=utf-8;profile=v1, "
        let runs: Int = 5
        // About 40 ms in release on an M-series Mac; a thrown failure per media type took 770 ms
        // there, and takes seconds on Linux.
        let maximumDuration: Duration = .milliseconds(300)
        let value: String = String(repeating: element, count: expectedCount)
        // Elapsed time is what this test measures, so it reads ContinuousClock directly.
        let clock = ContinuousClock()
        func parse(_ value: String) {
            _ = try? AcceptPatch(value)
        }
        let actualCount = try AcceptPatch(value).mediaTypes.count

        let durations = (0 ..< runs).map { _ in clock.measure { parse(value) } }

        let actual = try #require(durations.min())
        #expect(actualCount == expectedCount)
        #expect(actual < maximumDuration, "20,000 media types took \(actual)")
    }

    // The parameters are keyed by name to compare, rather than each one searched for on the other
    // side, which for 100,000 parameters would be ten billion comparisons.
    @Test("Two media types of 100,000 parameters in opposite orders compare equal in under half a second", .disabled(if: _isDebugAssertConfiguration(), "Timed only in an optimized build"))
    func equalityDuration() throws {
        // The fastest of several runs keeps a busy machine from failing it.
        let count: Int = 100_000
        let runs: Int = 5
        // About 65 ms in release on an M-series Mac.
        let maximumDuration: Duration = .milliseconds(500)
        let parameters: [MediaType.Parameter] = try (0 ..< count).map { try MediaType.Parameter(name: "a\($0)", value: "b") }
        let lhs: MediaType = try MediaType(type: "text", subtype: "plain", parameters: parameters)
        let rhs: MediaType = try MediaType(type: "text", subtype: "plain", parameters: parameters.reversed())
        // Elapsed time is what this test measures, so it reads ContinuousClock directly.
        let clock = ContinuousClock()
        // Every run's answer is kept, so the comparison can't be optimized away.
        var everyRunEqual = true

        let durations = (0 ..< runs).map { _ in clock.measure { everyRunEqual = everyRunEqual && lhs == rhs } }

        let actual = try #require(durations.min())
        #expect(everyRunEqual)
        #expect(actual < maximumDuration, "Comparing took \(actual)")
    }
}
