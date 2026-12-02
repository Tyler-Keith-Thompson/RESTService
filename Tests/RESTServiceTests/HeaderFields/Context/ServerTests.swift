import HTTPTypes
import RESTService
import Testing

@Suite("Server")
struct ServerTests {
    @Test("RFC 9110 §10.2.4's example parses to its two products")
    func rfcExample() throws {
        let expectedProduct = try Product(name: "CERN", version: "3.0")
        let expectedRest: [ProductOrComment] = [.product(try Product(name: "libwww", version: "2.17"))]

        let actual = try Server("CERN/3.0 libwww/2.17")

        #expect(actual.product == expectedProduct)
        #expect(actual.rest == expectedRest)
    }

    @Test("Products and comments are read in order, with any spaces and tabs between and around them")
    func productsAndComments() throws {
        let expected: [ProductOrComment] = [
            .product(try Product(name: "Apache", version: "2.4.62")),
            .comment("Unix"),
            .product(try Product(name: "OpenSSL", version: "3.0.13")),
            .comment("a (b)"),
        ]

        let actual = try Server(" Apache/2.4.62 (Unix)\tOpenSSL/3.0.13  (a (b))\t")

        #expect(actual.elements == expected)
    }

    @Test("A response's Server reads through HTTPFields, and one without reads as nil")
    func readThroughFields() throws {
        let fields: HTTPFields = [.server: "nginx"]
        let empty: HTTPFields = [.contentType: "text/plain"]
        let expected = try Server(Product(name: "nginx"))

        let actual = try fields.value(Server.self)

        #expect(actual == expected)
        #expect(try empty.value(Server.self) == nil)
    }

    @Test("The value is sent with a single space between elements, each comment escaping only (, ) and \\")
    func serializing() throws {
        let sut = try Server(Product(name: "CERN", version: "3.0"), [.comment("x (y) \\"), .product(Product(name: "libwww", version: "2.17"))])
        let expected: String = "CERN/3.0 (x \\(y\\) \\\\) libwww/2.17"
        var fields = HTTPFields()

        fields.setValue(sut)

        #expect(sut.fieldValue == expected)
        #expect(fields[.server] == expected)
    }

    @Test("A value built from its parts equals the one parsed from its serialization, and values compare their elements in order")
    func equality() throws {
        let sut = try Server(Product(name: "a", version: "1"), [.comment("b"), .product(Product(name: "c"))])
        let reordered = try Server(Product(name: "a", version: "1"), [.product(Product(name: "c")), .comment("b")])

        let actual = try Server(sut.fieldValue)

        #expect(actual == sut)
        #expect(actual.hashValue == sut.hashValue)
        #expect(actual != reordered)
    }

    @Test("A Server on two lines throws, as its lines are joined with a comma")
    func repeatedField() {
        var fields = HTTPFields()
        fields.append(HTTPField(name: .server, value: "a/1"))
        fields.append(HTTPField(name: .server, value: "b/2"))

        #expect(throws: MalformedContextField()) { try fields.value(Server.self) }
    }

    @Test("A value that isn't products and comments separated by spaces or tabs throws MalformedContextField", arguments: [
        "", "\t", "(Unix)", "Apache/", "Apache/2.4(Unix)", "Apache/2.4 (Unix", "Apache, nginx", "/2.4", "Apache/2.4 (\u{01})", "caf\u{E9}",
    ])
    func malformed(fieldValue: String) {
        #expect(throws: MalformedContextField()) { try Server(fieldValue) }
    }

    @Test("A comment holding a control character other than a tab throws MalformedContextField when built", arguments: [
        "\u{00}", "\n", "\u{7F}",
    ])
    func buildingMalformedComment(text: String) throws {
        let product = try Product(name: "a")

        #expect(throws: MalformedContextField()) { try Server(product, [.comment(text)]) }
    }
}
