import HTTPTypes
import RESTService
import Testing

@Suite("UserAgent")
struct UserAgentTests {
    // MARK: Parsing

    @Test("RFC 9110 §10.1.5's example parses to its two products")
    func rfcExample() throws {
        let expectedProduct = try Product(name: "CERN-LineMode", version: "2.15")
        let expectedRest: [ProductOrComment] = [.product(try Product(name: "libwww", version: "2.17b3"))]

        let actual = try UserAgent("CERN-LineMode/2.15 libwww/2.17b3")

        #expect(actual.product == expectedProduct)
        #expect(actual.rest == expectedRest)
    }

    @Test("Products and comments are read in order, each comment as its text")
    func productsAndComments() throws {
        let expected: [ProductOrComment] = [
            .product(try Product(name: "Mozilla", version: "5.0")),
            .comment("Macintosh; Intel Mac OS X 10_15_7"),
            .product(try Product(name: "AppleWebKit", version: "605.1.15")),
            .comment("KHTML, like Gecko"),
            .product(try Product(name: "Version", version: "18.1")),
            .product(try Product(name: "Safari", version: "605.1.15")),
        ]
        let fieldValue: String = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.1 Safari/605.1.15"

        let actual = try UserAgent(fieldValue)

        #expect(actual.elements == expected)
    }

    @Test("A single product, with or without a version, is a whole value")
    func singleProduct() throws {
        let expectedVersioned = try Product(name: "curl", version: "8.7.1")
        let expectedUnversioned = try Product(name: "curl")
        let expectedRest: [ProductOrComment] = []

        let versioned = try UserAgent("curl/8.7.1")
        let unversioned = try UserAgent("curl")

        #expect(versioned.product == expectedVersioned)
        #expect(versioned.rest == expectedRest)
        #expect(unversioned.product == expectedUnversioned)
        #expect(unversioned.rest == expectedRest)
    }

    @Test("Several comments may follow one product, and a comment may follow the last")
    func severalComments() throws {
        let expectedRest: [ProductOrComment] = [.comment("a"), .comment(""), .comment("b c")]

        let actual = try UserAgent("x/1 (a) () (b c)")

        #expect(actual.rest == expectedRest)
    }

    @Test("Required whitespace may be any run of spaces and tabs (RFC 9110 §5.6.3)", arguments: [
        "a/1 b (c)", "a/1  b\t(c)", "a/1\tb \t (c)", "a/1\t\tb   (c)",
    ])
    func requiredWhitespace(fieldValue: String) throws {
        let expected: [ProductOrComment] = [.product(try Product(name: "a", version: "1")), .product(try Product(name: "b")), .comment("c")]

        let actual = try UserAgent(fieldValue)

        #expect(actual.elements == expected)
    }

    @Test("Spaces and tabs around the value are ignored")
    func optionalWhitespaceAround() throws {
        let expected: [ProductOrComment] = [.product(try Product(name: "a", version: "1")), .comment("b")]

        let actual = try UserAgent(" \ta/1 (b)\t ")

        #expect(actual.elements == expected)
    }

    @Test("A User-Agent reads through HTTPFields, and a request without one reads as nil")
    func readThroughFields() throws {
        let fields: HTTPFields = [.userAgent: "CERN-LineMode/2.15 libwww/2.17b3"]
        let empty: HTTPFields = [.accept: "*/*"]
        let expected = try UserAgent(Product(name: "CERN-LineMode", version: "2.15"), [.product(Product(name: "libwww", version: "2.17b3"))])

        let actual = try fields.value(UserAgent.self)

        #expect(actual == expected)
        #expect(try empty.value(UserAgent.self) == nil)
    }

    @Test("A User-Agent on two lines throws, as its lines are joined with a comma")
    func repeatedField() {
        var fields = HTTPFields()
        fields.append(HTTPField(name: .userAgent, value: "a/1"))
        fields.append(HTTPField(name: .userAgent, value: "b/2"))

        #expect(throws: MalformedContextField()) { try fields.value(UserAgent.self) }
    }

    // MARK: Building and equality

    @Test("A value built from its parts equals the one parsed from its serialization")
    func builtEqualsParsed() throws {
        let sut = try UserAgent(Product(name: "Example", version: "2.4"), [.comment("iOS 18.1; arm64"), .product(Product(name: "RESTService", version: "1.0"))])

        let actual = try UserAgent(sut.fieldValue)

        #expect(actual == sut)
        #expect(actual.hashValue == sut.hashValue)
    }

    @Test("Values compare their elements in order")
    func equality() throws {
        let sut = try UserAgent("a/1 (b) c")
        let respaced = try UserAgent("a/1\t (b)  c ")
        let reordered = try UserAgent("a/1 c (b)")
        let shorter = try UserAgent("a/1 (b)")

        #expect(sut == respaced)
        #expect(sut.hashValue == respaced.hashValue)
        #expect(sut != reordered)
        #expect(sut != shorter)
    }

    @Test("The elements are the first product, then the rest")
    func elements() throws {
        let product = try Product(name: "a")
        let rest: [ProductOrComment] = [.comment("b"), .product(try Product(name: "c", version: "2"))]
        let expected: [ProductOrComment] = [.product(product)] + rest

        let actual = try UserAgent(product, rest).elements

        #expect(actual == expected)
    }

    // MARK: Serializing

    @Test("The value is sent with a single space between elements (RFC 9110 §5.6.3)")
    func serializing() throws {
        let sut = try UserAgent("CERN-LineMode/2.15\t \tlibwww/2.17b3   (comment)")
        let expected: String = "CERN-LineMode/2.15 libwww/2.17b3 (comment)"
        var fields = HTTPFields()

        fields.setValue(sut)

        #expect(sut.fieldValue == expected)
        #expect(fields[.userAgent] == expected)
    }

    @Test("A comment is sent escaping only (, ) and \\ (RFC 9110 §5.6.4)")
    func serializingComment() throws {
        let sut = try UserAgent(Product(name: "a"), [.comment("x (y) \\ \"z\"; é\t")])
        let expected: String = "a (x \\(y\\) \\\\ \"z\"; é\t)"

        let actual = sut.fieldValue

        #expect(actual == expected)
    }

    // MARK: Errors

    @Test("A value that isn't products and comments separated by spaces or tabs throws MalformedContextField", arguments: [
        "", " ", "(a)", "(a) b/1", "/1", "a/", "a//1", "a/1/2", "a/1(b)", "a/1 (b)c", "a, b", "a/1, b/2", "a;b", "\"a\"", "caf\u{E9}/1",
        "a/1 /2", "a\u{01}", "a/1\n b", "a/1 [b]", "a (b", "a b)", "a (b))", "a (\u{01})", "a (\\\u{01})", "a (\\",
    ])
    func malformed(fieldValue: String) {
        #expect(throws: MalformedContextField()) { try UserAgent(fieldValue) }
    }

    @Test("A comment holding a control character other than a tab throws MalformedContextField when built", arguments: [
        "\u{00}", "a\u{01}", "\n", "\r", "\u{1F}", "\u{7F}",
    ])
    func buildingMalformedComment(text: String) throws {
        let product = try Product(name: "a")

        #expect(throws: MalformedContextField()) { try UserAgent(product, [.comment(text)]) }
    }
}
