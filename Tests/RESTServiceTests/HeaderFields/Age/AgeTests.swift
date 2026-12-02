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

@Suite("Age", .timeLimit(.minutes(1)))
struct AgeTests {
    @Test("A response's Age field reads through the client as its seconds")
    func readsFromResponse() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/cached")
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(headerFields: [.age: "60"])))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))
            let expected = Age(seconds: 60)

            let response = try await sut.get(url).execute().response
            let actual = try response.headerFields.value(Age.self)

            #expect(actual == expected)
        }
    }

    @Test("A response without an Age field reads as nil")
    func absentFromResponse() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/fresh")
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse()))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))

            let response = try await sut.get(url).execute().response
            let actual = try response.headerFields.value(Age.self)

            #expect(actual == nil)
        }
    }

    @Test("Delta-seconds parses as written, leading zeros and surrounding spaces and tabs ignored", arguments: [
        ("0", UInt64(0)), ("1", 1), ("60", 60), ("0060", 60), (" 60\t", 60), ("\t 60 ", 60), ("2147483647", 2_147_483_647),
    ])
    func deltaSeconds(fieldValue: String, seconds: UInt64) throws {
        let expected = Age(seconds: seconds)

        let actual = try Age(fieldValue)

        #expect(actual == expected)
    }

    @Test("Delta-seconds of 2^31 and above reads as 2^31, as RFC 9111 §1.2.2 reads a value too large to represent", arguments: [
        "2147483648", "2147483649", "18446744073709551615", "18446744073709551616", "99999999999999999999999999999",
    ])
    func clampsTo2To31(fieldValue: String) throws {
        let expected: UInt64 = 2_147_483_648

        let actual = try Age(fieldValue).seconds

        #expect(actual == expected)
    }

    @Test("A list reads as its first member, the rest discarded unread (RFC 9111 §5.1)", arguments: [
        "60, 120", "60,120", "60 ,abc", "60, -1", "60,", "60, , 1.5", ", 60, 120", " ,, 60",
    ])
    func firstMember(fieldValue: String) throws {
        let expected = Age(seconds: 60)

        let actual = try Age(fieldValue)

        #expect(actual == expected)
    }

    @Test("An Age field on two lines reads as the first line")
    func twoLines() throws {
        let fields: HTTPFields = [.age: "60", .age: "120"]
        let expected = Age(seconds: 60)

        let actual = try fields.value(Age.self)

        #expect(actual == expected)
    }

    @Test("A first member that isn't delta-seconds, or no member at all, throws MalformedAge", arguments: [
        "", " ", "\t", ",", " , ,", "-1", "+1", "1.5", "abc", "1 2", "1a", "0x10", "١", "60\n", "abc, 60", "1e3",
    ])
    func malformed(fieldValue: String) {
        #expect(throws: MalformedAge()) { try Age(fieldValue) }
    }

    @Test("An Age field on two lines whose first is malformed throws MalformedAge")
    func twoLinesFirstMalformed() {
        let fields: HTTPFields = [.age: "soon", .age: "60"]

        #expect(throws: MalformedAge()) { try fields.value(Age.self) }
    }

    @Test("An age is sent in decimal without leading zeros", arguments: [
        ("0", "0"), ("0060", "60"), ("60, 120", "60"), ("99999999999", "2147483648"),
    ])
    func fieldValue(parsedFrom: String, sent: String) throws {
        let expected = sent

        let actual = try Age(parsedFrom).fieldValue

        #expect(actual == expected)
    }

    @Test("An age past 2^31 becomes 2^31, so the value is the number it sends", arguments: [
        UInt64(2_147_483_649), .max,
    ])
    func initClamps(seconds: UInt64) throws {
        let expected: UInt64 = 2_147_483_648
        let sut = Age(seconds: seconds)

        let actual = try Age(sut.fieldValue)

        #expect(sut.seconds == expected)
        #expect(actual == sut)
    }

    @Test("Setting the value writes the Age field")
    func setValue() {
        var fields = HTTPFields()
        let expected: String = "120"

        fields.setValue(Age(seconds: 120))
        let actual = fields[.age]

        #expect(actual == expected)
    }

    @Test("The value names the Age field")
    func fieldName() {
        let expected: HTTPField.Name = .age

        let actual = Age.fieldName

        #expect(actual == expected)
    }
}
