// AcceptPatch against a model. Each input is one of three kinds of field value: pieces of the
// grammar strung together (tokens in both cases, `/`, `;`, `=`, quotes, backslashes, commas,
// whitespace, controls and non-ASCII characters), a list of zero to four media types built from a
// model, each spelled in any of the ways RFC 9110 allows (any case where case doesn't matter, OWS
// around each `;`, empty parameters, a token quoted or not, extra quoted-pairs), joined in any of
// the ways RFC 9110 §5.6.1.2 has a recipient accept (OWS around each comma, empty elements
// anywhere), or such a list with one to three bytes inserted, replaced or removed, mostly bytes
// the grammar gives meaning to.
//
// For any value: `AcceptPatch` parses it exactly when a naive reference accepts it (a regular
// expression transliterated from RFC 5789 §3.1's `Accept-Patch = 1#media-type`, with RFC 9110
// §8.3.1's media-type and §5.6.2 to §5.6.6's rules, in §5.6.1.2's recipient list form; at least
// one media type, as empty elements don't count; and no media type with a parameter name given
// twice, RFC 6838 §4.3), to the media types, in order and spelled as written, that the reference
// reads. A parsed value serializes and parses back to the same parts, and serializes the same way
// again; a copy taken before that is still equal. For a built list, it parses to its model, and
// building it from no media types throws. Equality agrees with comparing the media types in order
// as the reference compares them, and equal values hash alike. Nothing may trap.

import FuzzSupport
import RESTService

@main
enum FuzzAcceptPatch {
    static func main() {
        runFuzzer(fuzz)
    }

    static let pieces = [
        "text", "TEXT", "plain", "a", "B", "json", "+json", "/", ";", "; ", " ;", "=", "\"", "\\", " ", "\t", ",", ", ", " ,", "charset", "Charset",
        "utf-8", "é", "\u{01}", "\u{7F}", "\n", "(", "@", "{", "",
    ]
    static let tokens = ["a", "B", "text", "Plain", "json", "x+json", "charset", "utf-8", "!#$%&'*+-.^_`|~", "9"]
    // Space, tab, `;`, `=`, `"`, `\`, `,`, `/`, NUL, DEL, a letter and a UTF-8 lead byte.
    static let grammarBytes: [UInt8] = [0x20, 0x09, 0x3B, 0x3D, 0x22, 0x5C, 0x2C, 0x2F, 0x00, 0x7F, 0x61, 0xC3]
    static let valueCharacters: [Character] = Array("aZ9-\"\\ \t;=,/éß")

