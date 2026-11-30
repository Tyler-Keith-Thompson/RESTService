import Foundation

/// A URL written as a string literal, checked when the code compiles.
///
/// ```swift
/// let api = #URL("https://api.example.com/v1/")
/// ```
///
/// The macro expands to `URL(string: "https://api.example.com/v1/")!`, which can't trap: the
/// compiler has already parsed the literal as a URL. The file that uses it imports Foundation,
/// where `URL` is declared.
///
/// - Parameter string: One string literal, plain, raw or multi-line, without interpolation,
///   holding a URL that RFC 3986 allows as written: Foundation's
///   `URL(string:encodingInvalidCharacters:)` must parse it without percent-encoding any
///   character.
/// - Returns: The URL the literal holds.
///
/// Compilation fails when the argument isn't one string literal, when the literal has
/// interpolation, and when the literal isn't a URL.
@freestanding(expression)
public macro URL(_ string: String) -> URL = #externalMacro(module: "URLMacros", type: "URLMacro")
