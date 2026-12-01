// Allow against a model. Each input is one of three kinds of field value: pieces of the grammar
// strung together (methods in both cases, tchar symbols, commas, whitespace, delimiters RFC 9110
// §5.6.2 excludes from a token, controls and non-ASCII characters), a list of methods built from
// a model and spelled in any of the ways RFC 9110 §5.6.1.2 has a recipient accept (OWS around
// each comma, empty elements anywhere), or such a spelling with one to three bytes inserted,
// replaced or removed, mostly bytes the grammar gives meaning to.
//
// For any value: `Allow` parses it exactly when a naive reference (a regular expression
// transliterated from RFC 9110 §10.2.1's `Allow = #method`, with §9.1's `method = token`, §5.6.2's
// tchar and §5.6.1.2's recipient list form) matches, to the methods, in order and case as written,
// that the reference reads. A parsed value serializes and parses back to itself, and serializes
// the same way again; a copy taken before that is still equal. For a built list, it parses to its
// model. Equality agrees with comparing the methods' bytes in order, and equal values hash alike.
// Nothing may trap.

import Foundation
import FuzzSupport
import HTTPTypes
import RESTService

@main
enum FuzzAllow {
    static func main() {
        runFuzzer(fuzz)
    }

    static let pieces = [
        "GET", "get", "HEAD", "PROPFIND", "G", "!", "~", "|", "`", "'", ",", ", ", " ,", " ", "\t", "\"", "(", ")", "/", ";", "=", "@", "[",
        "{", ":", "\\", "é", "\u{01}", "\u{7F}", "\n", "\r", "",
    ]
    // Characters a method may hold: few and in both cases, so methods collide often, with tchar's
    // edges.
    static let methodCharacters: [Character] = Array("GETgt!~*09")
    // Space, tab, `,`, `"`, `(`, `/`, `;`, `=`, `G`, `g`, `!`, NUL, DEL and a UTF-8 lead byte.
    static let grammarBytes: [UInt8] = [0x20, 0x09, 0x2C, 0x22, 0x28, 0x2F, 0x3B, 0x3D, 0x47, 0x67, 0x21, 0x00, 0x7F, 0xC3]

    static func fuzz(_ input: inout FuzzInput) {
        switch input.int(below: 3) {
        case 0:
            let fieldValue = (0 ..< input.int(in: 0 ... 14)).map { _ in pieces[input.int(below: pieces.count)] }.joined()
            checkAnyValue(fieldValue)
        case 1:
            let model = builtModel(&input)
            let fieldValue = spelled(model, &input)
            let actual = checkAnyValue(fieldValue)
            check(actual.map { $0.methods.map(\.rawValue) == model } ?? false, "\(fieldValue.debugDescription), spelled from \(model), parsed as \(String(describing: actual))")
            let built = model.compactMap { HTTPRequest.Method($0) }
            check(built.count == model.count, "a model method of \(model) is not a token")
            check(Allow(built).methods.map(\.rawValue) == model, "Allow(\(model)) holds \(Allow(built).methods)")
        default:
            var bytes = Array(spelled(builtModel(&input), &input).utf8)
            for _ in 0 ... input.int(below: 3) {
                let position = input.int(below: bytes.count + 1)
                // Mostly a byte the grammar gives meaning to, so the edits land near its edges.
                let byte = input.int(below: 4) == 0 ? UInt8(input.byte()) : grammarBytes[input.int(below: grammarBytes.count)]
                switch input.int(below: 3) {
                case 0: bytes.insert(byte, at: position)
                case 1 where position < bytes.count: bytes[position] = byte
                default: if position < bytes.count { bytes.remove(at: position) }
                }
            }
            checkAnyValue(String(decoding: bytes, as: UTF8.self))
        }
    }

