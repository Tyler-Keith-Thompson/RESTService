import RESTService
import Testing

// A comment (RFC 9110 §5.6.5) is read and written by the User-Agent and Server fields; these
// tests reach it through User-Agent.
@Suite("Comment")
struct CommentTests {
    @Test("A comment reads as the text its parentheses enclose", arguments: [
        ("()", ""), ("(a)", "a"), ("( a b )", " a b "), ("(\t)", "\t"), ("(KHTML, like Gecko)", "KHTML, like Gecko"),
        ("(!\"#$%&'*+,-./:;<=>?@[]^_`{|}~)", "!\"#$%&'*+,-./:;<=>?@[]^_`{|}~"),
    ])
    func text(comment: String, expected: String) throws {
        let expectedRest: [ProductOrComment] = [.comment(expected)]

        let actual = try UserAgent("a " + comment)

        #expect(actual.rest == expectedRest)
    }

    @Test("A quoted-pair reads as the character after the backslash (RFC 9110 §5.6.4)", arguments: [
        ("(\\()", "("), ("(\\))", ")"), ("(\\\\)", "\\"), ("(\\a)", "a"), ("(\\ )", " "), ("(\\\t)", "\t"), ("(\\\")", "\""), ("(x\\(y\\)z)", "x(y)z"),
        ("(\\\u{E9})", "\u{E9}"),
    ])
    func quotedPair(comment: String, expected: String) throws {
        let expectedRest: [ProductOrComment] = [.comment(expected)]

        let actual = try UserAgent("a " + comment)

        #expect(actual.rest == expectedRest)
    }

    @Test("A nested comment is kept with its parentheses, so it reads as its escaped spelling does")
    func nested() throws {
        let expectedRest: [ProductOrComment] = [.comment("a (b (c)) d")]

        let nested = try UserAgent("x (a (b (c)) d)")
        let escaped = try UserAgent("x (a \\(b \\(c\\)\\) d)")

        #expect(nested.rest == expectedRest)
        #expect(escaped.rest == expectedRest)
        #expect(nested == escaped)
    }

    @Test("obs-text reads as its UTF-8 characters, and as U+FFFD where it isn't UTF-8 (RFC 9110 §5.6.5)")
    func obsText() throws {
        let expectedRest: [ProductOrComment] = [.comment("caf\u{E9} \u{1F600}")]
        let expectedInvalid: [ProductOrComment] = [.comment("x\u{FFFD}y")]
        let invalid = String(decoding: Array("a (x".utf8) + [0xFF] + Array("y)".utf8), as: UTF8.self)

        let actual = try UserAgent("a (caf\u{E9} \u{1F600})")
        let actualInvalid = try UserAgent(invalid)

        #expect(actual.rest == expectedRest)
        #expect(actualInvalid.rest == expectedInvalid)
    }

    @Test("A comment nested 32 deep, counting the outermost, parses")
    func atDepthLimit() throws {
        let depth: Int = 32
        let fieldValue: String = "a " + String(repeating: "(", count: depth) + "x" + String(repeating: ")", count: depth)
        let expectedText: String = String(repeating: "(", count: depth - 1) + "x" + String(repeating: ")", count: depth - 1)
        let expectedRest: [ProductOrComment] = [.comment(expectedText)]

        let actual = try UserAgent(fieldValue)

        #expect(actual.rest == expectedRest)
    }

    @Test("A comment nested 33 deep throws MalformedContextField")
    func pastDepthLimit() {
        let depth: Int = 33
        let fieldValue: String = "a " + String(repeating: "(", count: depth) + "x" + String(repeating: ")", count: depth)

        #expect(throws: MalformedContextField()) { try UserAgent(fieldValue) }
    }

    @Test("A comment nested a hundred thousand deep throws rather than overflowing the stack")
    func deepNesting() {
        let depth: Int = 100_000
        let fieldValue: String = "a " + String(repeating: "(", count: depth) + String(repeating: ")", count: depth)

        #expect(throws: MalformedContextField()) { try UserAgent(fieldValue) }
    }

    @Test("Text that held parentheses or backslashes is sent escaped, and reads back the same", arguments: [
        "a (b) c", "(", ")", "\\", "((x))", "x\\(y", "", " ", "\t", "\"q\"",
    ])
    func roundTrip(text: String) throws {
        let sut = try UserAgent(Product(name: "a"), [.comment(text)])
        let expectedRest: [ProductOrComment] = [.comment(text)]

        let actual = try UserAgent(sut.fieldValue)

        #expect(actual.rest == expectedRest)
    }

    @Test("A comment that isn't closed, or holds a byte no comment can, throws MalformedContextField", arguments: [
        "a (", "a (b", "a ((b)", "a (b\\)", "a (\\", "a (\u{00})", "a (\u{01})", "a (\n)", "a (\r)", "a (\u{7F})", "a (\\\u{01})", "a (\\\n)",
    ])
    func malformed(fieldValue: String) {
        #expect(throws: MalformedContextField()) { try UserAgent(fieldValue) }
    }
}
