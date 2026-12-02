// Property tests of OriginationDate: any instant in range, with or without a fraction of a second,
// serializes and parses back to its whole second, and the three HTTP-date forms of a generated
// instant, written by a naive reference built from Foundation's Gregorian calendar in GMT, parse
// to it. The reference covers 1900 onward, the years RFC 5322 §3.3 lets a sender write; an
// instant before 1900 reads back as 1900-01-01 00:00:00 UTC.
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

@Suite("OriginationDate: properties")
struct OriginationDatePropertyTests {
    @Test("Any instant in the years 0000 through 9999 serializes and parses back to its whole second, or to 1900-01-01 00:00:00 UTC before 1900", .tags(.randomized))
    func roundTrip() async {
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            // 0000-01-01 00:00:00 through 9999-12-31 23:59:59 UTC.
            let seconds = generator.integer(in: -62_167_219_200 ... 253_402_300_799)
            let fraction = generator.bernoulli(0.5) ? generator.uniform(in: 0 ..< 1) : 0
            // Far from 1970 a Double's spacing passes 10^-5 s, so a fraction near 1 can round the
            // sum up to the next second: the expected second is the instant's own, rounded down.
            let instant = TimeInterval(seconds) + fraction
            let expected = Date(timeIntervalSince1970: max(instant.rounded(.down), -2_208_988_800))
            let sut = OriginationDate(Date(timeIntervalSince1970: instant))

            let actual = try? OriginationDate(sut.fieldValue, context: receivedAt)

            #expect(sut.date == expected)
            #expect(actual == sut)
        }
    }

    @Test("An instant's IMF-fixdate, RFC 850 and asctime forms, as the reference writes them, parse to it", .tags(.randomized))
    func threeFormsMatchReference() async throws {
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
            let imfFixdate = "\(dayNames[weekday]), \(padded(day, 2)) \(monthNames[month - 1]) \(padded(year, 4)) \(time) GMT"
            let rfc850 = "\(longDayNames[weekday]), \(padded(day, 2))-\(monthNames[month - 1])-\(padded(year % 100, 2)) \(time) GMT"
            let asctime = "\(dayNames[weekday]) \(monthNames[month - 1]) \(day < 10 ? " \(day)" : "\(day)") \(time) \(padded(year, 4))"
            let expected = OriginationDate(date)
            let expectedFieldValue = imfFixdate

            let actualFromIMFFixdate = try? OriginationDate(imfFixdate, context: date)
            // Received at the date itself, the two-digit year is the date's own.
            let actualFromRFC850 = try? OriginationDate(rfc850, context: date)
            let actualFromAsctime = try? OriginationDate(asctime, context: date)

            #expect(actualFromIMFFixdate == expected)
            #expect(actualFromRFC850 == expected)
            #expect(actualFromAsctime == expected)
            #expect(expected.fieldValue == expectedFieldValue)
        }
    }
}
