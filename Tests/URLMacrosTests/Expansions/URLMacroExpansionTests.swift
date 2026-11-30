// What `#URL` expands a literal URL to: `URL(string:)` with the literal as written, unwrapped.
// Each test is self-contained.

import SwiftSyntax
import SwiftSyntaxMacroExpansion
import SwiftSyntaxMacrosGenericTestSupport
import Testing
import URLMacros

@Suite("#URL: expansions")
struct URLMacroExpansionTests {
    @Test("A literal URL expands to URL(string:) with the literal, unwrapped")
    func literalExpands() {
        let source = """
            let url = #URL("https://swift.org/")
            """
        let expected = """
            let url = URL(string: "https://swift.org/")!
            """

        assertMacroExpansion(
            source,
            expandedSource: expected,
            macroSpecs: ["URL": MacroSpec(type: URLMacro.self)],
            failureHandler: { Issue.record("\($0.message)") }
        )
    }

    @Test("A URL with every RFC 3986 component expands")
    func everyComponentExpands() {
        let source = """
            let url = #URL("https://user@example.com:8443/a/b;c?d=e&f#g")
            """
        let expected = """
            let url = URL(string: "https://user@example.com:8443/a/b;c?d=e&f#g")!
            """

        assertMacroExpansion(
            source,
            expandedSource: expected,
            macroSpecs: ["URL": MacroSpec(type: URLMacro.self)],
            failureHandler: { Issue.record("\($0.message)") }
        )
    }

    @Test("A relative reference of one character expands: RFC 3986 allows it as written")
    func oneCharacterExpands() {
        let source = """
            let url = #URL("a")
            """
        let expected = """
            let url = URL(string: "a")!
            """

        assertMacroExpansion(
            source,
            expandedSource: expected,
            macroSpecs: ["URL": MacroSpec(type: URLMacro.self)],
            failureHandler: { Issue.record("\($0.message)") }
        )
    }

    @Test("A raw string literal expands as written")
    func rawLiteralExpands() {
        let source = """
            let url = #URL(#"https://example.com/%22quoted%22"#)
            """
        let expected = """
            let url = URL(string: #"https://example.com/%22quoted%22"#)!
            """

        assertMacroExpansion(
            source,
            expandedSource: expected,
            macroSpecs: ["URL": MacroSpec(type: URLMacro.self)],
            failureHandler: { Issue.record("\($0.message)") }
        )
    }

    @Test("A literal is checked by its value: an escape that gives a URL character expands, escape kept")
    func escapeCheckedByValue() {
        let source = #"""
            let url = #URL("https://example.com/\u{61}")
            """#
        let expected = #"""
            let url = URL(string: "https://example.com/\u{61}")!
            """#

        assertMacroExpansion(
            source,
            expandedSource: expected,
            macroSpecs: ["URL": MacroSpec(type: URLMacro.self)],
            failureHandler: { Issue.record("\($0.message)") }
        )
    }

    @Test("A multi-line literal holding a URL on one line expands")
    func multiLineLiteralExpands() {
        let source = #"""
            let url = #URL("""
                https://swift.org/
                """)
            """#
        let expected = #"""
            let url = URL(string: """
                https://swift.org/
                """)!
            """#

        assertMacroExpansion(
            source,
            expandedSource: expected,
            macroSpecs: ["URL": MacroSpec(type: URLMacro.self)],
            failureHandler: { Issue.record("\($0.message)") }
        )
    }
}
