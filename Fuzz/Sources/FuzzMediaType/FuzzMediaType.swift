// MediaType's parser against a model. Each input is one of three kinds of field value: pieces of
// the grammar strung together (tokens in both cases, `/`, `;`, `=`, quotes, backslashes,
// whitespace, commas, controls and non-ASCII characters), a media type built from a model and
// spelled in any of the ways RFC 9110 allows (any case where case doesn't matter, OWS around each
// `;`, empty parameters, a token quoted or not, extra quoted-pairs), or such a spelling with one
// to three bytes inserted, replaced or removed, mostly bytes the grammar gives meaning to.
//
// For any value: it parses exactly when a naive reference says it is valid (a regular expression
// transliterated from the ABNF of RFC 9110 §8.3.1, §5.6.2 to §5.6.6, and no parameter name given
// twice), and then to the type, subtype and parameters, in order and spelled as written, that the
// reference reads; a parsed value serializes and parses back to the same parts, and serializes
// the same way again. For a built value, it parses, equal to its model. Two parsed values are equal
// exactly when the reference's equality says so (type, subtype and names compared in lowercase,
// a charset value too, other values exactly, order ignored), and equal values hash alike. Nothing
// may trap.

import FuzzSupport
import RESTService

@main
enum FuzzMediaType {
    static func main() {
        runFuzzer(fuzz)
    }

    static let pieces = [
        "text", "TEXT", "plain", "a", "B", "json", "+json", "/", ";", "; ", " ;", "=", "\"", "\\", " ", "\t", ",", "charset", "Charset", "utf-8",
        "UTF-8", "é", "\u{01}", "\u{7F}", "\n", "(", "@", "{", "",
    ]
    static let tokens = ["a", "B", "text", "Plain", "json", "x+json", "charset", "utf-8", "!#$%&'*+-.^_`|~", "9"]
    // Space, tab, `;`, `=`, `"`, `\`, `,`, `/`, NUL, DEL, a letter and a UTF-8 lead byte.
    static let grammarBytes: [UInt8] = [0x20, 0x09, 0x3B, 0x3D, 0x22, 0x5C, 0x2C, 0x2F, 0x00, 0x7F, 0x61, 0xC3]
    static let valueCharacters: [Character] = Array("aZ9-\"\\ \t;=,/éß")

