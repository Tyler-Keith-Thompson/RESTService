import DependencyInjection
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import HTTPTypes
import Logging
import RESTService
import RESTServiceTestSupport
import RESTServiceURLSession
import Testing
import URLMacro

@Suite("Expires", .timeLimit(.minutes(1)))
struct ExpiresTests {
    @Test("A response's Expires field reads through the client as its date")
    func readsFromResponse() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/cached")
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(headerFields: [.expires: "Thu, 01 Dec 1994 16:00:00 GMT"])))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))
            let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)
            let expected = Expires(Date(timeIntervalSince1970: 786_297_600))

            let response = try await sut.get(url).execute().response
            let actual = try response.headerFields.value(Expires.self, context: receivedAt)

            #expect(actual == expected)
        }
    }

    @Test("A response without an Expires field reads as nil")
    func absentFromResponse() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/fresh")
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse()))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))
            let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)

            let response = try await sut.get(url).execute().response
            let actual = try response.headerFields.value(Expires.self, context: receivedAt)

            #expect(actual == nil)
        }
    }

    @Test("A response whose Expires is 0 throws MalformedHTTPDate through the client, which RFC 9111 §5.3 reads as already expired")
    func zeroFromResponse() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/expired")
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(headerFields: [.expires: "0"])))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))
            let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)

            let response = try await sut.get(url).execute().response

            #expect(throws: MalformedHTTPDate()) { try response.headerFields.value(Expires.self, context: receivedAt) }
        }
    }

    @Test("Each of the three HTTP-date forms parses to the same instant", arguments: [
        "Thu, 01 Dec 1994 16:00:00 GMT", "Thursday, 01-Dec-94 16:00:00 GMT", "Thu Dec  1 16:00:00 1994", " Thu, 01 Dec 1994 16:00:00 GMT\t",
        "Mon, 01 Dec 1994 16:00:00 GMT",
    ])
    func threeForms(fieldValue: String) throws {
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)
        let expected = Date(timeIntervalSince1970: 786_297_600)

        let actual = try Expires(fieldValue, context: receivedAt)

        #expect(actual.date == expected)
    }

    @Test("Any four-digit year parses, and a year before 1900 reads as 1900-01-01 00:00:00 UTC", arguments: [
        ("Sat, 01 Jan 0000 00:00:00 GMT", TimeInterval(-2_208_988_800)), ("Sun, 31 Dec 1899 23:59:59 GMT", -2_208_988_800),
        ("Mon, 01 Jan 1900 00:00:00 GMT", -2_208_988_800), ("Fri, 31 Dec 9999 23:59:59 GMT", 253_402_300_799),
    ])
    func fourDigitYears(fieldValue: String, secondsSince1970: TimeInterval) throws {
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)
        let expected = Date(timeIntervalSince1970: secondsSince1970)

        let actual = try Expires(fieldValue, context: receivedAt)

        #expect(actual.date == expected)
    }

    @Test("A date before 1900, as an IMF-fixdate or asctime, parses and reads as 1900-01-01 00:00:00 UTC", arguments: [
        "Sun, 10 Oct 1582 00:00:00 GMT", "Sun Oct 10 00:00:00 1582", "Sat Jan  1 00:00:00 0000",
    ])
    func parsesBefore1900(fieldValue: String) throws {
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)
        let expected = Date(timeIntervalSince1970: -2_208_988_800)
        let expectedFieldValue: String = "Mon, 01 Jan 1900 00:00:00 GMT"

        let actual = try Expires(fieldValue, context: receivedAt)

        #expect(actual.date == expected)
        #expect(actual.fieldValue == expectedFieldValue)
    }

    @Test("A date before 1900 is sent as Mon, 01 Jan 1900 00:00:00 GMT, and 1900-01-01 00:00:00 itself unchanged", arguments: [
        TimeInterval(-12_219_724_800), -62_167_219_200, -2_208_988_801, -2_208_988_800,
    ])
    func sendsBefore1900(secondsSince1970: TimeInterval) {
        let expected = Date(timeIntervalSince1970: -2_208_988_800)
        let expectedFieldValue: String = "Mon, 01 Jan 1900 00:00:00 GMT"

        let actual = Expires(Date(timeIntervalSince1970: secondsSince1970))

        #expect(actual.date == expected)
        #expect(actual.fieldValue == expectedFieldValue)
    }

    @Test("An RFC 850 year more than 50 years after receipt is the most recent past year with those digits")
    func rfc850Century() throws {
        // Received 2026-11-29; 77 is 1977, and 75 is 2075.
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)
        let expected1977 = Date(timeIntervalSince1970: 226_627_200)
        let expected2075 = Date(timeIntervalSince1970: 3_342_643_200)

        let actual1977 = try Expires("Tuesday, 08-Mar-77 00:00:00 GMT", context: receivedAt)
        let actual2075 = try Expires("Wednesday, 04-Dec-75 00:00:00 GMT", context: receivedAt)

        #expect(actual1977.date == expected1977)
        #expect(actual2075.date == expected2075)
    }

    @Test("A value that is no HTTP-date, 0 and -1 among them, throws MalformedHTTPDate", arguments: [
        "0", "-1", "", " ", "120", "never", "thu, 01 Dec 1994 16:00:00 GMT", "Thu, 01 Dec 1994 16:00:00 UTC", "Thu, 01 Dec 1994 24:00:00 GMT",
        "Thu, 31 Nov 1994 16:00:00 GMT", "Thu, 01 Dec 1994 16:00:00 GMTX", "Thu, 01 Dec 1994 16:00:00 GMT\n", "Thu Dec 1 16:00:00 1994",
    ])
    func malformed(fieldValue: String) {
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)

        #expect(throws: MalformedHTTPDate()) { try Expires(fieldValue, context: receivedAt) }
    }

    @Test("An RFC 850 date whose two-digit year lands past 9999 throws MalformedHTTPDate")
    func rfc850PastRange() {
        // Received in 9990, 50 years on is 10040, so 40 is the year 10040.
        let receivedAt = Date(timeIntervalSince1970: 253_086_768_000)

        #expect(throws: MalformedHTTPDate()) { try Expires("Monday, 01-Jan-40 00:00:00 GMT", context: receivedAt) }
    }

    @Test("An Expires field on two lines throws, which RFC 9111 §4.2.1 allows a recipient to read as stale")
    func twoLines() {
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)
        let fields: HTTPFields = [.expires: "Thu, 01 Dec 1994 16:00:00 GMT", .expires: "Fri, 02 Dec 1994 16:00:00 GMT"]

        #expect(throws: MalformedHTTPDate()) { try fields.value(Expires.self, context: receivedAt) }
    }

    @Test("A date is sent as an IMF-fixdate, whichever form it was parsed from", arguments: [
        "Thu, 01 Dec 1994 16:00:00 GMT", "Thursday, 01-Dec-94 16:00:00 GMT", "Thu Dec  1 16:00:00 1994", "Sun Dec  1 16:00:00 1994",
    ])
    func fieldValue(parsedFrom: String) throws {
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)
        let expected: String = "Thu, 01 Dec 1994 16:00:00 GMT"

        let actual = try Expires(parsedFrom, context: receivedAt).fieldValue

        #expect(actual == expected)
    }

    @Test("Setting the value writes the Expires field as an IMF-fixdate")
    func setValue() {
        var fields = HTTPFields()
        let expected: String = "Thu, 01 Dec 1994 16:00:00 GMT"

        fields.setValue(Expires(Date(timeIntervalSince1970: 786_297_600)))
        let actual = fields[.expires]

        #expect(actual == expected)
    }

    @Test("A date's fraction of a second is dropped, the earlier second, so the value is the instant it sends")
    func dropsFraction() throws {
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)
        let expected = Date(timeIntervalSince1970: 786_297_600)
        let sut = Expires(Date(timeIntervalSince1970: 786_297_600.75))

        let actual = try Expires(sut.fieldValue, context: receivedAt)

        #expect(sut.date == expected)
        #expect(actual == sut)
    }

    @Test("A date before 1900 becomes 1900-01-01 00:00:00 UTC, and one after 9999 becomes 9999-12-31 23:59:59 UTC")
    func clampsToRange() {
        let expectedEarliest = Date(timeIntervalSince1970: -2_208_988_800)
        let expectedLatest = Date(timeIntervalSince1970: 253_402_300_799)

        let actualEarliest = Expires(Date(timeIntervalSince1970: -1e15))
        let actualLatest = Expires(Date(timeIntervalSince1970: 1e15))

        #expect(actualEarliest.date == expectedEarliest)
        #expect(actualLatest.date == expectedLatest)
    }

    @Test("The value names the Expires field")
    func fieldName() {
        let expected: HTTPField.Name = .expires

        let actual = Expires.fieldName

        #expect(actual == expected)
    }
}