    /// Checks every property of `fieldValue` against the reference, and returns what `Allow`
    /// read, or `nil` for a malformed value.
    @discardableResult
    static func checkAnyValue(_ fieldValue: String) -> Allow? {
        let actual = try? Allow(fieldValue)
        let expected = Reference.methods(fieldValue)
        check(actual.map { $0.methods.map(\.rawValue) } == expected, "Allow(\(fieldValue.debugDescription)) is \(String(describing: actual)), the reference read \(String(describing: expected))")
        guard let actual else { return nil }

        let snapshot = actual
        let reparsed = try? Allow(actual.fieldValue)
        check(reparsed == actual && reparsed?.fieldValue == actual.fieldValue, "\(actual) serialized as \(actual.fieldValue.debugDescription), which parsed as \(String(describing: reparsed))")
        check(snapshot == actual, "a copy of \(actual) changed")

        // Equality against the reference's: the methods' bytes, in order.
        for other in [Allow(Array(actual.methods.reversed())), Allow(Array(actual.methods.dropLast())), Allow(actual.methods.map(\.lowercased))] {
            let expectedEqual = actual.methods.map { Array($0.rawValue.utf8) } == other.methods.map { Array($0.rawValue.utf8) }
            check((actual == other) == expectedEqual, "\(actual) == \(other) is \(actual == other)")
            if actual == other {
                check(actual.hashValue == other.hashValue, "\(actual) and \(other) are equal but hash differently")
            }
        }
        return actual
    }

    /// Up to six short methods from a small alphabet.
    static func builtModel(_ input: inout FuzzInput) -> [String] {
        (0 ..< input.int(in: 0 ... 6)).map { _ in
            String((0 ..< input.int(in: 1 ... 3)).map { _ in methodCharacters[input.int(below: methodCharacters.count)] })
        }
    }

    /// The methods spelled as a list, with whitespace around each comma and empty elements as the
    /// input picks.
    static func spelled(_ model: [String], _ input: inout FuzzInput) -> String {
        func whitespace() -> String { ["", "", " ", "\t", " \t "][input.int(below: 5)] }
        func emptyElements() -> String { (0 ..< input.int(below: 3)).map { _ in whitespace() + "," }.joined() }
        var text = whitespace() + emptyElements()
        for (index, method) in model.enumerated() {
            if index > 0 { text += whitespace() + "," + emptyElements() }
            text += whitespace() + method
        }
        return text + emptyElements() + whitespace()
    }
}

extension HTTPRequest.Method {
    /// The method with its ASCII letters lowercased: another method, unless it has no uppercase
    /// letter. Every tchar is ASCII, so the result is a token too.
    fileprivate var lowercased: HTTPRequest.Method {
        // A token lowercased is still a token, so the force unwrap can't fire.
        HTTPRequest.Method(rawValue.lowercased())!
    }
}

/// The naive reference: an `Allow` value read with a regular expression transliterated from the
/// ABNF.
enum Reference {
    // RFC 9110 §5.6.2 tchar, token = 1*tchar; §9.1 method = token; §5.6.3 OWS; §10.2.1
    // Allow = #method in §5.6.1.2's recipient list form, `[ element ] *( OWS "," OWS [ element ] )`.
    // Written as it is, that form backtracks exponentially over runs of spaces and commas, as each
    // space can belong to the OWS on either side of a comma. This is the same language without the
    // choice: any spaces, tabs and commas before the first method and after the last, and between
    // two methods a run of them holding at least one comma. Possessive quantifiers, as nothing
    // after a run can start with a space, a tab or a comma, and nothing after a token with a tchar.
    static let ows = #"[ \t]*+"#
    static let separators = #"[ \t,]*+"#
    static let tchar = #"[!#$%&'*+\-.^_`|~0-9A-Za-z]"#
    static let method = "(\(tchar)++)"
    static let listRule = "\(separators)(?:\(method)(?:\(ows),\(separators)\(method))*+)?\(separators)"
    // Compiled once, as compiling them for every input slows the run a hundredfold. Regex isn't
    // Sendable; libFuzzer calls the target on one thread.
    // The patterns are literals that compile, so the force unwraps can't fire.
    nonisolated(unsafe) static let wholeListPattern = try! Regex(listRule).matchingSemantics(.unicodeScalar)
    nonisolated(unsafe) static let methodPattern = try! Regex("\(tchar)++").matchingSemantics(.unicodeScalar)

    /// Reads `fieldValue` as `#method`, giving the methods as written, or `nil` when the grammar
    /// rejects it.
    static func methods(_ fieldValue: String) -> [String]? {
        guard (try? wholeListPattern.wholeMatch(in: fieldValue)) != nil else { return nil }
        // In a value the whole pattern accepts, every maximal run of tchar is a method.
        return fieldValue.matches(of: methodPattern).map { String(fieldValue[$0.range]) }
    }
}