    static func fuzz(_ input: inout FuzzInput) {
        switch input.int(below: 3) {
        case 0:
            let fieldValue = (0 ..< input.int(in: 0 ... 14)).map { _ in pieces[input.int(below: pieces.count)] }.joined()
            checkAnyValue(fieldValue)
        case 1:
            let model = builtModel(&input)
            let first = spelled(model, &input)
            let other = input.int(below: 2) == 0 ? model : builtModel(&input)
            let second = spelled(other, &input)
            let actualFirst = checkAnyValue(first)
            let actualSecond = checkAnyValue(second)
            check(actualFirst != nil, "\(first.debugDescription), spelled from \(model), didn't parse")
            check(actualSecond != nil, "\(second.debugDescription), spelled from \(other), didn't parse")
            guard let actualFirst, let actualSecond else { return }
            check(actualFirst.naivelyEquals(model), "\(first.debugDescription) parsed as \(actualFirst), not its model \(model)")
            check(actualSecond.naivelyEquals(other), "\(second.debugDescription) parsed as \(actualSecond), not its model \(other)")
            let expected = actualFirst.naivelyEquals(actualSecond)
            check((actualFirst == actualSecond) == expected, "\(actualFirst) == \(actualSecond) is \(actualFirst == actualSecond), the reference says \(expected)")
            if actualFirst == actualSecond {
                check(actualFirst.hashValue == actualSecond.hashValue, "\(actualFirst) and \(actualSecond) are equal but hash differently")
            }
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

    /// Checks the properties every value has against the reference, and returns what it parsed as.
    @discardableResult
    static func checkAnyValue(_ fieldValue: String) -> MediaType? {
        // The same value as bytes through HTTPFields, as UTF-8 and with each character from
        // U+0080 through U+00FF as one byte, so it isn't UTF-8 (RFC 9110 §5.5).
        checkFieldBytes(MediaType.self, Array(fieldValue.utf8), context: ())
        checkFieldBytes(MediaType.self, isoLatin1Spelling(fieldValue), context: ())
        let actual = try? MediaType(fieldValue)
        let expected = Reference(fieldValue)
        guard let actual, let expected else {
            check(actual == nil && expected == nil, "\(fieldValue.debugDescription) parsed as \(String(describing: actual)), the reference read \(String(describing: expected))")
            return nil
        }
        check(
            actual.type == expected.type && actual.subtype == expected.subtype && actual.parameters.map(\.name) == expected.parameters.map(\.name)
                && actual.parameters.map(\.value) == expected.parameters.map(\.value),
            "\(fieldValue.debugDescription) parsed as \(actual), the reference read \(expected)"
        )
        let reparsed = try? MediaType(actual.fieldValue)
        check(
            reparsed.map { $0.type == actual.type && $0.subtype == actual.subtype && $0.parameters.map(\.name) == actual.parameters.map(\.name) && $0.parameters.map(\.value) == actual.parameters.map(\.value) } ?? false,
            "\(fieldValue.debugDescription) parsed as \(actual), whose \(actual.fieldValue.debugDescription) parsed as \(String(describing: reparsed))"
        )
        check(reparsed?.fieldValue == actual.fieldValue, "\(actual.fieldValue.debugDescription) serialized differently after a round trip")
        check(reparsed == actual && reparsed?.hashValue == actual.hashValue, "\(actual) isn't equal to itself, round-tripped")
        _ = actual.isJSON
        return actual
    }

    /// A media type with small parts, so names and values collide often, and no name given twice.
    static func builtModel(_ input: inout FuzzInput) -> Reference {
        var parameters: [(name: String, value: String)] = []
        for _ in 0 ..< input.int(in: 0 ... 4) {
            let name = tokens[input.int(below: tokens.count)]
            let value = input.int(below: 2) == 0
                ? tokens[input.int(below: tokens.count)]
                : String((0 ..< input.int(in: 0 ... 4)).map { _ in valueCharacters[input.int(below: valueCharacters.count)] })
            if !parameters.contains(where: { $0.name.lowercased() == name.lowercased() }) { parameters.append((name, value)) }
        }
        return Reference(type: tokens[input.int(below: tokens.count)], subtype: tokens[input.int(below: tokens.count)], parameters: parameters)
    }

    /// The model spelled as the input picks among the forms RFC 9110 allows.
    static func spelled(_ model: Reference, _ input: inout FuzzInput) -> String {
        func whitespace() -> String { ["", "", " ", "\t", " \t "][input.int(below: 5)] }
        // ASCII letters only, the case HTTP's comparisons ignore.
        func recased(_ text: String) -> String {
            String(String.UnicodeScalarView(text.unicodeScalars.map { scalar in
                guard scalar.isASCII, scalar.properties.isAlphabetic else { return scalar }
                let lower = Reference.lowercasedASCII(String(scalar)).unicodeScalars.first ?? scalar
                return input.int(below: 2) == 0 ? lower : Unicode.Scalar(lower.value - 32) ?? scalar
            }))
        }
        func quoted(_ value: String) -> String {
            var quoted = "\""
            for character in value {
                // Escapes must; other characters may, as a quoted-pair reads as the character.
                if character == "\"" || character == "\\" || input.int(below: 4) == 0 { quoted.append("\\") }
                quoted.append(character)
            }
            return quoted + "\""
        }
        var text = whitespace() + recased(model.type) + "/" + recased(model.subtype)
        for parameter in model.parameters {
            // Empty parameters; bounded, as every read past the input is 0.
            for _ in 0 ..< input.int(below: 3) { text += whitespace() + ";" }
            let isToken = !parameter.value.isEmpty && parameter.value.unicodeScalars.allSatisfy(Reference.isTokenCharacter)
            let isCharset = parameter.name.lowercased() == "charset"
            let value = isCharset ? recased(parameter.value) : parameter.value
            text += whitespace() + ";" + whitespace() + recased(parameter.name) + "=" + (isToken && input.int(below: 2) == 0 ? value : quoted(value))
        }
        if input.int(below: 3) == 0 { text += whitespace() + ";" }
        return text + whitespace()
    }
}

/// The naive reference: a media type read with a regular expression transliterated from the ABNF.
struct Reference: CustomStringConvertible {
    let type: String
    let subtype: String
    let parameters: [(name: String, value: String)]

    init(type: String, subtype: String, parameters: [(name: String, value: String)]) {
        self.type = type
        self.subtype = subtype
        self.parameters = parameters
    }

    // RFC 9110 §5.6.2 tchar, §5.6.3 OWS, §5.6.4 qdtext, quoted-pair and obs-text (any scalar
    // past ASCII), §5.6.6 parameters, §8.3.1 media-type.
    static let token = #"[!#$%&'*+\-.^_`|~0-9A-Za-z]+"#
    static let quotedString = #""(?:[\t \x{21}\x{23}-\x{5B}\x{5D}-\x{7E}\x{80}-\x{10FFFF}]|\\[\t \x{21}-\x{7E}\x{80}-\x{10FFFF}])*""#
    static let ows = #"[ \t]*"#

    static let parameter = "(\(token))=(\(token)|\(quotedString))"
    static let mediaType = "\(ows)(\(token))/(\(token))((?:\(ows);\(ows)(?:\(parameter))?)*)\(ows)"
    // Compiled once, as compiling them for every input slows the run a hundredfold. Regex isn't
    // Sendable; libFuzzer calls the target on one thread.
    // The patterns are literals that compile, so the force unwraps can't fire.
    nonisolated(unsafe) static let wholePattern = try! Regex(mediaType).matchingSemantics(.unicodeScalar)
    nonisolated(unsafe) static let parameterPattern = try! Regex(parameter).matchingSemantics(.unicodeScalar)

    /// Reads `fieldValue`, or gives `nil` when the grammar rejects it or a name is given twice.
    init?(_ fieldValue: String) {
        guard
            let match = try? Self.wholePattern.wholeMatch(in: fieldValue),
            let type = match.output[1].substring, let subtype = match.output[2].substring, let rest = match.output[3].substring
        else { return nil }
        var parameters: [(name: String, value: String)] = []
        for found in rest.matches(of: Self.parameterPattern) {
            guard let name = found.output[1].substring, let value = found.output[2].substring else { return nil }
            parameters.append((String(name), Self.unquoted(value)))
        }
        guard Set(parameters.map { $0.name.lowercased() }).count == parameters.count else { return nil }
        self.init(type: String(type), subtype: String(subtype), parameters: parameters)
    }

    /// A token as it is, or a quoted-string without its quotes and each quoted-pair's backslash.
    static func unquoted(_ value: Substring) -> String {
        guard value.first == "\"" else { return String(value) }
        var scalars = Array(value.unicodeScalars.dropFirst().dropLast())[...]
        var result = String.UnicodeScalarView()
        while let scalar = scalars.popFirst() {
            result.append(scalar == "\\" ? scalars.popFirst() ?? scalar : scalar)
        }
        return String(result)
    }

    static func isTokenCharacter(_ scalar: Unicode.Scalar) -> Bool {
        scalar.isASCII && (scalar.properties.isAlphabetic || ("0" ... "9").contains(scalar) || "!#$%&'*+-.^_`|~".unicodeScalars.contains(scalar))
    }

    /// ASCII letters lowercased, as HTTP compares case-insensitively.
    static func lowercasedASCII(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.map { ("A" ... "Z").contains($0) ? Unicode.Scalar($0.value + 32)! : $0 }))
    }

    /// The parts equality reads: lowercased type, subtype and names, a lowercased charset value,
    /// every other value as written, and parameters keyed by name, so order is ignored.
    var comparable: [String] {
        let parameterKeys = parameters.map { name, value in
            let lowercasedName = Self.lowercasedASCII(name)
            return "\(lowercasedName)=\(lowercasedName == "charset" ? Self.lowercasedASCII(value) : value)"
        }
        return [Self.lowercasedASCII(type), Self.lowercasedASCII(subtype)] + parameterKeys.sorted()
    }

    var description: String { "\(type)/\(subtype)\(parameters.map { ";\($0.name)=\($0.value.debugDescription)" }.joined())" }
}

extension MediaType {
    /// Equality as the reference reads it.
    func naivelyEquals(_ other: Reference) -> Bool {
        Reference(type: type, subtype: subtype, parameters: parameters.map { ($0.name, $0.value) }).comparable == other.comparable
    }

    func naivelyEquals(_ other: MediaType) -> Bool {
        naivelyEquals(Reference(type: other.type, subtype: other.subtype, parameters: other.parameters.map { ($0.name, $0.value) }))
    }
}
