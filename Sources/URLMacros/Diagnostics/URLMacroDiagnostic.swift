import SwiftDiagnostics

/// An error `#URL` reports where its argument can't become a URL.
// The messages are those of swift-syntax's own example of the macro
// (Examples/Sources/MacroExamples/Implementation/Expression/URLMacro.swift), so a reader who
// knows that example recognizes them.
enum URLMacroDiagnostic: DiagnosticMessage {
    /// The argument isn't one string literal, or the literal has interpolation.
    case requiresStaticStringLiteral
    /// The literal, as written, isn't a URL.
    case malformedURL(String)

    var message: String {
        switch self {
        case .requiresStaticStringLiteral:
            "#URL requires a static string literal"
        case .malformedURL(let literal):
            "malformed url: \(literal)"
        }
    }

    var diagnosticID: MessageID {
        switch self {
        case .requiresStaticStringLiteral:
            MessageID(domain: "URLMacros", id: "requiresStaticStringLiteral")
        case .malformedURL:
            MessageID(domain: "URLMacros", id: "malformedURL")
        }
    }

    var severity: DiagnosticSeverity { .error }
}
