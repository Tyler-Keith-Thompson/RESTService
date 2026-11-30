// What `#URL`'s expansion gives at run time: the URL the literal holds. Each test is
// self-contained.

import Foundation
import Testing
import URLMacro

@Suite("#URL")
struct URLTests {
    @Test("A literal URL gives the URL URL(string:) parses from it")
    func literalGivesItsURL() throws {
        let expected: URL = try #require(URL(string: "https://swift.org/documentation/"))

        let actual: URL = #URL("https://swift.org/documentation/")

        #expect(actual == expected)
    }

    @Test("Every component of the literal is kept")
    func componentsKept() {
        let expectedScheme: String = "https"
        let expectedUser: String = "user"
        let expectedHost: String = "example.com"
        let expectedPort: Int = 8443
        let expectedPath: String = "/a/b"
        let expectedQuery: String = "c=d&e"
        let expectedFragment: String = "f"

        let actual: URL = #URL("https://user@example.com:8443/a/b?c=d&e#f")

        #expect(actual.scheme == expectedScheme)
        #expect(actual.user == expectedUser)
        #expect(actual.host == expectedHost)
        #expect(actual.port == expectedPort)
        #expect(actual.path == expectedPath)
        #expect(actual.query == expectedQuery)
        #expect(actual.fragment == expectedFragment)
    }

    @Test("A relative reference stays relative")
    func relativeStaysRelative() {
        let expectedString: String = "items?page=2"

        let actual: URL = #URL("items?page=2")

        #expect(actual.relativeString == expectedString)
        #expect(actual.scheme == nil)
    }

    @Test("A raw literal gives the URL its characters spell")
    func rawLiteral() {
        let expectedString: String = "https://example.com/%22q%22"

        let actual: URL = #URL(#"https://example.com/%22q%22"#)

        #expect(actual.absoluteString == expectedString)
    }

    @Test("An escape in the literal gives the character it stands for")
    func escapeInLiteral() {
        let expectedPath: String = "/a"

        let actual: URL = #URL("https://example.com/\u{61}")

        #expect(actual.path == expectedPath)
    }

    @Test("A percent-encoded character stays encoded in the URL's string")
    func percentEncodingKept() {
        let expectedString: String = "https://example.com/a%20b"
        let expectedPath: String = "/a b"

        let actual: URL = #URL("https://example.com/a%20b")

        #expect(actual.absoluteString == expectedString)
        #expect(actual.path == expectedPath)
    }
}