    static func fuzz(_ input: inout FuzzInput) {
        switch input.int(below: 3) {
        case 0:
            let fieldValue = (0 ..< input.int(in: 0 ... 16)).map { _ in pieces[input.int(below: pieces.count)] }.joined()
            checkAnyValue(fieldValue)
        case 1:
            let model = builtModel(&input)
            let fieldValue = spelled(model, &input)
            let actual = checkAnyValue(fieldValue)
            if model.isEmpty {
                check(actual == nil, "\(fieldValue.debugDescription), spelled from no media types, parsed as \(String(describing: actual))")
                check((try? AcceptPatch([])) == nil, "AcceptPatch([]) didn't throw")
                return
            }
            check(actual.map { naivelyEqual($0.mediaTypes, model) } ?? false, "\(fieldValue.debugDescription), spelled from \(model), parsed as \(String(describing: actual))")
            let built = model.compactMap { element in
                try? MediaType(type: element.type, subtype: element.subtype, parameters: element.parameters.compactMap { try? MediaType.Parameter(name: $0.name, value: $0.value) })
            }
            check(built.count == model.count, "a model media type of \(model) doesn't build")
            let builtValue = try? AcceptPatch(built)
            check(builtValue.map { naivelyEqual($0.mediaTypes, model) } ?? false, "AcceptPatch(\(model)) is \(String(describing: builtValue))")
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

    /// Checks every property of `fieldValue` against the reference, and returns what
    /// `AcceptPatch` read, or `nil` for a malformed value.
    @discardableResult
    static func checkAnyValue(_ fieldValue: String) -> AcceptPatch? {
        // The same value as bytes through HTTPFields, as UTF-8 and with each character from
        // U+0080 through U+00FF as one byte, so it isn't UTF-8 (RFC 9110 §5.5).
        checkFieldBytes(AcceptPatch.self, Array(fieldValue.utf8), context: ())
        checkFieldBytes(AcceptPatch.self, isoLatin1Spelling(fieldValue), context: ())
        let actual = try? AcceptPatch(fieldValue)
        let expected = Reference.mediaTypes(fieldValue)
        guard let actual, let expected else {
            check(actual == nil && expected == nil, "\(fieldValue.debugDescription) parsed as \(String(describing: actual)), the reference read \(String(describing: expected))")
            return nil
        }
        check(writtenParts(actual.mediaTypes) == expected.map(\.writtenParts), "\(fieldValue.debugDescription) parsed as \(actual), the reference read \(expected)")

        let snapshot = actual
        let reparsed = try? AcceptPatch(actual.fieldValue)
        check(
            reparsed.map { writtenParts($0.mediaTypes) == writtenParts(actual.mediaTypes) } ?? false,
            "\(actual) serialized as \(actual.fieldValue.debugDescription), which parsed as \(String(describing: reparsed))"
        )
        check(reparsed?.fieldValue == actual.fieldValue, "\(actual.fieldValue.debugDescription) serialized differently after a round trip")
        check(reparsed == actual && reparsed?.hashValue == actual.hashValue, "\(actual) isn't equal to itself, round-tripped")
        check(snapshot == actual, "a copy of \(actual) changed")

        // Equality against the reference's: the media types compared in order, each as the
        // reference compares two.
        let variants = [Array(actual.mediaTypes.reversed()), Array(actual.mediaTypes.dropLast()), actual.mediaTypes + actual.mediaTypes.prefix(1)]
        for other in variants.compactMap({ try? AcceptPatch($0) }) {
            let expectedEqual = naivelyEqual(actual.mediaTypes, other.mediaTypes.map(Reference.Element.init))
            check((actual == other) == expectedEqual, "\(actual) == \(other) is \(actual == other), the reference says \(expectedEqual)")
            if actual == other {
                check(actual.hashValue == other.hashValue, "\(actual) and \(other) are equal but hash differently")
            }
        }
        return actual
    }

    /// Each media type's type, subtype, parameter names and values, as written.
    static func writtenParts(_ mediaTypes: [MediaType]) -> [[String]] {
        mediaTypes.map { Reference.Element($0).writtenParts }
    }

    /// Whether `mediaTypes` equal `model` in order, each as the reference compares two.
    static func naivelyEqual(_ mediaTypes: [MediaType], _ model: [Reference.Element]) -> Bool {
        mediaTypes.count == model.count && zip(mediaTypes, model).allSatisfy { Reference.Element($0).comparable == $1.comparable }
    }

    /// Zero to four media types with small parts, so names and values collide often, and no
    /// parameter name given twice in one.
    static func builtModel(_ input: inout FuzzInput) -> [Reference.Element] {
        (0 ..< input.int(in: 0 ... 4)).map { _ in
            var parameters: [(name: String, value: String)] = []
            for _ in 0 ..< input.int(in: 0 ... 3) {
                let name = tokens[input.int(below: tokens.count)]
                let value = input.int(below: 2) == 0
                    ? tokens[input.int(below: tokens.count)]
                    : String((0 ..< input.int(in: 0 ... 4)).map { _ in valueCharacters[input.int(below: valueCharacters.count)] })
                if !parameters.contains(where: { $0.name.lowercased() == name.lowercased() }) { parameters.append((name, value)) }
            }
            return Reference.Element(type: tokens[input.int(below: tokens.count)], subtype: tokens[input.int(below: tokens.count)], parameters: parameters)
        }
    }

    /// The model spelled as the input picks among the forms RFC 9110 allows.
    static func spelled(_ model: [Reference.Element], _ input: inout FuzzInput) -> String {
        func whitespace() -> String { ["", "", " ", "\t", " \t "][input.int(below: 5)] }
        func emptyElements() -> String { (0 ..< input.int(below: 3)).map { _ in whitespace() + "," }.joined() }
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
        func element(_ mediaType: Reference.Element) -> String {
            var text = recased(mediaType.type) + "/" + recased(mediaType.subtype)
            for parameter in mediaType.parameters {
                // Empty parameters; bounded, as every read past the input is 0.
                for _ in 0 ..< input.int(below: 3) { text += whitespace() + ";" }
                let isToken = !parameter.value.isEmpty && parameter.value.unicodeScalars.allSatisfy(Reference.isTokenCharacter)
                let isCharset = parameter.name.lowercased() == "charset"
                let value = isCharset ? recased(parameter.value) : parameter.value
                text += whitespace() + ";" + whitespace() + recased(parameter.name) + "=" + (isToken && input.int(below: 2) == 0 ? value : quoted(value))
            }
            if input.int(below: 3) == 0 { text += whitespace() + ";" }
            return text
        }
        var text = whitespace() + emptyElements()
        for (index, mediaType) in model.enumerated() {
            if index > 0 { text += whitespace() + "," + emptyElements() }
            text += whitespace() + element(mediaType)
        }
        return text + emptyElements() + whitespace()
    }
}

/// The naive reference: an `Accept-Patch` value read with regular expressions transliterated from
/// the ABNF.
enum Reference {
    /// A media type as the reference reads it.
    struct Element: CustomStringConvertible {
        let type: String
        let subtype: String
        let parameters: [(name: String, value: String)]

        init(type: String, subtype: String, parameters: [(name: String, value: String)]) {
            self.type = type
            self.subtype = subtype
            self.parameters = parameters
        }

        init(_ mediaType: MediaType) {
            self.init(type: mediaType.type, subtype: mediaType.subtype, parameters: mediaType.parameters.map { ($0.name, $0.value) })
        }

        /// The type, subtype, then each parameter's name and value, as written.
        var writtenParts: [String] {
            [type, subtype] + parameters.flatMap { [$0.name, $0.value] }
        }

        /// The parts equality reads: lowercased type, subtype and names, a lowercased charset
        /// value, every other value as written, and parameters keyed by name, so their order is
        /// ignored.
        var comparable: [String] {
            let parameterKeys = parameters.map { name, value in
                let lowercasedName = Reference.lowercasedASCII(name)
                return "\(lowercasedName)=\(lowercasedName == "charset" ? Reference.lowercasedASCII(value) : value)"
            }
            return [Reference.lowercasedASCII(type), Reference.lowercasedASCII(subtype)] + parameterKeys.sorted()
        }

        var description: String { "\(type)/\(subtype)\(parameters.map { ";\($0.name)=\($0.value.debugDescription)" }.joined())" }
    }

    // RFC 9110 §5.6.2 tchar and token, §5.6.3 OWS, §5.6.4 qdtext, quoted-pair and obs-text (any
    // scalar past ASCII), §5.6.6 parameters, §8.3.1 media-type = type "/" subtype parameters.
    // Possessive quantifiers: nothing after a token starts with a tchar, nothing after OWS with a
    // space or a tab, and a parameters iteration that fails gives back what it read.
    static let token = #"[!#$%&'*+\-.^_`|~0-9A-Za-z]++"#
    static let quotedString = #""(?:[\t \x{21}\x{23}-\x{5B}\x{5D}-\x{7E}\x{80}-\x{10FFFF}]|\\[\t \x{21}-\x{7E}\x{80}-\x{10FFFF}])*+""#
    static let ows = #"[ \t]*+"#
    static let parameter = "(\(token))=(\(token)|\(quotedString))"
    static let mediaType = "(\(token))/(\(token))((?:\(ows);\(ows)(?:\(parameter))?)*+)"
    // RFC 5789 §3.1 Accept-Patch = 1#media-type, in RFC 9110 §5.6.1.2's recipient list form,
    // `[ element ] *( OWS "," OWS [ element ] )`. Written as it is, that form backtracks
    // exponentially over runs of spaces and commas, as each space can belong to the OWS on either
    // side of a comma. This is the same language without the choice: any spaces, tabs and commas
    // before the first media type and after the last, and between two media types OWS, a comma
    // and then any spaces, tabs and commas. The 1 is checked on the media types read, as the
    // recipient form can't count (§5.6.1.2).
    static let separators = #"[ \t,]*+"#
    static let listRule = "\(separators)(?:\(mediaType)(?:\(ows),\(separators)\(mediaType))*+)?\(separators)"
    // Compiled once, as compiling them for every input slows the run a hundredfold. Regex isn't
    // Sendable; libFuzzer calls the target on one thread.
    // The patterns are literals that compile, so the force unwraps can't fire.
    nonisolated(unsafe) static let wholeListPattern = try! Regex(listRule).matchingSemantics(.unicodeScalar)
    nonisolated(unsafe) static let mediaTypePattern = try! Regex(mediaType).matchingSemantics(.unicodeScalar)
    nonisolated(unsafe) static let parameterPattern = try! Regex(parameter).matchingSemantics(.unicodeScalar)

    /// Reads `fieldValue` as `1#media-type`, giving the media types as written, or `nil` when the
    /// grammar rejects it, it holds no media type, or a media type gives a parameter name twice.
    static func mediaTypes(_ fieldValue: String) -> [Element]? {
        guard (try? wholeListPattern.wholeMatch(in: fieldValue)) != nil else { return nil }
        // In a value the whole pattern accepts, each match from the left is one element: a
        // separator can't start a media type, and a media type read as far as it goes ends where
        // the list read it to.
        var elements: [Element] = []
        for match in fieldValue.matches(of: mediaTypePattern) {
            guard let type = match.output[1].substring, let subtype = match.output[2].substring, let rest = match.output[3].substring else { return nil }
            var parameters: [(name: String, value: String)] = []
            for found in rest.matches(of: parameterPattern) {
                guard let name = found.output[1].substring, let value = found.output[2].substring else { return nil }
                parameters.append((String(name), unquoted(value)))
            }
            guard Set(parameters.map { $0.name.lowercased() }).count == parameters.count else { return nil }
            elements.append(Element(type: String(type), subtype: String(subtype), parameters: parameters))
        }
        return elements.isEmpty ? nil : elements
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
}
