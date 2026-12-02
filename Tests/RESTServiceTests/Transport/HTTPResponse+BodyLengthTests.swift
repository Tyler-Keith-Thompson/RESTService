import HTTPTypes
import RESTService
import Testing

@Suite("HTTPResponse: the body length a Content-Length announces")
struct HTTPResponseBodyLengthTests {
    // MARK: One value

    @Test("A Content-Length of digits announces that length")
    func digitsAnnounceLength() {
        let expected: HTTPBody.Length = .known(42)
        let sut = HTTPResponse(status: .ok, headerFields: [.contentLength: "42"])

        let actual = sut.announcedBodyLength(answering: .get, decodingContent: false)

        #expect(actual == expected)
    }

    @Test("A Content-Length of 0 announces no content")
    func zeroAnnouncesZero() {
        let expected: HTTPBody.Length = .known(0)
        let sut = HTTPResponse(status: .ok, headerFields: [.contentLength: "0"])

        let actual = sut.announcedBodyLength(answering: .get, decodingContent: false)

        #expect(actual == expected)
    }

    @Test("Leading zeros pad the number they precede, as 1*DIGIT allows: 042 announces 42")
    func leadingZerosRead() {
        let expected: HTTPBody.Length = .known(42)
        let sut = HTTPResponse(status: .ok, headerFields: [.contentLength: "000000000000000000000000042"])

        let actual = sut.announcedBodyLength(answering: .get, decodingContent: false)

        #expect(actual == expected)
    }

    @Test("No Content-Length announces no length")
    func absentIsUnknown() {
        let expected: HTTPBody.Length = .unknown
        let sut = HTTPResponse(status: .ok)

        let actual = sut.announcedBodyLength(answering: .get, decodingContent: false)

        #expect(actual == expected)
    }

    @Test(
        "A Content-Length that isn't only ASCII digits announces no length",
        arguments: ["+42", "-1", "", " ", "4 2", "0x2A", "4.2", "42a", "4_2", "\u{0664}\u{0662}", "４２"]
    )
    func nonDigitsAreUnknown(fieldValue: String) {
        let expected: HTTPBody.Length = .unknown
        let sut = HTTPResponse(status: .ok, headerFields: [.contentLength: fieldValue])

        let actual = sut.announcedBodyLength(answering: .get, decodingContent: false)

        #expect(actual == expected)
    }

    // MARK: Overflow

    @Test("A Content-Length of Int64.max announces that length")
    func int64MaxIsKnown() {
        let expected: HTTPBody.Length = .known(.max)
        let sut = HTTPResponse(status: .ok, headerFields: [.contentLength: "9223372036854775807"])

        let actual = sut.announcedBodyLength(answering: .get, decodingContent: false)

        #expect(actual == expected)
    }

    @Test(
        "A Content-Length past Int64.max announces no length rather than overflowing",
        arguments: ["9223372036854775808", "18446744073709551616", String(repeating: "9", count: 10_000)]
    )
    func pastInt64MaxIsUnknown(fieldValue: String) {
        let expected: HTTPBody.Length = .unknown
        let sut = HTTPResponse(status: .ok, headerFields: [.contentLength: fieldValue])

        let actual = sut.announcedBodyLength(answering: .get, decodingContent: false)

        #expect(actual == expected)
    }

    // MARK: Lists

    @Test("42 sent as two field lines announces 42")
    func equalLinesAnnounceLength() {
        let expected: HTTPBody.Length = .known(42)
        let sut = HTTPResponse(status: .ok, headerFields: HTTPFields([HTTPField(name: .contentLength, value: "42"), HTTPField(name: .contentLength, value: "42")]))

        let actual = sut.announcedBodyLength(answering: .get, decodingContent: false)

        #expect(actual == expected)
    }

    @Test(
        "The same value repeated as a comma-separated list on one line announces it, with any optional whitespace and empty elements",
        arguments: ["42, 42", "42,42", "42 ,42", "42\t,\t42", "42 , 42 , 42", "42,", ", 42", "42, , 42", "042, 42"]
    )
    func equalListAnnouncesLength(fieldValue: String) {
        let expected: HTTPBody.Length = .known(42)
        let sut = HTTPResponse(status: .ok, headerFields: [.contentLength: fieldValue])

        let actual = sut.announcedBodyLength(answering: .get, decodingContent: false)

        #expect(actual == expected)
    }

