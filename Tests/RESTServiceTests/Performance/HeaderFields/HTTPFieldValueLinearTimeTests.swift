import Foundation
import HTTPTypes
import RESTService
import Testing

@Suite("Field values that aren't UTF-8 read in linear time", .timeLimit(.minutes(1)))
struct HTTPFieldValueLinearTimeTests {
    // A field whose bytes aren't UTF-8 is checked byte by byte, read as ISO-8859-1 into a new
    // String and parsed; each step reads every byte once, so a quoted-string of obs-text takes
    // time linear in its length, though its text holds two bytes of UTF-8 for each byte sent.
    @Test("Content-Type with a 16 KB quoted-string of bytes that aren't UTF-8 reads through HTTPFields in linear time: sixteen times the bytes take less than 64 times as long", .disabled(if: _isDebugAssertConfiguration(), "Timed only in an optimized build"))
    func isoLatin1QuotedString() throws {
        let length: Int = 1 << 14
        let element: [UInt8] = Array("caf".utf8) + [0xE9]
        let runs: Int = 15
        let maximumRatio: Double = 64
        func fields(length: Int) -> HTTPFields {
            let content: [UInt8] = Array(repeating: element, count: length / element.count).flatMap { $0 }
            return HTTPFields([HTTPField(name: .contentType, value: Array("text/plain;p=\"".utf8) + content + Array("\"".utf8))])
        }
        let value: HTTPFields = fields(length: length)
        let largerValue: HTTPFields = fields(length: 16 * length)
        // Elapsed time is what this test measures, not something it waits on, so it reads
        // ContinuousClock directly rather than a clock registered on Container.
        let clock = ContinuousClock()
        func parse(_ fields: HTTPFields) {
            _ = try? fields.value(MediaType.self)
        }
        parse(value)
        parse(largerValue)

        // Each round times both sizes back to back, so a burst of load from elsewhere slows both
        // alike. The larger input is sixteen times the smaller: a linear read takes about 16
        // times as long, a quadratic one about 256, and 64, their geometric mean, leaves a factor
        // of 4 either way.
        let rounds = (0 ..< runs).map { _ in (clock.measure { parse(value) }, clock.measure { parse(largerValue) }) }
        let fastest = try #require(rounds.map(\.0).min())
        let largerFastest = try #require(rounds.map(\.1).min())

        let actual: Double = largerFastest / fastest
        #expect(actual < maximumRatio, "Ratio \(actual): 16 KB took \(fastest), 256 KB took \(largerFastest)")
    }
}
