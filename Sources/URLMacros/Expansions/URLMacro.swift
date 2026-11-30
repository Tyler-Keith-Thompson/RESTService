import Foundation
import SwiftDiagnostics
import SwiftParser
import SwiftSyntax
import SwiftSyntaxMacros

/// `#URL("…")`: a string literal checked as a URL at compile time, expanded to a non-optional
/// `URL`.
// The spelling (`#URL(_:)`, taking a `String`), the expansion (`URL(string: <literal>)!`) and the
// diagnostics follow swift-syntax's example macro
// (Examples/Sources/MacroExamples/Implementation/Expression/URLMacro.swift). swift-foundation has
// no proposal for a `#URL` (none among its Proposals through 0042), so that example is the
// reference. Two departures: the literal's value is read with `representedLiteralValue`, so
// escapes, raw strings and multi-line literals are checked as the value the program gets rather
// than as the characters in the source, and the check refuses a literal that parses only once
// Foundation percent-encodes it (see `isURL`).
public enum URLMacro: ExpressionMacro {
    public static func expansion(
        of node: some FreestandingMacroExpansionSyntax,
        in context: some MacroExpansionContext
    ) throws -> ExprSyntax {
        guard node.arguments.count == 1, let argument = node.arguments.first?.expression else {
            throw DiagnosticsError(diagnostics: [Diagnostic(node: node, message: URLMacroDiagnostic.requiresStaticStringLiteral)])
        }
        guard let literal = argument.as(StringLiteralExprSyntax.self), let value = literal.representedLiteralValue else {
            throw DiagnosticsError(diagnostics: [Diagnostic(node: argument, message: URLMacroDiagnostic.requiresStaticStringLiteral)])
        }
        guard value.isURL else {
            throw DiagnosticsError(diagnostics: [Diagnostic(node: argument, message: URLMacroDiagnostic.malformedURL(literal.trimmedDescription))])
        }
        // The force unwrap can't fire: the guard above parsed this literal's value without
        // percent-encoding anything, so it is a URL RFC 3986 allows as written, and the lenient
        // `URL(string:)` the program calls accepts every such URL on each platform the package
        // supports, all of which parse URLs with swift-foundation's RFC 3986 parser, as the
        // compiler did. A trap beats an optional or a thrown error here: no caller could do
        // anything with a failure for a literal the compiler has already accepted.
        return "URL(string: \(literal.trimmed))!"
    }
}

extension String {
    /// Whether Foundation reads the string as a URL exactly as written, percent-encoding nothing.
    // Strict rather than `URL(string:)`'s default, which percent-encodes characters RFC 3986
    // doesn't allow (a space, say) and so accepts nearly anything. A URL valid as written parses
    // the same under the strict and the lenient reading, so the expansion's `URL(string:)` gives
    // the URL that was checked.
    fileprivate var isURL: Bool {
        URL(string: self, encodingInvalidCharacters: false) != nil
    }
}
