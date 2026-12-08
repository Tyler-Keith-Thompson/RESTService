import Foundation
import RESTService
import Testing

@Suite("Message context fields parse long input in linear time", .timeLimit(.minutes(1)))
struct ContextLinearTimeTests {
    // Every product is followed by another, so each one runs the look past the whitespace for
    // the next; a parse that read the rest of the field again for either would be quadratic.
    @Test("User-Agent of 16 KB of products parses in linear time: sixteen times the products take less than 64 times as long", .disabled(if: _isDebugAssertConfiguration(), "Timed only in an optimized build"))
    func products() throws {
        let length: Int = 1 << 14
        let element: String = " libwww/2.17b3"
        let runs: Int = 15
        let maximumRatio: Double = 64
        let value: String = "a" + String(repeating: element, count: length / element.utf8.count)
        let largerValue: String = "a" + String(repeating: element, count: 16 * length / element.utf8.count)
        // Elapsed time is what this test measures, not something it waits on, so it reads
        // ContinuousClock directly rather than a clock registered on Container.
        let clock = ContinuousClock()
        func parse(_ value: String) {
            _ = try? UserAgent(value)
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

    // Comments nested 32 deep, the most a comment may, one after another: each nested comment's
    // text is copied into the one around it, at most 32 times per byte, so the parse stays
    // linear in the field however many comments it holds.
    @Test("User-Agent of 16 KB of comments nested 32 deep parses in linear time: sixteen times the comments take less than 64 times as long", .disabled(if: _isDebugAssertConfiguration(), "Timed only in an optimized build"))
    func nestedComments() throws {
        let length: Int = 1 << 14
        let element: String = " " + String(repeating: "(", count: 32) + "x" + String(repeating: ")", count: 32)
        let runs: Int = 15
        let maximumRatio: Double = 64
        let value: String = "a" + String(repeating: element, count: length / element.utf8.count)
        let largerValue: String = "a" + String(repeating: element, count: 16 * length / element.utf8.count)
        // Elapsed time is what this test measures, so it reads ContinuousClock directly.
        let clock = ContinuousClock()
        func parse(_ value: String) {
            _ = try? UserAgent(value)
        }
        parse(value)
        parse(largerValue)

        // As in products: both sizes each round, sixteen times apart, bound 64.
        let rounds = (0 ..< runs).map { _ in (clock.measure { parse(value) }, clock.measure { parse(largerValue) }) }
        let fastest = try #require(rounds.map(\.0).min())
        let largerFastest = try #require(rounds.map(\.1).min())

        let actual: Double = largerFastest / fastest
        #expect(actual < maximumRatio, "Ratio \(actual): 16 KB took \(fastest), 256 KB took \(largerFastest)")
    }

    // A display name of many words and a local part of many atoms: each word, period and run of
    // whitespace is one lexical token, read once, and the addr-spec's words read once more.
    @Test("From of a 16 KB display name and local part parses in linear time: sixteen times the words take less than 64 times as long", .disabled(if: _isDebugAssertConfiguration(), "Timed only in an optimized build"))
    func mailbox() throws {
        let length: Int = 1 << 14
        let runs: Int = 15
        let maximumRatio: Double = 64
        func value(words: Int) -> String {
            String(repeating: "John Q. ", count: words) + "<" + String(repeating: "a.", count: words) + "b@example.org>"
        }
        let smaller: String = value(words: length / 10)
        let larger: String = value(words: 16 * length / 10)
        // Elapsed time is what this test measures, so it reads ContinuousClock directly.
        let clock = ContinuousClock()
        func parse(_ value: String) {
            _ = try? From(value)
        }
        parse(smaller)
        parse(larger)

        // As in products: both sizes each round, sixteen times apart, bound 64.
        let rounds = (0 ..< runs).map { _ in (clock.measure { parse(smaller) }, clock.measure { parse(larger) }) }
        let fastest = try #require(rounds.map(\.0).min())
        let largerFastest = try #require(rounds.map(\.1).min())

        let actual: Double = largerFastest / fastest
        #expect(actual < maximumRatio, "Ratio \(actual): the smaller took \(fastest), the larger \(largerFastest)")
    }

    // Timed only in an optimized build: a debug build doesn't specialize swift-parsing's generics,
    // so on Linux it takes seconds however the parser is written, while what this bound catches,
    // a parser that throws per element, shows only in release (`just test-release`).
    @Test("User-Agent of 256 KB of products parses in under two seconds", .disabled(if: _isDebugAssertConfiguration(), "Timed only in an optimized build"))
    func productsDuration() throws {
        // A thrown failure per element would take seconds on Linux. The fastest of several runs
        // keeps a busy machine from failing it.
        let length: Int = 1 << 18
        let element: String = " b/1"
        let runs: Int = 5
        let maximumDuration: Duration = .seconds(2)
        let expectedCount: Int = length / element.utf8.count
        let value: String = "a" + String(repeating: element, count: expectedCount)
        // Elapsed time is what this test measures, so it reads ContinuousClock directly.
        let clock = ContinuousClock()
        func parse(_ value: String) {
            _ = try? UserAgent(value)
        }
        let actualCount = try UserAgent(value).rest.count

        let durations = (0 ..< runs).map { _ in clock.measure { parse(value) } }

        let actual = try #require(durations.min())
        #expect(actualCount == expectedCount)
        #expect(actual < maximumDuration, "256 KB took \(actual)")
    }

    // Comments nested 32 deep, each level ending where its `)` is, which a `Many` would find by
    // a thrown failure.
    // Timed only in an optimized build: a debug build doesn't specialize swift-parsing's generics,
    // so on Linux it takes seconds however the parser is written, while what this bound catches,
    // a parser that throws per element, shows only in release (`just test-release`).
    @Test("User-Agent of 256 KB of comments nested 32 deep parses in under two seconds", .disabled(if: _isDebugAssertConfiguration(), "Timed only in an optimized build"))
    func nestedCommentsDuration() throws {
        // The fastest of several runs keeps a busy machine from failing it.
        let length: Int = 1 << 18
        let element: String = " " + String(repeating: "(", count: 32) + String(repeating: ")", count: 32)
        let runs: Int = 5
        let maximumDuration: Duration = .seconds(2)
        let expectedCount: Int = length / element.utf8.count
        let value: String = "a" + String(repeating: element, count: expectedCount)
        // Elapsed time is what this test measures, so it reads ContinuousClock directly.
        let clock = ContinuousClock()
        func parse(_ value: String) {
            _ = try? UserAgent(value)
        }
        let actualCount = try UserAgent(value).rest.count

        let durations = (0 ..< runs).map { _ in clock.measure { parse(value) } }

        let actual = try #require(durations.min())
        #expect(actualCount == expectedCount)
        #expect(actual < maximumDuration, "256 KB took \(actual)")
    }

    // A comment nested one level past the limit at the end of 256 KB of valid ones fails where
    // it stands, rather than the comments before it being read again.
    // Timed only in an optimized build: a debug build doesn't specialize swift-parsing's generics,
    // so on Linux it takes seconds however the parser is written, while what this bound catches,
    // a parser that throws per element, shows only in release (`just test-release`).
    @Test("User-Agent of 256 KB of comments ending in one nested 33 deep throws in under two seconds", .disabled(if: _isDebugAssertConfiguration(), "Timed only in an optimized build"))
    func tooDeepDuration() throws {
        // The fastest of several runs keeps a busy machine from failing it.
        let length: Int = 1 << 18
        let element: String = " (x (y))"
        let runs: Int = 5
        let maximumDuration: Duration = .seconds(2)
        let value: String = "a" + String(repeating: element, count: length / element.utf8.count)
            + " " + String(repeating: "(", count: 33) + String(repeating: ")", count: 33)
        // Elapsed time is what this test measures, so it reads ContinuousClock directly.
        let clock = ContinuousClock()
        func parse(_ value: String) {
            _ = try? UserAgent(value)
        }
        #expect(throws: MalformedContextField()) { try UserAgent(value) }

        let durations = (0 ..< runs).map { _ in clock.measure { parse(value) } }

        let actual = try #require(durations.min())
        #expect(actual < maximumDuration, "256 KB took \(actual)")
    }

    // Timed only in an optimized build: a debug build doesn't specialize swift-parsing's generics,
    // so on Linux it takes seconds however the parser is written, while what this bound catches,
    // a parser that throws per element, shows only in release (`just test-release`).
    @Test("From of a 256 KB local part parses in under two seconds", .disabled(if: _isDebugAssertConfiguration(), "Timed only in an optimized build"))
    func mailboxDuration() throws {
        // The fastest of several runs keeps a busy machine from failing it.
        let length: Int = 1 << 18
        let runs: Int = 5
        let maximumDuration: Duration = .seconds(2)
        let value: String = String(repeating: "a.", count: length / 2) + "b@example.org"
        let expectedLength: Int = value.utf8.count
        // Elapsed time is what this test measures, so it reads ContinuousClock directly.
        let clock = ContinuousClock()
        func parse(_ value: String) {
            _ = try? From(value)
        }
        let actualLength = try From(value).address.utf8.count

        let durations = (0 ..< runs).map { _ in clock.measure { parse(value) } }

        let actual = try #require(durations.min())
        #expect(actualLength == expectedLength)
        #expect(actual < maximumDuration, "256 KB took \(actual)")
    }

    // Timed only in an optimized build: a debug build doesn't specialize swift-parsing's generics,
    // so on Linux it takes seconds however the parser is written, while what this bound catches,
    // a parser that throws per element, shows only in release (`just test-release`).
    @Test("Referer of a 256 KB absolute-URI parses in under two seconds", .disabled(if: _isDebugAssertConfiguration(), "Timed only in an optimized build"))
    func refererDuration() throws {
        // The fastest of several runs keeps a busy machine from failing it.
        let length: Int = 1 << 18
        let runs: Int = 5
        let maximumDuration: Duration = .seconds(2)
        let base = try #require(URL(string: "https://example.com/"))
        let prefix: String = "https://example.com/"
        let value: String = prefix + String(repeating: "a", count: length - prefix.utf8.count)
        // Elapsed time is what this test measures, so it reads ContinuousClock directly.
        let clock = ContinuousClock()
        func parse(_ value: String) {
            _ = try? Referer(value, context: base)
        }
        let actualLength = try Referer(value, context: base).reference.utf8.count

        let durations = (0 ..< runs).map { _ in clock.measure { parse(value) } }

        let actual = try #require(durations.min())
        #expect(actualLength == length)
        #expect(actual < maximumDuration, "256 KB took \(actual)")
    }
}
