// Property tests of RetryAfter: serializing then parsing gives back any value, and the forms it
// writes and reads agree with a naive reference built from Foundation's Gregorian calendar in GMT.
// The reference covers 1900 onward, the years RFC 5322 §3.3 lets a sender write; an HTTP-date
// before 1900 reads back as 1900-01-01 00:00:00 UTC.
// propertyCheck draws only each case's seed, with the generator's raw next(); the case's values
// come from a SwiftPRNG generator with that seed through its platform-stable draws, so a failure's
// reported input is a seed that reproduces it on every platform and Swift release, with `seeds`
// set to `Gen<UInt64>.always(<seed>)`.

import Foundation
import Generators
import PropertyBased
import RESTService
import RESTServiceTestSupport
import Sampling
import Testing

@Suite("RetryAfter: properties")
struct RetryAfterPropertyTests {
    @Test("Any delay-seconds through 2^31 serializes and parses back to itself", .tags(.randomized))
    func delaySecondsRoundTrip() async {
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)

        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            let seconds = UInt64(generator.integer(in: 0 ... 2_147_483_648))
            let expected = RetryAfter.delaySeconds(seconds)

            let actual = try? RetryAfter(expected.fieldValue, context: receivedAt)

            #expect(actual == expected)
        }
    }

    @Test("Delay-seconds parses as the reference reads its digits, and reads as 2^31 past it", .tags(.randomized))
    func delaySecondsMatchesReference() async {
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            let digits = (0 ..< generator.integer(in: 1 ... 24)).map { _ in generator.integer(in: 0 ... 9) }
            let fieldValue = digits.map(String.init).joined()
            let expected = RetryAfter.delaySeconds(min(UInt64(fieldValue) ?? .max, 2_147_483_648))

            let actual = try? RetryAfter(fieldValue, context: receivedAt)

            #expect(actual == expected)
        }
    }

    @Test("Any whole-second HTTP-date in the years 0000 through 9999 serializes and parses back to itself, or to 1900-01-01 00:00:00 UTC before 1900", .tags(.randomized))
    func httpDateRoundTrip() async {
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            // 0000-01-01 00:00:00 through 9999-12-31 23:59:59 UTC.
            let seconds = generator.integer(in: -62_167_219_200 ... 253_402_300_799)
            let expected = RetryAfter.httpDate(Date(timeIntervalSince1970: TimeInterval(max(seconds, -2_208_988_800))))
            let sut = RetryAfter.httpDate(Date(timeIntervalSince1970: TimeInterval(seconds)))

            let actual = try? RetryAfter(sut.fieldValue, context: receivedAt)

            #expect(actual == expected)
        }
    }

    @Test("An HTTP-date serializes as the reference's IMF-fixdate, and its RFC 850 and asctime forms parse to it", .tags(.randomized))
    func httpDateMatchesReference() async throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
        let dayNames = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
        let longDayNames = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
        let monthNames = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        func padded(_ value: Int, _ width: Int) -> String {
            let digits = String(value)
            return String(repeating: "0", count: max(0, width - digits.count)) + digits
        }

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            // 1900-01-01 00:00:00 through 9999-12-31 23:59:59 UTC.
            let seconds = generator.integer(in: -2_208_988_800 ... 253_402_300_799)
            let date = Date(timeIntervalSince1970: TimeInterval(seconds))
            let fields = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second, .weekday], from: date)
            let (year, month, day) = (fields.year ?? 0, fields.month ?? 0, fields.day ?? 0)
            let weekday = (fields.weekday ?? 0) - 1
            let time = "\(padded(fields.hour ?? 0, 2)):\(padded(fields.minute ?? 0, 2)):\(padded(fields.second ?? 0, 2))"
            let expectedFieldValue = "\(dayNames[weekday]), \(padded(day, 2)) \(monthNames[month - 1]) \(padded(year, 4)) \(time) GMT"
            let rfc850 = "\(longDayNames[weekday]), \(padded(day, 2))-\(monthNames[month - 1])-\(padded(year % 100, 2)) \(time) GMT"
            let asctime = "\(dayNames[weekday]) \(monthNames[month - 1]) \(day < 10 ? " \(day)" : "\(day)") \(time) \(padded(year, 4))"
            let expected = RetryAfter.httpDate(date)

            let actualFieldValue = expected.fieldValue
            // Received at the date itself, the two-digit year is the date's own.
            let actualFromRFC850 = try? RetryAfter(rfc850, context: date)
            let actualFromAsctime = try? RetryAfter(asctime, context: date)

            #expect(actualFieldValue == expectedFieldValue)
            #expect(actualFromRFC850 == expected)
            #expect(actualFromAsctime == expected)
        }
    }

    @Test("An HTTP-date in any form parses to the reference's instant whichever day name it has, and serializes with the date's own", .tags(.randomized))
    func anyDayNameParsesAsTheDate() async throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
        let dayNames = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
        let longDayNames = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
        let monthNames = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        func padded(_ value: Int, _ width: Int) -> String {
            let digits = String(value)
            return String(repeating: "0", count: max(0, width - digits.count)) + digits
        }

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            // 1900-01-01 00:00:00 through 9999-12-31 23:59:59 UTC.
            let seconds = generator.integer(in: -2_208_988_800 ... 253_402_300_799)
            let dayName = generator.integer(in: 0 ... 6)
            let date = Date(timeIntervalSince1970: TimeInterval(seconds))
            let fields = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second, .weekday], from: date)
            let (year, month, day) = (fields.year ?? 0, fields.month ?? 0, fields.day ?? 0)
            let weekday = (fields.weekday ?? 0) - 1
            let time = "\(padded(fields.hour ?? 0, 2)):\(padded(fields.minute ?? 0, 2)):\(padded(fields.second ?? 0, 2))"
            let imfFixdate = "\(dayNames[dayName]), \(padded(day, 2)) \(monthNames[month - 1]) \(padded(year, 4)) \(time) GMT"
            let rfc850 = "\(longDayNames[dayName]), \(padded(day, 2))-\(monthNames[month - 1])-\(padded(year % 100, 2)) \(time) GMT"
            let asctime = "\(dayNames[dayName]) \(monthNames[month - 1]) \(day < 10 ? " \(day)" : "\(day)") \(time) \(padded(year, 4))"
            let expected = RetryAfter.httpDate(date)
            let expectedFieldValue = "\(dayNames[weekday]), \(padded(day, 2)) \(monthNames[month - 1]) \(padded(year, 4)) \(time) GMT"

            let actualFromIMFFixdate = try? RetryAfter(imfFixdate, context: date)
            // Received at the date itself, the two-digit year is the date's own.
            let actualFromRFC850 = try? RetryAfter(rfc850, context: date)
            let actualFromAsctime = try? RetryAfter(asctime, context: date)

            #expect(actualFromIMFFixdate == expected)
            #expect(actualFromRFC850 == expected)
            #expect(actualFromAsctime == expected)
            #expect(actualFromIMFFixdate?.fieldValue == expectedFieldValue)
        }
    }

    @Test("An HTTP-date's delay is its whole seconds after the date, or zero, and at most 2^31 seconds", .tags(.randomized))
    func httpDateDelay() async {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            let retrySeconds = generator.integer(in: -62_167_219_200 ... 253_402_300_799)
            let dateSeconds = generator.integer(in: -62_167_219_200 ... 253_402_300_799)
            let expected = Duration.seconds(min(max(0, retrySeconds - dateSeconds), 2_147_483_648))
            let sut = RetryAfter.httpDate(Date(timeIntervalSince1970: TimeInterval(retrySeconds)))

            let actual = sut.delay(after: Date(timeIntervalSince1970: TimeInterval(dateSeconds)))

            #expect(actual == expected)
        }
    }
}
