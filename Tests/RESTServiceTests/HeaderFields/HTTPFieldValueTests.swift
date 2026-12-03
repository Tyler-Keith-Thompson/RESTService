import Foundation
import HTTPTypes
import RESTService
import Testing

@Suite("HTTPFieldValue")
struct HTTPFieldValueTests {
    /// A list-valued field whose parsing needs nothing but its text: comma-separated lowercase
    /// tokens.
    struct Tokens: HTTPFieldValue {
        struct Malformed: Error, Equatable {}

        // "X-Tokens" is a valid field name, so the force unwrap can't fire.
        static var fieldName: HTTPField.Name { HTTPField.Name("X-Tokens")! }

        var tokens: [String]

        init(tokens: [String]) {
            self.tokens = tokens
        }

        init(_ fieldValue: String, context: Void) throws(Malformed) {
            let tokens = fieldValue.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            guard !tokens.isEmpty, tokens.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isLowercase) }) else { throw Malformed() }
            self.tokens = tokens
        }

        var fieldValue: String { tokens.joined(separator: ", ") }
    }

    /// The text a `Set-Cookie` field reaches its type with, as it is.
    struct SetCookieText: HTTPFieldValue {
        static var fieldName: HTTPField.Name { .setCookie }

        var fieldValue: String

        init(_ fieldValue: String, context: Void) {
            self.fieldValue = fieldValue
        }
    }

    /// The text a `Cookie` field reaches its type with, as it is.
    struct CookieText: HTTPFieldValue {
        static var fieldName: HTTPField.Name { .cookie }

        var fieldValue: String

        init(_ fieldValue: String, context: Void) {
            self.fieldValue = fieldValue
        }
    }

    @Test("Set-Cookie on two lines reaches its type joined with a comma and a space, though the lines are no list")
    func setCookieOnTwoLines() {
        let expected = SetCookieText("a=1; Expires=Wed, 21 Oct 2015 07:28:00 GMT, b=2", context: ())
        let expectedLines: [String] = ["a=1; Expires=Wed, 21 Oct 2015 07:28:00 GMT", "b=2"]
        var sut = HTTPFields()
        sut.append(HTTPField(name: .setCookie, value: "a=1; Expires=Wed, 21 Oct 2015 07:28:00 GMT"))
        sut.append(HTTPField(name: .setCookie, value: "b=2"))

        let actual = sut.value(SetCookieText.self)

        #expect(actual == expected)
        #expect(sut[values: .setCookie] == expectedLines)
    }

    @Test("Cookie on two lines reaches its type joined with a semicolon and a space")
    func cookieOnTwoLines() {
        let expected = CookieText("a=1; b=2", context: ())
        var sut = HTTPFields()
        sut.append(HTTPField(name: .cookie, value: "a=1"))
        sut.append(HTTPField(name: .cookie, value: "b=2"))

        let actual = sut.value(CookieText.self)

        #expect(actual == expected)
    }

    @Test("A present field parses with the context passed")
    func presentWithContext() throws {
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)
        let expected = RetryAfter.delaySeconds(120)
        let sut: HTTPFields = [.retryAfter: "120"]

        let actual = try sut.value(RetryAfter.self, context: receivedAt)

        #expect(actual == expected)
    }

    @Test("The context reaches the parse: an RFC 850 date's century comes from it")
    func contextReachesParse() throws {
        // Received in 2026, 75 is 2075; received in 1990, it is 1975. 12 December is a Thursday in
        // 2075 and a Friday in 1975.
        let receivedIn2026 = Date(timeIntervalSince1970: 1_795_910_400)
        let receivedIn1990 = Date(timeIntervalSince1970: 631_152_000)
        let expectedIn2026 = RetryAfter.httpDate(Date(timeIntervalSince1970: 3_343_338_000))
        let expectedIn1990 = RetryAfter.httpDate(Date(timeIntervalSince1970: 187_578_000))
        let fieldsIn2026: HTTPFields = [.retryAfter: "Thursday, 12-Dec-75 01:00:00 GMT"]
        let fieldsIn1990: HTTPFields = [.retryAfter: "Friday, 12-Dec-75 01:00:00 GMT"]

        let actualIn2026 = try fieldsIn2026.value(RetryAfter.self, context: receivedIn2026)
        let actualIn1990 = try fieldsIn1990.value(RetryAfter.self, context: receivedIn1990)

        #expect(actualIn2026 == expectedIn2026)
        #expect(actualIn1990 == expectedIn1990)
    }

    @Test("An absent field is nil")
    func absent() throws {
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)
        let sut: HTTPFields = [.contentType: "application/json"]

        let actual = try sut.value(RetryAfter.self, context: receivedAt)

        #expect(actual == nil)
    }

    @Test("Empty fields give nil")
    func emptyFields() throws {
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)
        let sut: HTTPFields = [:]

        let actual = try sut.value(RetryAfter.self, context: receivedAt)

        #expect(actual == nil)
    }

    @Test("A present, malformed field throws the type's error")
    func malformed() {
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)
        let sut: HTTPFields = [.retryAfter: "soon"]

        #expect(throws: MalformedRetryAfter()) { try sut.value(RetryAfter.self, context: receivedAt) }
    }

    @Test("A single-valued field on two lines throws, as the joined lines are not one value")
    func singleValuedOnTwoLines() {
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)
        var sut = HTTPFields()
        sut.append(HTTPField(name: .retryAfter, value: "30"))
        sut.append(HTTPField(name: .retryAfter, value: "30"))

        #expect(throws: MalformedRetryAfter()) { try sut.value(RetryAfter.self, context: receivedAt) }
    }

    @Test("A field's name is matched case-insensitively")
    func caseInsensitiveName() throws {
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)
        let expected = RetryAfter.delaySeconds(30)
        let name = try #require(HTTPField.Name("retry-after"))
        let sut: HTTPFields = [name: "30"]

        let actual = try sut.value(RetryAfter.self, context: receivedAt)

        #expect(actual == expected)
    }

    @Test("A type without a context parses without one")
    func withoutContext() throws {
        let expected = Tokens(tokens: ["gzip"])
        let sut: HTTPFields = [Tokens.fieldName: "gzip"]

        let actual = try sut.value(Tokens.self)

        #expect(actual == expected)
    }

    @Test("A list-valued field on several lines parses as one list, in line order")
    func listValuedOnSeveralLines() throws {
        let expected = Tokens(tokens: ["gzip", "br", "zstd"])
        var sut = HTTPFields()
        sut.append(HTTPField(name: Tokens.fieldName, value: "gzip"))
        sut.append(HTTPField(name: .contentType, value: "text/plain"))
        sut.append(HTTPField(name: Tokens.fieldName, value: "br, zstd"))

        let actual = try sut.value(Tokens.self)

        #expect(actual == expected)
    }

    @Test("A type without a context gives nil for an absent field, and throws its error for a malformed one")
    func withoutContextAbsentAndMalformed() throws {
        let absent: HTTPFields = [.contentType: "text/plain"]
        let malformed: HTTPFields = [Tokens.fieldName: "GZIP"]

        let actualAbsent = try absent.value(Tokens.self)

        #expect(actualAbsent == nil)
        #expect(throws: Tokens.Malformed()) { try malformed.value(Tokens.self) }
    }

    @Test("RetryAfter reads Retry-After, and its value serializes back to what parses", arguments: [
        RetryAfter.delaySeconds(0), .delaySeconds(120), .httpDate(Date(timeIntervalSince1970: 1_445_412_480)),
    ])
    func retryAfterRoundTrip(expected: RetryAfter) throws {
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)
        let expectedName = HTTPField.Name.retryAfter
        let sut: HTTPFields = [RetryAfter.fieldName: expected.fieldValue]

        let actual = try sut.value(RetryAfter.self, context: receivedAt)

        #expect(RetryAfter.fieldName == expectedName)
        #expect(actual == expected)
    }

    @Test("setValue adds the type's field, serialized, when the fields don't include it")
    func setValueAdds() {
        let expected: String = "gzip, br"
        let expectedContentType: String = "text/plain"
        var sut: HTTPFields = [.contentType: "text/plain"]

        sut.setValue(Tokens(tokens: ["gzip", "br"]))

        #expect(sut[Tokens.fieldName] == expected)
        #expect(sut[.contentType] == expectedContentType)
    }

    @Test("setValue replaces every line of the type's field")
    func setValueReplaces() {
        let expected: [String] = ["zstd"]
        var sut = HTTPFields()
        sut.append(HTTPField(name: Tokens.fieldName, value: "gzip"))
        sut.append(HTTPField(name: .contentType, value: "text/plain"))
        sut.append(HTTPField(name: Tokens.fieldName, value: "br"))

        sut.setValue(Tokens(tokens: ["zstd"]))

        #expect(sut[values: Tokens.fieldName] == expected)
        #expect(sut.count == 2)
    }

    @Test("A value set with setValue reads back as itself", arguments: [RetryAfter.delaySeconds(30), .httpDate(Date(timeIntervalSince1970: 1_445_412_480))])
    func setValueThenValue(expected: RetryAfter) throws {
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)
        var sut = HTTPFields()

        sut.setValue(expected)
        let actual = try sut.value(RetryAfter.self, context: receivedAt)

        #expect(actual == expected)
    }

    // A type outside the package can't read obs-text as ISO-8859-1: it gets the field's
    // `HTTPField.value`, as before, which reads each byte that isn't UTF-8 as U+FFFD.
    @Test("A type whose grammar the package doesn't know gets each byte that isn't UTF-8 as U+FFFD, and its lines joined")
    func otherTypesGetReplacementCharacters() throws {
        let sut = HTTPFields([
            HTTPField(name: .cookie, value: Array("a=caf".utf8) + [0xE9]),
            HTTPField(name: .cookie, value: Array("b=caf".utf8) + [0xC3, 0xA9]),
        ])
        let expected: String = "a=caf\u{FFFD}; b=caf\u{E9}"

        let actual = try #require(sut.value(CookieText.self))

        #expect(actual.fieldValue == expected)
    }
}
