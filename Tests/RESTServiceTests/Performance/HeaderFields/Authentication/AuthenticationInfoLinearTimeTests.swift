import RESTService
import Testing

// Timed only in an optimized build: a debug build doesn't specialize swift-parsing's generics, so
// on Linux it takes seconds however the parser is written, while what this bound catches, a parser
// that throws per auth-param, shows only in release (`just test-release`).
@Suite("Authentication-Info parses long input in linear time", .timeLimit(.minutes(1)))
struct AuthenticationInfoLinearTimeTests {
    // Half the auth-params have a token value and half a quoted-string, the two cases a
    // quoted-string tried before a token, or one that ended its content on a thrown failure, would
    // pay a throw for.
    @Test("Authentication-Info of 20,000 auth-params parses in under 200 ms", .disabled(if: _isDebugAssertConfiguration(), "Timed only in an optimized build"))
    func manyParametersDuration() throws {
        // The fastest of several runs keeps a busy machine from failing it.
        let expectedCount: Int = 20_000
        let runs: Int = 5
        // About 13 ms in release on an M-series Mac and on Linux, and under 150 ms with the other
        // timing tests running beside it on Linux; a thrown failure per token-valued auth-param and
        // per quoted-string took 74 ms on the Mac and 360 ms on Linux, where the bound is set to
        // catch it.
        let maximumDuration: Duration = .milliseconds(200)
        func parameter(_ index: Int) -> String {
            index.isMultiple(of: 2) ? "a\(index)=b" : "a\(index)=\"b\""
        }
        let value: String = (0 ..< expectedCount).map(parameter).joined(separator: ", ")
        // Elapsed time is what this test measures, not something it waits on, so it reads
        // ContinuousClock directly rather than a clock registered on Container.
        let clock = ContinuousClock()
        func parse(_ value: String) {
            _ = try? AuthenticationInfo(value)
        }
        let actualCount = try AuthenticationInfo(value).parameters.count

        let durations = (0 ..< runs).map { _ in clock.measure { parse(value) } }

        let actual = try #require(durations.min())
        #expect(actualCount == expectedCount)
        #expect(actual < maximumDuration, "20,000 auth-params took \(actual)")
    }
}
