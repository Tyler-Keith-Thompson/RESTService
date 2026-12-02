import RESTService
import Testing

@Suite("Product")
struct ProductTests {
    @Test("A product is a name and an optional version, each kept as written")
    func nameAndVersion() throws {
        let expectedName: String = "CERN-LineMode"
        let expectedVersion: String = "2.15"

        let actual = try Product(name: expectedName, version: expectedVersion)

        #expect(actual.name == expectedName)
        #expect(actual.version == expectedVersion)
    }

    @Test("A product without a version has none")
    func noVersion() throws {
        let expectedName: String = "libwww"

        let actual = try Product(name: expectedName)

        #expect(actual.name == expectedName)
        #expect(actual.version == nil)
    }

    @Test("A name and a version may be any token (RFC 9110 §5.6.2, §10.1.5)", arguments: [
        ("a", "1"), ("!#$%&'*+-.^_`|~", "0"), ("Mozilla", "5.0"), ("x", "2.17b3"), ("9", "!#$%&'*+-.^_`|~"),
    ])
    func anyToken(name: String, version: String) throws {
        let actual = try Product(name: name, version: version)

        #expect(actual.name == name)
        #expect(actual.version == version)
    }

    @Test("Products compare their name and version exactly, case included")
    func equality() throws {
        let sut = try Product(name: "CERN", version: "3.0")
        let same = try Product(name: "CERN", version: "3.0")
        let recased = try Product(name: "cern", version: "3.0")
        let otherVersion = try Product(name: "CERN", version: "3.1")
        let unversioned = try Product(name: "CERN")

        #expect(sut == same)
        #expect(sut.hashValue == same.hashValue)
        #expect(sut != recased)
        #expect(sut != otherVersion)
        #expect(sut != unversioned)
    }

    @Test("A name that isn't a token throws MalformedContextField", arguments: [
        "", " ", "a b", "a/b", "(a)", "a,b", "\"a\"", "caf\u{E9}", "a\u{01}", "a\t", "a;b",
    ])
    func malformedName(name: String) {
        #expect(throws: MalformedContextField()) { try Product(name: name, version: "1") }
    }

    @Test("A version that isn't a token throws MalformedContextField", arguments: [
        "", " ", "1 2", "1/2", "(1)", "1,2", "\"1\"", "1\u{E9}", "1\u{7F}",
    ])
    func malformedVersion(version: String) {
        #expect(throws: MalformedContextField()) { try Product(name: "a", version: version) }
    }
}
