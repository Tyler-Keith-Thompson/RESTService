import Foundation
import RESTService
import Testing

@Suite("Representation metadata fields parse long input in linear time", .timeLimit(.minutes(1)))
struct RepresentationMetadataLinearTimeTests {
    // Every coding is followed by another, so each one runs the list's separator; a parse that
    // read the rest of the field again for either would be quadratic.
    @Test("Content-Encoding of 16 KB of codings parses in linear time: sixteen times the codings take less than 64 times as long", .disabled(if: _isDebugAssertConfiguration(), "Timed only in an optimized build"))
    func codings() throws {
        let length: Int = 1 << 14
        let element: String = "x-gzip , "
        let runs: Int = 15
        let maximumRatio: Double = 64
        let value: String = String(repeating: element, count: length / element.utf8.count)
        let largerValue: String = String(repeating: element, count: 16 * length / element.utf8.count)
        // Elapsed time is what this test measures, not something it waits on, so it reads
        // ContinuousClock directly rather than a clock registered on Container.
        let clock = ContinuousClock()
        func parse(_ value: String) {
            _ = try? ContentEncoding(value)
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

    // Each tag's subtags are read up to eight characters at a time and then checked once, from
    // the left; a check that went back over the tag, or the field, for each subtag would be
    // quadratic.
    @Test("Content-Language of 16 KB of language tags parses in linear time: sixteen times the tags take less than 64 times as long", .disabled(if: _isDebugAssertConfiguration(), "Timed only in an optimized build"))
    func languageTags() throws {
        let length: Int = 1 << 14
        let element: String = "zh-cmn-Hans-CN-x-private, "
        let runs: Int = 15
        let maximumRatio: Double = 64
        let value: String = String(repeating: element, count: length / element.utf8.count)
        let largerValue: String = String(repeating: element, count: 16 * length / element.utf8.count)
        // Elapsed time is what this test measures, so it reads ContinuousClock directly.
        let clock = ContinuousClock()
        func parse(_ value: String) {
            _ = try? ContentLanguage(value)
        }
        parse(value)
        parse(largerValue)

        // As in codings: both sizes each round, sixteen times apart, bound 64.
        let rounds = (0 ..< runs).map { _ in (clock.measure { parse(value) }, clock.measure { parse(largerValue) }) }
        let fastest = try #require(rounds.map(\.0).min())
        let largerFastest = try #require(rounds.map(\.1).min())

        let actual: Double = largerFastest / fastest
        #expect(actual < maximumRatio, "Ratio \(actual): 16 KB took \(fastest), 256 KB took \(largerFastest)")
    }

    // One tag of thousands of subtags: variants and extension subtags, so the check's loops run
    // once per subtag.
    @Test("Content-Language of one language tag with 16 KB of subtags parses in linear time: sixteen times the subtags take less than 64 times as long", .disabled(if: _isDebugAssertConfiguration(), "Timed only in an optimized build"))
    func manySubtags() throws {
        let length: Int = 1 << 14
        let runs: Int = 15
        let maximumRatio: Double = 64
        func value(subtags: Int) -> String {
            "en" + String(repeating: "-abcde", count: subtags / 2) + "-a" + String(repeating: "-bc", count: subtags / 2)
        }
        let smaller: String = value(subtags: length / 4)
        let larger: String = value(subtags: 16 * length / 4)
        // Elapsed time is what this test measures, so it reads ContinuousClock directly.
        let clock = ContinuousClock()
        func parse(_ value: String) {
            _ = try? ContentLanguage(value)
        }
        parse(smaller)
        parse(larger)

        // As in codings: both sizes each round, sixteen times apart, bound 64.
        let rounds = (0 ..< runs).map { _ in (clock.measure { parse(smaller) }, clock.measure { parse(larger) }) }
        let fastest = try #require(rounds.map(\.0).min())
        let largerFastest = try #require(rounds.map(\.1).min())

        let actual: Double = largerFastest / fastest
        #expect(actual < maximumRatio, "Ratio \(actual): the smaller took \(fastest), the larger \(largerFastest)")
    }

    // A reference is read up to the first space or tab, then checked once for `#` and once by
    // Foundation's parser; a second pass per character would be quadratic.
    @Test("Content-Location of a 16 KB path parses in linear time: sixteen times the path takes less than 64 times as long", .disabled(if: _isDebugAssertConfiguration(), "Timed only in an optimized build"))
    func longPath() throws {
        let length: Int = 1 << 14
        let runs: Int = 15
        let maximumRatio: Double = 64
        let base = try #require(URL(string: "https://example.com/a/"))
        let value: String = "/" + String(repeating: "seg/", count: length / 4)
        let largerValue: String = "/" + String(repeating: "seg/", count: 16 * length / 4)
        // Elapsed time is what this test measures, so it reads ContinuousClock directly.
        let clock = ContinuousClock()
        func parse(_ value: String) {
            _ = try? ContentLocation(value, context: base)
        }
        parse(value)
        parse(largerValue)

        // As in codings: both sizes each round, sixteen times apart, bound 64.
        let rounds = (0 ..< runs).map { _ in (clock.measure { parse(value) }, clock.measure { parse(largerValue) }) }
        let fastest = try #require(rounds.map(\.0).min())
        let largerFastest = try #require(rounds.map(\.1).min())

        let actual: Double = largerFastest / fastest
        #expect(actual < maximumRatio, "Ratio \(actual): 16 KB took \(fastest), 256 KB took \(largerFastest)")
    }

    // Timed only in an optimized build: a debug build doesn't specialize swift-parsing's generics,
    // so on Linux it takes seconds however the parser is written, while what this bound catches,
    // a parser that throws per element, shows only in release (`just test-release`).
    @Test("Content-Encoding of 256 KB of codings parses in under two seconds", .disabled(if: _isDebugAssertConfiguration(), "Timed only in an optimized build"))
    func codingsDuration() throws {
        // A thrown failure per element would take seconds on Linux. The fastest of several runs
        // keeps a busy machine from failing it.
        let length: Int = 1 << 18
        let element: String = "gzip, "
        let runs: Int = 5
        let maximumDuration: Duration = .seconds(2)
        let expectedCount: Int = length / element.utf8.count
        let value: String = String(repeating: element, count: expectedCount)
        // Elapsed time is what this test measures, so it reads ContinuousClock directly.
        let clock = ContinuousClock()
        func parse(_ value: String) {
            _ = try? ContentEncoding(value)
        }
        let actualCount = try ContentEncoding(value).codings.count

        let durations = (0 ..< runs).map { _ in clock.measure { parse(value) } }

        let actual = try #require(durations.min())
        #expect(actualCount == expectedCount)
        #expect(actual < maximumDuration, "256 KB took \(actual)")
    }

    // Two-letter tags with no other subtag: every tag ends where no `-` follows, which a `Many`
    // would find by a thrown failure.
    // Timed only in an optimized build: a debug build doesn't specialize swift-parsing's generics,
    // so on Linux it takes seconds however the parser is written, while what this bound catches,
    // a parser that throws per element, shows only in release (`just test-release`).
    @Test("Content-Language of 256 KB of two-letter tags parses in under two seconds", .disabled(if: _isDebugAssertConfiguration(), "Timed only in an optimized build"))
    func languageTagsDuration() throws {
        // The fastest of several runs keeps a busy machine from failing it.
        let runs: Int = 5
        let maximumDuration: Duration = .seconds(2)
        let expectedCount: Int = 87_381
        let value: String = String(repeating: "en,", count: expectedCount)
        // Elapsed time is what this test measures, so it reads ContinuousClock directly.
        let clock = ContinuousClock()
        func parse(_ value: String) {
            _ = try? ContentLanguage(value)
        }
        let actualCount = try ContentLanguage(value).tags.count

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
    @Test("Content-Language of 256 KB of tags ending in a nine-character subtag throws in under two seconds", .disabled(if: _isDebugAssertConfiguration(), "Timed only in an optimized build"))
    func nineCharacterSubtagDuration() throws {
        // The fastest of several runs keeps a busy machine from failing it.
        let length: Int = 1 << 18
        let element: String = "zh-Hant-TW, "
        let runs: Int = 5
        let maximumDuration: Duration = .seconds(2)
        let value: String = String(repeating: element, count: length / element.utf8.count) + "en-abcdefghi"
        // Elapsed time is what this test measures, so it reads ContinuousClock directly.
        let clock = ContinuousClock()
        func parse(_ value: String) {
            _ = try? ContentLanguage(value)
        }
        #expect(throws: MalformedRepresentationMetadata()) { try ContentLanguage(value) }

        let durations = (0 ..< runs).map { _ in clock.measure { parse(value) } }

        let actual = try #require(durations.min())
        #expect(actual < maximumDuration, "256 KB took \(actual)")
    }

    // Timed only in an optimized build: a debug build doesn't specialize swift-parsing's generics,
    // so on Linux it takes seconds however the parser is written, while what this bound catches,
    // a parser that throws per element, shows only in release (`just test-release`).
    @Test("Content-Location of a 256 KB absolute-URI parses in under two seconds", .disabled(if: _isDebugAssertConfiguration(), "Timed only in an optimized build"))
    func longReferenceDuration() throws {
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
            _ = try? ContentLocation(value, context: base)
        }
        let actualLength = try ContentLocation(value, context: base).reference.utf8.count

        let durations = (0 ..< runs).map { _ in clock.measure { parse(value) } }

        let actual = try #require(durations.min())
        #expect(actualLength == length)
        #expect(actual < maximumDuration, "256 KB took \(actual)")
    }
}
