import HTTPTypes
import RESTService
import Testing

@Suite("ContentEncoding")
struct ContentEncodingTests {
    // MARK: Parsing

    @Test("RFC 9110 §8.4's example parses to its one coding")
    func rfcExample() throws {
        let expected: [ContentCoding] = [.gzip]
        let expectedNames: [String] = ["gzip"]

        let actual = try ContentEncoding("gzip")

        #expect(actual.codings == expected)
        #expect(actual.codings.map(\.name) == expectedNames)
    }

    @Test("Codings are listed in the order they were applied, each as written, a coding listed twice kept twice")
    func order() throws {
        let expectedNames: [String] = ["deflate", "X-GZIP", "br", "gzip"]

        let actual = try ContentEncoding("deflate, X-GZIP,br ,gzip")

        #expect(actual.codings.map(\.name) == expectedNames)
    }

    @Test("Any token is a content coding (RFC 9110 §8.4.1), registered or not", arguments: [
        "a", "br", "zstd", "aes128gcm", "x-custom", "9", "!#$%&'*+-.^_`|~", "identity",
    ])
    func anyToken(fieldValue: String) throws {
        let expectedNames: [String] = [fieldValue]

        let actual = try ContentEncoding(fieldValue)

        #expect(actual.codings.map(\.name) == expectedNames)
    }

    @Test("An empty value, or one of empty elements, is no codings (RFC 9110 §5.6.1)", arguments: ["", " ", "\t", ",", " , ,\t"])
    func emptyValue(fieldValue: String) throws {
        let expected: [ContentCoding] = []

        let actual = try ContentEncoding(fieldValue)

        #expect(actual.codings == expected)
    }

    @Test("Optional whitespace and empty elements around and between codings are skipped (RFC 9110 §5.6.1.2)")
    func recipientListForm() throws {
        let expected: [ContentCoding] = [.gzip, .deflate]

        let actual = try ContentEncoding(" ,\tgzip , ,deflate,\t")

        #expect(actual.codings == expected)
    }

    @Test("A field on two lines reads as one list, in order")
    func repeatedField() throws {
        var fields = HTTPFields()
        fields.append(HTTPField(name: .contentEncoding, value: "deflate"))
        fields.append(HTTPField(name: .contentEncoding, value: "gzip"))
        let expected: [ContentCoding] = [.deflate, .gzip]

        let actual = try fields.value(ContentEncoding.self)

        #expect(actual?.codings == expected)
    }

    @Test("A response without Content-Encoding reads as nil")
    func absentIsNil() throws {
        let fields: HTTPFields = [.contentType: "text/plain"]

        let actual = try fields.value(ContentEncoding.self)

        #expect(actual == nil)
    }

    // MARK: Equality

    @Test("Content codings compare case-insensitively (RFC 9110 §8.4.1)", arguments: [
        ("gzip", "GZIP"), ("Deflate", "deflate"), ("BR", "br"), ("x-Custom", "X-cUSTOM"),
    ])
    func caseInsensitive(name: String, other: String) throws {
        let sut = try ContentCoding(name)
        let recased = try ContentCoding(other)

        #expect(sut == recased)
        #expect(sut.hashValue == recased.hashValue)
    }

    @Test("x-gzip is gzip (RFC 9110 §8.4.1.3) and x-compress is compress (§8.4.1.1), in any case", arguments: [
        ("x-gzip", ContentCoding.gzip), ("X-GZIP", ContentCoding.gzip), ("x-compress", ContentCoding.compress), ("X-Compress", ContentCoding.compress),
    ])
    func aliases(name: String, expected: ContentCoding) throws {
        let actual = try ContentCoding(name)

        #expect(actual == expected)
        #expect(actual.hashValue == expected.hashValue)
        #expect(actual.name == name)
    }

    @Test("Other codings differ, x-deflate is not deflate, and gzip is not compress")
    func distinct() throws {
        let xDeflate = try ContentCoding("x-deflate")
        let xGzipped = try ContentCoding("x-gzipped")

        #expect(ContentCoding.gzip != ContentCoding.compress)
        #expect(ContentCoding.gzip != ContentCoding.deflate)
        #expect(xDeflate != ContentCoding.deflate)
        #expect(xGzipped != ContentCoding.gzip)
    }

    @Test("A list equals another of the same codings in the same order, aliases and case aside")
    func listEquality() throws {
        let sut = try ContentEncoding("deflate, gzip")
        let aliased = try ContentEncoding("DEFLATE, x-gzip")
        let reordered = try ContentEncoding("gzip, deflate")
        let shorter = try ContentEncoding("deflate")

        #expect(sut == aliased)
        #expect(sut.hashValue == aliased.hashValue)
        #expect(sut != reordered)
        #expect(sut != shorter)
    }

    @Test("The registered codings are named as RFC 9110 §8.4.1 names them")
    func registeredNames() {
        let expected: [String] = ["compress", "deflate", "gzip"]

        let actual = [ContentCoding.compress, ContentCoding.deflate, ContentCoding.gzip].map(\.name)

        #expect(actual == expected)
    }

    // MARK: Serializing

    @Test("The value is sent as its codings in order, as written, separated by a comma and a space; empty for none")
    func serializing() throws {
        let sut = try ContentEncoding([.deflate, ContentCoding("X-GZIP")])
        let empty = ContentEncoding([])
        let expected: String = "deflate, X-GZIP"
        let expectedEmpty: String = ""
        var fields = HTTPFields()

        fields.setValue(sut)

        #expect(sut.fieldValue == expected)
        #expect(empty.fieldValue == expectedEmpty)
        #expect(fields[.contentEncoding] == expected)
    }

    // MARK: Errors

    @Test("An element that isn't a token, or two codings with no comma between them, throws MalformedRepresentationMetadata", arguments: [
        "gzip deflate", "gzip;q=1", "gzip/1", "\"gzip\"", "gzip=1", "g(zip)", "gz\u{E9}p", "gzip\u{01}", "gzip\n", "[gzip]", "gzip@",
    ])
    func malformed(fieldValue: String) {
        #expect(throws: MalformedRepresentationMetadata()) { try ContentEncoding(fieldValue) }
    }

    @Test("A coding name that isn't a token throws MalformedRepresentationMetadata", arguments: [
        "", " ", "gzip ", "g zip", "gzip,deflate", "gz\u{E9}p", "a/b", "\"a\"",
    ])
    func buildingMalformed(name: String) {
        #expect(throws: MalformedRepresentationMetadata()) { try ContentCoding(name) }
    }
}
