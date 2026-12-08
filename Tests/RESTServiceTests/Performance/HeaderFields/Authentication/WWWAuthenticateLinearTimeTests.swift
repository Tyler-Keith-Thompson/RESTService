import RESTService
import Testing

// Timed only in an optimized build: a debug build doesn't specialize swift-parsing's generics, so
// on Linux it takes seconds however the parser is written, while what these bounds catch, a parser
// that throws per list element, shows only in release (`just test-release`). The tests run one at
// a time: run side by side, the timed parses slow one another several times over, enough to fail
// a bound on a busy machine.
@Suite("WWW-Authenticate parses long input in linear time", .serialized, .timeLimit(.minutes(1)))
struct WWWAuthenticateLinearTimeTests {
    // Half the auth-params have a token value and half a quoted-string, and every one is a list
    // element that might have started a challenge, the cases an element tried as an auth-param,
    // then as a challenge, or a quoted-string tried before a token, would pay a throw for.
    @Test("WWW-Authenticate of one challenge with 20,000 auth-params parses in under 200 ms", .disabled(if: _isDebugAssertConfiguration(), "Timed only in an optimized build"))
    func manyParametersDuration() throws {
        // The fastest of several runs keeps a busy machine from failing it.
        let expectedCount: Int = 20_000
        let runs: Int = 5
        // About 17 ms in release on an M-series Mac and on Linux, and under 150 ms with the other
        // timing tests running beside it on Linux; a thrown failure per token-valued auth-param and
        // per quoted-string took 79 ms on the Mac and 420 ms on Linux, where the bound is set to
        // catch it.
        let maximumDuration: Duration = .milliseconds(200)
        func parameter(_ index: Int) -> String {
            index.isMultiple(of: 2) ? "a\(index)=b" : "a\(index)=\"b\""
        }
        let value: String = "Digest " + (0 ..< expectedCount).map(parameter).joined(separator: ", ")
        // Elapsed time is what this test measures, not something it waits on, so it reads
        // ContinuousClock directly rather than a clock registered on Container.
        let clock = ContinuousClock()
        func parse(_ value: String) {
            _ = try? WWWAuthenticate(value)
        }
        let challenges = try WWWAuthenticate(value).challenges
        let actualCount = try #require(challenges.first).parameters.count

        let durations = (0 ..< runs).map { _ in clock.measure { parse(value) } }

        let actual = try #require(durations.min())
        #expect(challenges.count == 1)
        #expect(actualCount == expectedCount)
        #expect(actual < maximumDuration, "20,000 auth-params took \(actual)")
    }

    // Each round holds a challenge whose first element is an auth-param, one with a token68, one
    // with nothing after its scheme, and one more auth-param: every way a challenge starts, each
    // of which the challenge's start read with a thrown failure on its way to the right one.
    @Test("WWW-Authenticate of 20,000 challenges parses in under 200 ms", .disabled(if: _isDebugAssertConfiguration(), "Timed only in an optimized build"))
    func manyChallengesDuration() throws {
        // The fastest of several runs keeps a busy machine from failing it.
        let rounds: Int = 5_000
        let element: String = "Basic realm=\"a\", charset=UTF-8, Negotiate YIIBhQ==, Bearer, Digest nonce=b, "
        let expectedCount: Int = 4 * rounds
        let runs: Int = 5
        // About 28 ms in release on an M-series Mac and on Linux, and about 100 ms with the other
        // timing tests running beside it on Linux; thrown failures on the way to each challenge's
        // start took 200 ms on the Mac and 1.1 seconds on Linux.
        let maximumDuration: Duration = .milliseconds(200)
        let value: String = String(repeating: element, count: rounds)
        // Elapsed time is what this test measures, not something it waits on, so it reads
        // ContinuousClock directly rather than a clock registered on Container.
        let clock = ContinuousClock()
        func parse(_ value: String) {
            _ = try? WWWAuthenticate(value)
        }
        let actualCount = try WWWAuthenticate(value).challenges.count

        let durations = (0 ..< runs).map { _ in clock.measure { parse(value) } }

        let actual = try #require(durations.min())
        #expect(actualCount == expectedCount)
        #expect(actual < maximumDuration, "20,000 challenges took \(actual)")
    }
}
