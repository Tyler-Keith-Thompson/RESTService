import Foundation
import HTTPTypes
import RESTService
import Testing

@Suite("HTTPResponse.retryAfterDelay(receivedAt:)")
struct RetryAfterDelayTests {
    @Test("Delay-seconds counts from when the response arrived, whatever its Date field says")
    func delaySeconds() throws {
        let expected: Duration = .seconds(120)
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)
        let response = HTTPResponse(status: .tooManyRequests, headerFields: [.date: "Fri, 15 Jan 2027 08:00:00 GMT", .retryAfter: "120"])

        let actual = try response.retryAfterDelay(receivedAt: receivedAt)

        #expect(actual == expected)
    }

    @Test("An HTTP-date counts from the response's Date field, not from when the response arrived (RFC 9110 §6.6.1)")
    func httpDateFromDateField() throws {
        // The server's Date is ten seconds before the date asked for, and the client's clock is a
        // day behind the server's.
        let expected: Duration = .seconds(10)
        let receivedAt = Date(timeIntervalSince1970: 1_799_913_600)
        let response = HTTPResponse(status: .serviceUnavailable, headerFields: [.date: "Fri, 15 Jan 2027 08:00:00 GMT", .retryAfter: "Fri, 15 Jan 2027 08:00:10 GMT"])

        let actual = try response.retryAfterDelay(receivedAt: receivedAt)

        #expect(actual == expected)
    }

    @Test("Without a Date field that parses, an HTTP-date counts from when the response arrived", arguments: [nil, "yesterday", "Fri, 15 Jan 2027 08:00:00 UTC"] as [String?])
    func httpDateFromReceivedAt(dateField: String?) throws {
        // 2027-01-14 08:00:00 UTC, a day before the date asked for.
        let expected: Duration = .seconds(86_400)
        let receivedAt = Date(timeIntervalSince1970: 1_799_913_600)
        var headerFields: HTTPFields = [.retryAfter: "Fri, 15 Jan 2027 08:00:00 GMT"]
        headerFields[.date] = dateField
        let response = HTTPResponse(status: .tooManyRequests, headerFields: headerFields)

        let actual = try response.retryAfterDelay(receivedAt: receivedAt)

        #expect(actual == expected)
    }

    @Test("An HTTP-date at or before the response's Date asks for no wait", arguments: ["Fri, 15 Jan 2027 08:00:00 GMT", "Fri, 15 Jan 2027 07:59:59 GMT", "Sun, 06 Nov 1994 08:49:37 GMT"])
    func httpDateInThePast(retryAfter: String) throws {
        let expected: Duration = .zero
        let receivedAt = Date(timeIntervalSince1970: 1_700_000_000)
        let response = HTTPResponse(status: .tooManyRequests, headerFields: [.date: "Fri, 15 Jan 2027 08:00:00 GMT", .retryAfter: retryAfter])

        let actual = try response.retryAfterDelay(receivedAt: receivedAt)

        #expect(actual == expected)
    }

    @Test("Delay-seconds past 2^31 asks for a wait of 2^31 seconds")
    func delaySecondsOverflow() throws {
        let expected: Duration = .seconds(2_147_483_648)
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)
        let response = HTTPResponse(status: .tooManyRequests, headerFields: [.retryAfter: "99999999999999999999"])

        let actual = try response.retryAfterDelay(receivedAt: receivedAt)

        #expect(actual == expected)
    }

    @Test("A response without Retry-After gives nil, with or without a Date field", arguments: [nil, "Fri, 15 Jan 2027 08:00:00 GMT"] as [String?])
    func absent(dateField: String?) throws {
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)
        var headerFields: HTTPFields = [:]
        headerFields[.date] = dateField
        let response = HTTPResponse(status: .tooManyRequests, headerFields: headerFields)

        let actual = try response.retryAfterDelay(receivedAt: receivedAt)

        #expect(actual == nil)
    }

    @Test("A Retry-After that is neither delay-seconds nor an HTTP-date throws MalformedRetryAfter", arguments: ["", "soon", "-1", "1.5", "120s", "Fri, 15 Jan 2027 08:00:10 UTC"])
    func malformed(retryAfter: String) {
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)
        let response = HTTPResponse(status: .tooManyRequests, headerFields: [.date: "Fri, 15 Jan 2027 08:00:00 GMT", .retryAfter: retryAfter])

        #expect(throws: MalformedRetryAfter()) { try response.retryAfterDelay(receivedAt: receivedAt) }
    }

    @Test("A Retry-After on two lines throws MalformedRetryAfter")
    func twoLines() {
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)
        var headerFields: HTTPFields = [.retryAfter: "120"]
        headerFields.append(HTTPField(name: .retryAfter, value: "120"))
        let response = HTTPResponse(status: .tooManyRequests, headerFields: headerFields)

        #expect(throws: MalformedRetryAfter()) { try response.retryAfterDelay(receivedAt: receivedAt) }
    }
}
