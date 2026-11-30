// Property test against a naive reference: a string built from URL pieces and characters URLs
// don't allow, written as a Swift literal with its quotes, backslashes and line breaks escaped,
// expands exactly when Foundation parses the string as a URL without percent-encoding anything, to
// URL(string:) with the literal as written, and otherwise is refused as malformed.
// propertyCheck draws only each case's seed, with the generator's raw next(); the case's values
// come from a SwiftPRNG generator with that seed through its platform-stable draws, so a failure's
// reported input is a seed that reproduces it on every platform and Swift release, with `seeds`
// set to `Gen<UInt64>.always(<seed>)`.

import Foundation
import Generators
import PropertyBased
import RESTServiceTestSupport
import Sampling
import SwiftSyntax
import SwiftSyntaxMacroExpansion
import SwiftSyntaxMacrosGenericTestSupport
import Testing
import URLMacros

@Suite("#URL: expansions, properties")
struct URLMacroPropertyTests {
    @Test("A literal expands exactly when its value is a URL as written", .tags(.randomized))
    func expandsExactlyForURLs() async {
        let pieces: [String] = [
            "https://", "http://", "mailto:", "example.com", ":8080", "[::1]", "/", "a", "?q=1", "&", "#f",
            "%41", "%", " ", "\"", "\\", "\n", "é", "[", "]", "{", "|", "@", ":",
        ]
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 200, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            // `element(in:)` gives nil only for an empty collection, which `pieces` isn't.
            let value = (0 ..< generator.integer(in: 0 ... 6)).compactMap { _ in generator.element(in: pieces) }.joined()
            // The reference's own escaping, written out rather than shared with the macro.
            let escaped = value
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
                .replacingOccurrences(of: "\n", with: "\\n")
            let literal = "\"\(escaped)\""
            let source = "let url = #URL(\(literal))"
            let isURL = URL(string: value, encodingInvalidCharacters: false) != nil
            let expected = isURL ? "let url = URL(string: \(literal))!" : source
            let expectedDiagnostics = isURL ? [] : [DiagnosticSpec(message: "malformed url: \(literal)", line: 1, column: 16)]

            assertMacroExpansion(
                source,
                expandedSource: expected,
                diagnostics: expectedDiagnostics,
                macroSpecs: ["URL": MacroSpec(type: URLMacro.self)],
                failureHandler: { Issue.record("\(value.debugDescription): \($0.message)") }
            )
        }
    }
}
