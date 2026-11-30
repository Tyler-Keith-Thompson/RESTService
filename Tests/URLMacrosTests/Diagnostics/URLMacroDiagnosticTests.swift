// What `#URL` refuses, each with its error at the argument and no expansion. Each test is
// self-contained.

import SwiftSyntax
import SwiftSyntaxMacroExpansion
import SwiftSyntaxMacrosGenericTestSupport
import Testing
import URLMacros

@Suite("#URL: refusals")
struct URLMacroDiagnosticTests {
    @Test("An empty literal is malformed")
    func emptyRefused() {
        let source = """
            let url = #URL("")
            """
        let expectedMessage: String = #"malformed url: """#
        let expectedLine: Int = 1
        let expectedColumn: Int = 16

        assertMacroExpansion(
            source,
            expandedSource: source,
            diagnostics: [DiagnosticSpec(message: expectedMessage, line: expectedLine, column: expectedColumn)],
            macroSpecs: ["URL": MacroSpec(type: URLMacro.self)],
            failureHandler: { Issue.record("\($0.message)") }
        )
    }

    @Test("An IPv6 host without its closing bracket is malformed")
    func unclosedIPv6Refused() {
        let source = """
            let url = #URL("http://[::1")
            """
        let expectedMessage: String = #"malformed url: "http://[::1""#
        let expectedLine: Int = 1
        let expectedColumn: Int = 16

        assertMacroExpansion(
            source,
            expandedSource: source,
            diagnostics: [DiagnosticSpec(message: expectedMessage, line: expectedLine, column: expectedColumn)],
            macroSpecs: ["URL": MacroSpec(type: URLMacro.self)],
            failureHandler: { Issue.record("\($0.message)") }
        )
    }

    @Test("A space is malformed, though URL(string:) would percent-encode it")
    func spaceRefused() {
        let source = """
            let url = #URL("https://example.com/a b")
            """
        let expectedMessage: String = #"malformed url: "https://example.com/a b""#
        let expectedLine: Int = 1
        let expectedColumn: Int = 16

        assertMacroExpansion(
            source,
            expandedSource: source,
            diagnostics: [DiagnosticSpec(message: expectedMessage, line: expectedLine, column: expectedColumn)],
            macroSpecs: ["URL": MacroSpec(type: URLMacro.self)],
            failureHandler: { Issue.record("\($0.message)") }
        )
    }

    @Test("A literal is checked by its value: an escaped backslash is malformed")
    func escapedBackslashRefused() {
        let source = #"""
            let url = #URL("https://example.com/\\")
            """#
        let expectedMessage: String = #"malformed url: "https://example.com/\\""#
        let expectedLine: Int = 1
        let expectedColumn: Int = 16

        assertMacroExpansion(
            source,
            expandedSource: source,
            diagnostics: [DiagnosticSpec(message: expectedMessage, line: expectedLine, column: expectedColumn)],
            macroSpecs: ["URL": MacroSpec(type: URLMacro.self)],
            failureHandler: { Issue.record("\($0.message)") }
        )
    }

    @Test("A variable is refused: the URL must be a literal")
    func variableRefused() {
        let source = """
            let url = #URL(address)
            """
        let expectedMessage: String = "#URL requires a static string literal"
        let expectedLine: Int = 1
        let expectedColumn: Int = 16

        assertMacroExpansion(
            source,
            expandedSource: source,
            diagnostics: [DiagnosticSpec(message: expectedMessage, line: expectedLine, column: expectedColumn)],
            macroSpecs: ["URL": MacroSpec(type: URLMacro.self)],
            failureHandler: { Issue.record("\($0.message)") }
        )
    }

    @Test("An interpolated literal is refused")
    func interpolationRefused() {
        let source = #"""
            let url = #URL("https://\(host)/")
            """#
        let expectedMessage: String = "#URL requires a static string literal"
        let expectedLine: Int = 1
        let expectedColumn: Int = 16

        assertMacroExpansion(
            source,
            expandedSource: source,
            diagnostics: [DiagnosticSpec(message: expectedMessage, line: expectedLine, column: expectedColumn)],
            macroSpecs: ["URL": MacroSpec(type: URLMacro.self)],
            failureHandler: { Issue.record("\($0.message)") }
        )
    }

    @Test("Two literals are refused, at the macro")
    func twoArgumentsRefused() {
        let source = """
            let url = #URL("https://swift.org/", "https://example.com/")
            """
        let expectedMessage: String = "#URL requires a static string literal"
        let expectedLine: Int = 1
        let expectedColumn: Int = 11

        assertMacroExpansion(
            source,
            expandedSource: source,
            diagnostics: [DiagnosticSpec(message: expectedMessage, line: expectedLine, column: expectedColumn)],
            macroSpecs: ["URL": MacroSpec(type: URLMacro.self)],
            failureHandler: { Issue.record("\($0.message)") }
        )
    }

    @Test("No argument is refused, at the macro")
    func noArgumentRefused() {
        let source = """
            let url = #URL()
            """
        let expectedMessage: String = "#URL requires a static string literal"
        let expectedLine: Int = 1
        let expectedColumn: Int = 11

        assertMacroExpansion(
            source,
            expandedSource: source,
            diagnostics: [DiagnosticSpec(message: expectedMessage, line: expectedLine, column: expectedColumn)],
            macroSpecs: ["URL": MacroSpec(type: URLMacro.self)],
            failureHandler: { Issue.record("\($0.message)") }
        )
    }
}
