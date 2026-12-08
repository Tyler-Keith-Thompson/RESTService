import RESTService
import Testing

@Suite("Content negotiation fields parse long input in linear time", .timeLimit(.minutes(1)))
struct ContentNegotiationLinearTimeTests {
    // Every element ends in a weight and is followed by another, so each one runs the weight's
    // lookahead past its OWS and the list's separator; a parse that read the rest of the field
    // again for either would be quadratic.
    @Test("Accept-Encoding of 16 KB of weighted codings parses in linear time: sixteen times the elements take less than 64 times as long", .disabled(if: _isDebugAssertConfiguration(), "Timed only in an optimized build"))
    func weightedCodings() throws {
        let length: Int = 1 << 14
        let element: String = "gzip ; q=0.5 , "
        let runs: Int = 15
        let maximumRatio: Double = 64
        let value: String = String(repeating: element, count: length / element.utf8.count)
        let largerValue: String = String(repeating: element, count: 16 * length / element.utf8.count)
        // Elapsed time is what this test measures, not something it waits on, so it reads
        // ContinuousClock directly rather than a clock registered on Container.
        let clock = ContinuousClock()
        func parse(_ value: String) {
            _ = try? AcceptEncoding(value)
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

    // A media range's parameters and weight are read in one loop, and the parameter names are
    // checked for repeats; a check that compared every pair would be quadratic in the parameters.
    @Test("Accept of one media range with 16 KB of parameters parses in linear time: sixteen times the parameters take less than 64 times as long", .disabled(if: _isDebugAssertConfiguration(), "Timed only in an optimized build"))
    func manyParameters() throws {
        let length: Int = 1 << 14
        let runs: Int = 15
        let maximumRatio: Double = 64
        // Distinct names, so the value is valid and every parameter is kept.
        func value(parameters: Int) -> String {
            "text/html" + (0 ..< parameters).map { ";p\($0)=v" }.joined() + ";q=0.5"
        }
        let smaller: String = value(parameters: length / 8)
        let larger: String = value(parameters: 16 * length / 8)
        // Elapsed time is what this test measures, so it reads ContinuousClock directly.
        let clock = ContinuousClock()
        func parse(_ value: String) {
            _ = try? Accept(value)
        }
        parse(smaller)
        parse(larger)

        // As in weightedCodings: both sizes each round, sixteen times apart, bound 64.
        let rounds = (0 ..< runs).map { _ in (clock.measure { parse(smaller) }, clock.measure { parse(larger) }) }
        let fastest = try #require(rounds.map(\.0).min())
        let largerFastest = try #require(rounds.map(\.1).min())

        let actual: Double = largerFastest / fastest
        #expect(actual < maximumRatio, "Ratio \(actual): the smaller took \(fastest), the larger \(largerFastest)")
    }

    // Each language range's subtags are read up to eight characters at a time, and each element
    // runs the weight's lookahead; a parse that read the rest of the field again for either would
    // be quadratic.
    @Test("Accept-Language of 16 KB of language ranges parses in linear time: sixteen times the elements take less than 64 times as long", .disabled(if: _isDebugAssertConfiguration(), "Timed only in an optimized build"))
    func languageRanges() throws {
        let length: Int = 1 << 14
        let element: String = "zh-Hant-TW;q=0.5, "
        let runs: Int = 15
        let maximumRatio: Double = 64
        let value: String = String(repeating: element, count: length / element.utf8.count)
        let largerValue: String = String(repeating: element, count: 16 * length / element.utf8.count)
        // Elapsed time is what this test measures, so it reads ContinuousClock directly.
        let clock = ContinuousClock()
        func parse(_ value: String) {
            _ = try? AcceptLanguage(value)
        }
        parse(value)
        parse(largerValue)

        // As in weightedCodings: both sizes each round, sixteen times apart, bound 64.
        let rounds = (0 ..< runs).map { _ in (clock.measure { parse(value) }, clock.measure { parse(largerValue) }) }
        let fastest = try #require(rounds.map(\.0).min())
        let largerFastest = try #require(rounds.map(\.1).min())

        let actual: Double = largerFastest / fastest
        #expect(actual < maximumRatio, "Ratio \(actual): 16 KB took \(fastest), 256 KB took \(largerFastest)")
    }

    // Timed only in an optimized build: a debug build doesn't specialize swift-parsing's generics,
    // so on Linux it takes seconds however the parser is written, while what this bound catches,
    // a parser that throws per element, shows only in release (`just test-release`).
    @Test("Accept-Encoding of 256 KB of weighted codings parses in under two seconds", .disabled(if: _isDebugAssertConfiguration(), "Timed only in an optimized build"))
    func weightedCodingsDuration() throws {
        // About 40 ms in release; a thrown failure per element takes seconds on Linux. The fastest
        // of several runs keeps a busy machine from failing it.
        let length: Int = 1 << 18
        let element: String = "gzip;q=0.5, "
        let runs: Int = 5
        let maximumDuration: Duration = .seconds(2)
        let value: String = String(repeating: element, count: length / element.utf8.count)
        // Elapsed time is what this test measures, so it reads ContinuousClock directly.
        let clock = ContinuousClock()
        func parse(_ value: String) {
            _ = try? AcceptEncoding(value)
        }
        parse(value)

        let durations = (0 ..< runs).map { _ in clock.measure { parse(value) } }

        let actual = try #require(durations.min())
        #expect(actual < maximumDuration, "256 KB took \(actual)")
    }

    // Each `;` is an empty parameter, so every one runs the parameter loop's lookahead for OWS
    // and `;`; a loop that ended each item on a thrown failure would pay a throw per byte.
    // Timed only in an optimized build: a debug build doesn't specialize swift-parsing's generics,
    // so on Linux it takes seconds however the parser is written, while what this bound catches,
    // a parser that throws per element, shows only in release (`just test-release`).
    @Test("Accept of */* and 256 KB of empty parameters parses in under two seconds", .disabled(if: _isDebugAssertConfiguration(), "Timed only in an optimized build"))
    func emptyParametersDuration() throws {
        // The fastest of several runs keeps a busy machine from failing it.
        let length: Int = 1 << 18
        let runs: Int = 5
        let maximumDuration: Duration = .seconds(2)
        let value: String = "*/*" + String(repeating: ";", count: length)
        let expectedCount: Int = 1
        // Elapsed time is what this test measures, so it reads ContinuousClock directly.
        let clock = ContinuousClock()
        func parse(_ value: String) {
            _ = try? Accept(value)
        }
        let actualCount = try Accept(value).preferences.count

        let durations = (0 ..< runs).map { _ in clock.measure { parse(value) } }

        let actual = try #require(durations.min())
        #expect(actualCount == expectedCount)
        #expect(actual < maximumDuration, "256 KB took \(actual)")
    }

    // Every parameter value is a token and every weight starts with `1`, the cases a quoted-string
    // or a `0` tried first would fail on, once per parameter.
    // Timed only in an optimized build: a debug build doesn't specialize swift-parsing's generics,
    // so on Linux it takes seconds however the parser is written, while what this bound catches,
    // a parser that throws per element, shows only in release (`just test-release`).
    @Test("Accept of 256 KB of media ranges with token-valued parameters parses in under two seconds", .disabled(if: _isDebugAssertConfiguration(), "Timed only in an optimized build"))
    func tokenParametersDuration() throws {
        // The fastest of several runs keeps a busy machine from failing it.
        let length: Int = 1 << 18
        let element: String = "text/html;level=1;charset=utf-8;q=1, "
        let runs: Int = 5
        let maximumDuration: Duration = .seconds(2)
        let expectedCount: Int = length / element.utf8.count
        let value: String = String(repeating: element, count: expectedCount)
        // Elapsed time is what this test measures, so it reads ContinuousClock directly.
        let clock = ContinuousClock()
        func parse(_ value: String) {
            _ = try? Accept(value)
        }
        let actualCount = try Accept(value).preferences.count

        let durations = (0 ..< runs).map { _ in clock.measure { parse(value) } }

        let actual = try #require(durations.min())
        #expect(actualCount == expectedCount)
        #expect(actual < maximumDuration, "256 KB took \(actual)")
    }

    // One media range with tens of thousands of distinct token-valued parameters, so the loop
    // and the check for repeated names both run once per parameter.
    // Timed only in an optimized build: a debug build doesn't specialize swift-parsing's generics,
    // so on Linux it takes seconds however the parser is written, while what this bound catches,
    // a parser that throws per element, shows only in release (`just test-release`).
    @Test("Accept of one media range with 256 KB of token-valued parameters parses in under two seconds", .disabled(if: _isDebugAssertConfiguration(), "Timed only in an optimized build"))
    func manyParametersDuration() throws {
        // The fastest of several runs keeps a busy machine from failing it.
        let length: Int = 1 << 18
        let runs: Int = 5
        let maximumDuration: Duration = .seconds(2)
        let value: String = "text/html" + (0 ..< length / 12).map { ";p\($0)=token" }.joined()
        let expectedCount: Int = length / 12
        // Elapsed time is what this test measures, so it reads ContinuousClock directly.
        let clock = ContinuousClock()
        func parse(_ value: String) {
            _ = try? Accept(value)
        }
        let preferences = try Accept(value).preferences
        let actualCount = try #require(preferences.first).mediaRange.parameters.count

        let durations = (0 ..< runs).map { _ in clock.measure { parse(value) } }

        let actual = try #require(durations.min())
        #expect(actualCount == expectedCount)
        #expect(actual < maximumDuration, "256 KB took \(actual)")
    }

    // Two-letter ranges with no subtags and no weight: every element ends where neither `-` nor
    // `;` follows, which a `Many` or an `Optionally` would find by a thrown failure.
    // Timed only in an optimized build: a debug build doesn't specialize swift-parsing's generics,
    // so on Linux it takes seconds however the parser is written, while what this bound catches,
    // a parser that throws per element, shows only in release (`just test-release`).
    @Test("Accept-Language of 256 KB of two-letter language ranges parses in under two seconds", .disabled(if: _isDebugAssertConfiguration(), "Timed only in an optimized build"))
    func languageRangesDuration() throws {
        // The fastest of several runs keeps a busy machine from failing it.
        let runs: Int = 5
        let maximumDuration: Duration = .seconds(2)
        let expectedCount: Int = 87_500
        let value: String = String(repeating: "en,", count: expectedCount)
        // Elapsed time is what this test measures, so it reads ContinuousClock directly.
        let clock = ContinuousClock()
        func parse(_ value: String) {
            _ = try? AcceptLanguage(value)
        }
        let actualCount = try AcceptLanguage(value).preferences.count

        let durations = (0 ..< runs).map { _ in clock.measure { parse(value) } }

        let actual = try #require(durations.min())
        #expect(actualCount == expectedCount)
        #expect(actual < maximumDuration, "256 KB took \(actual)")
    }

    // A subtag is read up to eight characters, so a ninth is left unread and fails the field
    // where it stands, rather than the subtag being retried at other lengths.
    // Timed only in an optimized build: a debug build doesn't specialize swift-parsing's generics,
    // so on Linux it takes seconds however the parser is written, while what this bound catches,
    // a parser that throws per element, shows only in release (`just test-release`).
    @Test("Accept-Language of 256 KB of language ranges ending in a nine-character subtag throws in under two seconds", .disabled(if: _isDebugAssertConfiguration(), "Timed only in an optimized build"))
    func nineCharacterSubtagDuration() throws {
        // The fastest of several runs keeps a busy machine from failing it.
        let length: Int = 1 << 18
        let element: String = "zh-Hant-TW;q=0.5, "
        let runs: Int = 5
        let maximumDuration: Duration = .seconds(2)
        let value: String = String(repeating: element, count: length / element.utf8.count) + "en-abcdefghi"
        // Elapsed time is what this test measures, so it reads ContinuousClock directly.
        let clock = ContinuousClock()
        func parse(_ value: String) {
            _ = try? AcceptLanguage(value)
        }
        #expect(throws: MalformedContentNegotiation()) { try AcceptLanguage(value) }

        let durations = (0 ..< runs).map { _ in clock.measure { parse(value) } }

        let actual = try #require(durations.min())
        #expect(actual < maximumDuration, "256 KB took \(actual)")
    }
}
