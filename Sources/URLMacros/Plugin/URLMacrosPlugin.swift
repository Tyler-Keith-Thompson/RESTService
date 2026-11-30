import SwiftCompilerPlugin
import SwiftSyntaxMacros

/// The compiler plugin holding `#URL`.
@main
struct URLMacrosPlugin: CompilerPlugin {
    let providingMacros: [Macro.Type] = [
        URLMacro.self,
    ]
}
