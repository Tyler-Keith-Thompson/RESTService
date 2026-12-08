import Foundation
import HTTPTypes
import RESTService
import Testing
import URLMacro

// The tests run one at a time: run side by side, the timed parses slow one another several times
// over, enough to fail a bound on a busy machine.
@Suite("Link parses hostile input in linear time", .serialized, .timeLimit(.minutes(1)))
struct WebLinksLinearTimeTests {
    @Test("A Link of < and then 16 KB with no > fails in linear time: sixteen times the bytes take less than 64 times as long", .disabled(if: _isDebugAssertConfiguration(), "Timed only in an optimized build"))
    func unterminatedReference() throws {
        let length: Int = 1 << 14
        let open: String = "<"
        let referenceByte: String = "a"
        let runs: Int = 15
        let maximumRatio: Double = 64
        let base = #URL("https://api.example.com/v1/repos")
        let fields = HTTPFields([HTTPField(name: WebLinks.fieldName, value: open + String(repeating: referenceByte, count: length))])
        let largerFields = HTTPFields([HTTPField(name: WebLinks.fieldName, value: open + String(repeating: referenceByte, count: 16 * length))])
        // Elapsed time is what this test measures, not something it waits on, so it reads
        // ContinuousClock directly rather than a clock registered on Container.
        let clock = ContinuousClock()
        func parse(_ fields: HTTPFields) {
            _ = try? fields.value(WebLinks.self, context: base)
        }
        parse(fields)
        parse(largerFields)

        // Each round times both sizes back to back, so a burst of load from elsewhere slows both
        // sizes' runs alike rather than one size's, and the fastest of each still escapes it.
        // The larger input is sixteen times the smaller: a linear parse takes about 16 times as long,
        // a quadratic one about 256, and 64, their geometric mean, leaves a factor of 4 either way.
        // The larger input stays at 256 KB, which held steady on a busy Linux host while 1 MB inputs
        // swung by up to four times; steps of two and four times up to 1 MB both proved too narrow
        // (a CI runner hit 3.07 against 3, a busy Linux host 16 against 8). A least-squares fit over
        // several sizes is more machinery than the job needs. Fifteen runs cost little at these sizes
        // and give each size's fastest run more chances to land between bursts.
        let rounds = (0 ..< runs).map { _ in (clock.measure { parse(fields) }, clock.measure { parse(largerFields) }) }
        let durations = rounds.map(\.0)
        let largerDurations = rounds.map(\.1)

        let fastest = try #require(durations.min())
        let largerFastest = try #require(largerDurations.min())
        let actual: Double = largerFastest / fastest
        #expect(actual < maximumRatio, "Ratio \(actual): 16 KB took \(fastest), 256 KB took \(largerFastest)")
    }

    // A third of the attributes have no value, a third a token and a third a quoted-string, and
    // every one is followed by another, so the link-param loop's lookahead runs once per
    // attribute where a loop ending on a thrown failure, or a quoted-string tried before a token,
    // would throw.
    @Test("A Link of one link-value with 20,000 target attributes parses in under 200 ms", .disabled(if: _isDebugAssertConfiguration(), "Timed only in an optimized build"))
    func manyTargetAttributesDuration() throws {
        // The fastest of several runs keeps a busy machine from failing it.
        let expectedCount: Int = 20_000
        let runs: Int = 5
        // About 8 ms in release on an M-series Mac and on Linux; a thrown failure per attribute
        // took 71 ms on the Mac and 370 ms on Linux, where the bound is set to catch it.
        let maximumDuration: Duration = .milliseconds(200)
        let base = #URL("https://api.example.com/v1/repos")
        func attribute(_ index: Int) -> String {
            switch index % 3 {
            case 0: "; a\(index)"
            case 1: "; b\(index)=v"
            default: "; c\(index)=\"v\""
            }
        }
        let value: String = "<https://api.example.com/v1/repos?page=2>; rel=\"next\"" + (0 ..< expectedCount).map(attribute).joined()
        // Elapsed time is what this test measures, not something it waits on, so it reads
        // ContinuousClock directly rather than a clock registered on Container.
        let clock = ContinuousClock()
        func parse(_ value: String) {
            _ = try? WebLinks(value, context: base)
        }
        let links = try WebLinks(value, context: base).links
        let actualCount = try #require(links.first).targetAttributes.count

        let durations = (0 ..< runs).map { _ in clock.measure { parse(value) } }

        let actual = try #require(durations.min())
        #expect(actualCount == expectedCount)
        #expect(actual < maximumDuration, "20,000 target attributes took \(actual)")
    }

    // Every link-value ends where no `;` follows its last link-param, and its `rel` where no space
    // follows its last relation type, which a `Many` would each find by a thrown failure, once per
    // link-value.
    @Test("A Link of 5,000 link-values with attributes parses in under 200 ms", .disabled(if: _isDebugAssertConfiguration(), "Timed only in an optimized build"))
    func manyLinksDuration() throws {
        // The fastest of several runs keeps a busy machine from failing it.
        let expectedCount: Int = 5_000
        let element: String = "</p>; rel=next; title=\"Page\"; crossorigin, "
        let runs: Int = 5
        // About 20 ms in release on an M-series Mac and on Linux, most of it resolving the
        // references, and under 50 ms with the other timing tests running beside it on Linux; the
        // thrown failures took 106 ms on the Mac and 480 ms on Linux, where the bound is set to
        // catch them.
        let maximumDuration: Duration = .milliseconds(200)
        let base = #URL("https://api.example.com/v1/repos")
        let value: String = String(repeating: element, count: expectedCount)
        // Elapsed time is what this test measures, not something it waits on, so it reads
        // ContinuousClock directly rather than a clock registered on Container.
        let clock = ContinuousClock()
        func parse(_ value: String) {
            _ = try? WebLinks(value, context: base)
        }
        let actualCount = try WebLinks(value, context: base).links.count

        let durations = (0 ..< runs).map { _ in clock.measure { parse(value) } }

        let actual = try #require(durations.min())
        #expect(actualCount == expectedCount)
        #expect(actual < maximumDuration, "5,000 link-values took \(actual)")
    }
}