    @Test("A list and a line of the same value announce it")
    func equalListAndLineAnnounceLength() {
        let expected: HTTPBody.Length = .known(42)
        let sut = HTTPResponse(status: .ok, headerFields: HTTPFields([HTTPField(name: .contentLength, value: "42, 42"), HTTPField(name: .contentLength, value: "42")]))

        let actual = sut.announcedBodyLength(answering: .get, decodingContent: false)

        #expect(actual == expected)
    }

    @Test("Differing values on two field lines announce no length")
    func differingLinesAreUnknown() {
        let expected: HTTPBody.Length = .unknown
        let sut = HTTPResponse(status: .ok, headerFields: HTTPFields([HTTPField(name: .contentLength, value: "42"), HTTPField(name: .contentLength, value: "43")]))

        let actual = sut.announcedBodyLength(answering: .get, decodingContent: false)

        #expect(actual == expected)
    }

    @Test(
        "A list holding differing values, or a value that isn't digits, announces no length",
        arguments: ["42, 43", "42, +42", "42, -42", "42 42", "42;42", ",", " , ", "42, 9223372036854775808"]
    )
    func invalidListIsUnknown(fieldValue: String) {
        let expected: HTTPBody.Length = .unknown
        let sut = HTTPResponse(status: .ok, headerFields: [.contentLength: fieldValue])

        let actual = sut.announcedBodyLength(answering: .get, decodingContent: false)

        #expect(actual == expected)
    }

    @Test("A valid line beside an empty one announces no length")
    func emptyLineBesideValidIsUnknown() {
        let expected: HTTPBody.Length = .unknown
        let sut = HTTPResponse(status: .ok, headerFields: HTTPFields([HTTPField(name: .contentLength, value: "42"), HTTPField(name: .contentLength, value: "")]))

        let actual = sut.announcedBodyLength(answering: .get, decodingContent: false)

        #expect(actual == expected)
    }

    // MARK: Precedence

    @Test(
        "A response to HEAD, a 1xx, a 204 or a 304 announces no content, whatever its Content-Length says (RFC 9112 §6.3, rule 1)",
        arguments: [
            (HTTPRequest.Method.head, HTTPResponse.Status.ok),
            (HTTPRequest.Method.get, HTTPResponse.Status.earlyHints),
            (HTTPRequest.Method.get, HTTPResponse.Status.noContent),
            (HTTPRequest.Method.get, HTTPResponse.Status.notModified),
        ]
    )
    func noContentResponsesAnnounceZero(method: HTTPRequest.Method, status: HTTPResponse.Status) {
        let expected: HTTPBody.Length = .known(0)
        let sut = HTTPResponse(status: status, headerFields: [.contentLength: "42"])

        let actual = sut.announcedBodyLength(answering: method, decodingContent: false)

        #expect(actual == expected)
    }

    @Test("Transfer-Encoding overrides Content-Length: a response with both announces no length (RFC 9112 §6.3, rule 3)")
    func transferEncodingOverridesContentLength() {
        let expected: HTTPBody.Length = .unknown
        let sut = HTTPResponse(status: .ok, headerFields: [.transferEncoding: "chunked", .contentLength: "42"])

        let actual = sut.announcedBodyLength(answering: .get, decodingContent: false)

        #expect(actual == expected)
    }

    @Test("A Content-Encoding announces no length to a transport that decodes the content, and the encoded length to one that doesn't")
    func contentEncodingHidesLengthWhenDecoded() {
        let expectedDecoded: HTTPBody.Length = .unknown
        let expectedUndecoded: HTTPBody.Length = .known(42)
        let sut = HTTPResponse(status: .ok, headerFields: [.contentEncoding: "gzip", .contentLength: "42"])

        let actualDecoded = sut.announcedBodyLength(answering: .get, decodingContent: true)
        let actualUndecoded = sut.announcedBodyLength(answering: .get, decodingContent: false)

        #expect(actualDecoded == expectedDecoded)
        #expect(actualUndecoded == expectedUndecoded)
    }
}
