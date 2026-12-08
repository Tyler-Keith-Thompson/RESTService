// Accept, AcceptCharset, AcceptEncoding and AcceptLanguage against a model. Each input picks a
// field, then one of three kinds of field value: pieces of the grammars strung together (tokens,
// `/`, `*`, `-`, `;`, `q` in both cases, `=`, digits and points, quotes, backslashes, commas,
// whitespace, a nine-letter subtag, controls and non-ASCII characters), a list of zero to four
// preferences built from a model, each spelled in any of the ways RFC 9110 allows (any case where
// case doesn't matter, OWS around each `;`, a weight of 1 written or left out, a qvalue with or
// without trailing zeros and its point, the q in either case and, in Accept, anywhere among the
// parameters, empty parameters, a parameter value quoted or not with extra quoted-pairs), joined
// in any of the ways RFC 9110 §5.6.1.2 has a recipient accept (OWS around each comma, empty
// elements anywhere), or such a list with one to three bytes inserted, replaced or removed,
// mostly bytes the grammars give meaning to.
//
// For any value: the field's type parses it exactly when a naive reference accepts it (regular
// expressions transliterated from RFC 9110 §12.4.2's weight and qvalue, §12.5.1 to §12.5.4's
// fields with §8.3.1's type and subtype, §5.6.6's parameters and RFC 4647 §2.1's
// language-range, in §5.6.1.2's recipient list form; in Accept, every parameter named `q` in
// either case read as the weight, which must then be an unquoted qvalue and given once, and no
// other parameter name given twice, RFC 6838 §4.3; in Accept-Encoding, `identity` in any case
// read as the identity coding), to the preferences, in order and spelled as written, with the
// weights in thousandths, that the reference reads. A parsed value serializes and parses back to
// the same parts, and serializes the same way again; a copy taken before that is still equal.
// For a built list, it parses to its model, and building it from the model's parts through the
// public initializers gives the same value (in Accept-Encoding, with `identity` and `*` built
// either as their reserved codings or as content codings so named). Equality agrees with
// comparing the preferences in order as the reference compares them (in Accept-Encoding, x-gzip
// as gzip and x-compress as compress), and equal values hash alike. Nothing may trap.

import FuzzSupport
import RESTService

@main
enum FuzzContentNegotiation {
    static func main() {
        runFuzzer(fuzz)
    }

    static let pieces = [
        "text", "TEXT", "html", "a", "*", "/", "-", "en", "GB", "419", "abcdefghi", "gzip", "utf-8", "identity", "IDENTITY", "x-gzip", "X-Compress", ";", "; ", " ;", "q", "Q", "=",
        "0", "1", "2", ".", "5", "000", "0001", "\"", "\\", " ", "\t", ",", ", ", "level", "é", "\u{01}", "\n", "",
    ]
    static let tokens = ["a", "B", "text", "Plain", "json", "x+json", "utf-8", "gzip", "*", "!#$%&'*+-.^_`|~", "9"]
    // Accept-Encoding codings: identity, `*`, the registered codings and their aliases (RFC 9110
    // §8.4.1.1, §8.4.1.3), and tokens that only start like a reserved one.
    static let codings = ["identity", "*", "gzip", "x-gzip", "compress", "x-compress", "deflate", "br", "*x", "identityx", "!#$%&'*+-.^_`|~", "9"]
    static let parameterNames = ["a", "B", "charset", "Charset", "level", "qq", "q1"]
    static let letters: [Character] = Array("aBzZ")
    static let alphanumerics: [Character] = Array("aB09")
    static let valueCharacters: [Character] = Array("aZ9-\"\\ \t;=,/éß")
    // Space, tab, `;`, `=`, `"`, `\`, `,`, `/`, `*`, `-`, `.`, `q`, `Q`, `0`, `1`, `9`, NUL, DEL,
    // a letter and a UTF-8 lead byte.
    static let grammarBytes: [UInt8] = [0x20, 0x09, 0x3B, 0x3D, 0x22, 0x5C, 0x2C, 0x2F, 0x2A, 0x2D, 0x2E, 0x71, 0x51, 0x30, 0x31, 0x39, 0x00, 0x7F, 0x61, 0xC3]

    static func fuzz(_ input: inout FuzzInput) {
        let field = Reference.Field.allCases[input.int(below: Reference.Field.allCases.count)]
        switch input.int(below: 3) {
        case 0:
            let fieldValue = (0 ..< input.int(in: 0 ... 16)).map { _ in pieces[input.int(below: pieces.count)] }.joined()
            checkAnyValue(fieldValue, field)
        case 1:
            let model = builtModel(field, &input)
            let fieldValue = spelled(model, field, &input)
            let actual = checkAnyValue(fieldValue, field)
            check(actual.map { Reference.comparable($0, field) == Reference.comparable(model, field) } ?? false, "\(field) \(fieldValue.debugDescription), spelled from \(model), parsed as \(String(describing: actual))")
            checkBuilt(model, field)
        default:
            var bytes = Array(spelled(builtModel(field, &input), field, &input).utf8)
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
            checkAnyValue(String(decoding: bytes, as: UTF8.self), field)
        }
    }

    /// Checks every property of `fieldValue` as `field` against the reference, and returns the
    /// preferences the field's type read, or `nil` for a malformed value.
    @discardableResult
    static func checkAnyValue(_ fieldValue: String, _ field: Reference.Field) -> [Reference.Element]? {
        // An Accept value value as bytes through HTTPFields, as UTF-8 and with each character from
        // U+0080 through U+00FF as one byte, so it isn't UTF-8 (RFC 9110 §5.5).
        if field == .accept {
            checkFieldBytes(Accept.self, Array(fieldValue.utf8), context: ())
            checkFieldBytes(Accept.self, isoLatin1Spelling(fieldValue), context: ())
        }
        switch field {
        case .accept:
            return checkAnyValue(fieldValue, field, Accept.self, elements: { $0.preferences.map(Reference.Element.init) }) {
                [Accept($0.preferences.reversed()), Accept(Array($0.preferences.dropLast())), Accept($0.preferences + $0.preferences.prefix(1))]
            }
        case .acceptCharset:
            return checkAnyValue(fieldValue, field, AcceptCharset.self, elements: { $0.preferences.map(Reference.Element.init) }) {
                [AcceptCharset($0.preferences.reversed()), AcceptCharset(Array($0.preferences.dropLast())), AcceptCharset($0.preferences + $0.preferences.prefix(1))]
            }
        case .acceptEncoding:
            return checkAnyValue(fieldValue, field, AcceptEncoding.self, elements: { $0.preferences.map(Reference.Element.init) }) {
                [AcceptEncoding($0.preferences.reversed()), AcceptEncoding(Array($0.preferences.dropLast())), AcceptEncoding($0.preferences + $0.preferences.prefix(1))]
            }
        case .acceptLanguage:
            return checkAnyValue(fieldValue, field, AcceptLanguage.self, elements: { $0.preferences.map(Reference.Element.init) }) {
                [AcceptLanguage($0.preferences.reversed()), AcceptLanguage(Array($0.preferences.dropLast())), AcceptLanguage($0.preferences + $0.preferences.prefix(1))]
            }
        }
    }

    static func checkAnyValue<Value: HTTPFieldValue>(
        _ fieldValue: String,
        _ field: Reference.Field,
        _ type: Value.Type,
        elements: (Value) -> [Reference.Element],
        variants: (Value) -> [Value]
    ) -> [Reference.Element]? where Value.Context == Void {
        let actual = try? Value(fieldValue, context: ())
        let expected = Reference.preferences(fieldValue, field)
        guard let actual, let expected else {
            check(actual == nil && expected == nil, "\(field) \(fieldValue.debugDescription) parsed as \(String(describing: actual)), the reference read \(String(describing: expected))")
            return nil
        }
        let actualElements = elements(actual)
        check(actualElements == expected, "\(field) \(fieldValue.debugDescription) parsed as \(actualElements), the reference read \(expected)")

        let snapshot = actual
        let reparsed = try? Value(actual.fieldValue, context: ())
        check(reparsed.map { elements($0) == actualElements } ?? false, "\(actual) serialized as \(actual.fieldValue.debugDescription), which parsed as \(String(describing: reparsed))")
        check(reparsed?.fieldValue == actual.fieldValue, "\(actual.fieldValue.debugDescription) serialized differently after a round trip")
        check(reparsed == actual && reparsed?.hashValue == actual.hashValue, "\(actual) isn't equal to itself, round-tripped")
        check(snapshot == actual, "a copy of \(actual) changed")

        for other in variants(actual) {
            let expectedEqual = Reference.comparable(actualElements, field) == Reference.comparable(elements(other), field)
            check((actual == other) == expectedEqual, "\(actual) == \(other) is \(actual == other), the reference says \(expectedEqual)")
            if actual == other {
                check(actual.hashValue == other.hashValue, "\(actual) and \(other) are equal but hash differently")
            }
        }
        return actualElements
    }

    /// Builds `model` through the public initializers and checks it holds the model's parts.
    static func checkBuilt(_ model: [Reference.Element], _ field: Reference.Field) {
        func quality(_ element: Reference.Element) -> QualityValue? { try? QualityValue(thousandths: element.thousandths) }
        let built: [Reference.Element]?
        switch field {
        case .accept:
            let preferences = model.compactMap { element -> Accept.Preference? in
                let pairs = stride(from: 2, to: element.parts.count, by: 2).map { (element.parts[$0], element.parts[$0 + 1]) }
                let parameters = pairs.compactMap { try? MediaType.Parameter(name: $0.0, value: $0.1) }
                guard parameters.count == pairs.count, let range = try? MediaRange(type: element.parts[0], subtype: element.parts[1], parameters: parameters), let quality = quality(element) else { return nil }
                return Accept.Preference(mediaRange: range, quality: quality)
            }
            built = preferences.count == model.count ? Accept(preferences).preferences.map(Reference.Element.init) : nil
        case .acceptCharset:
            let preferences = model.compactMap { element in quality(element).flatMap { try? AcceptCharset.Preference(charset: element.parts[0], quality: $0) } }
            built = preferences.count == model.count ? AcceptCharset(preferences).preferences.map(Reference.Element.init) : nil
        case .acceptEncoding:
            // Each coding built as its reserved case where it has one, and again always as a
            // content coding named as written, which must be equal and sent the same way.
            func coding(_ name: String) -> AcceptEncoding.Coding? {
                switch Reference.lowercasedASCII(name) {
                case "identity": .identity
                case "*": .any
                default: (try? ContentCoding(name)).map(AcceptEncoding.Coding.contentCoding)
                }
            }
            let preferences = model.compactMap { element in quality(element).flatMap { quality in coding(element.parts[0]).map { AcceptEncoding.Preference(coding: $0, quality: quality) } } }
            let named = model.compactMap { element in quality(element).flatMap { quality in (try? ContentCoding(element.parts[0])).map { AcceptEncoding.Preference(coding: .contentCoding($0), quality: quality) } } }
            let (value, namedValue) = (AcceptEncoding(preferences), AcceptEncoding(named))
            check(value == namedValue && value.hashValue == namedValue.hashValue && value.fieldValue == namedValue.fieldValue, "Accept-Encoding \(model) built with reserved cases is \(value.fieldValue.debugDescription), with content codings \(namedValue.fieldValue.debugDescription)")
            built = preferences.count == model.count ? value.preferences.map(Reference.Element.init) : nil
        case .acceptLanguage:
            let preferences = model.compactMap { element -> AcceptLanguage.Preference? in
                let subtags = element.parts[0].split(separator: "-", omittingEmptySubsequences: false).map(String.init)
                guard let range = try? LanguageRange(subtags: subtags), let quality = quality(element) else { return nil }
                return AcceptLanguage.Preference(languageRange: range, quality: quality)
            }
            built = preferences.count == model.count ? AcceptLanguage(preferences).preferences.map(Reference.Element.init) : nil
        }
        check(built == model, "\(field) built from \(model) holds \(String(describing: built))")
    }

    /// Zero to four preferences with small parts, so names, values and weights collide often; no
    /// Accept parameter name given twice, none named `q`.
    static func builtModel(_ field: Reference.Field, _ input: inout FuzzInput) -> [Reference.Element] {
        (0 ..< input.int(in: 0 ... 4)).map { _ in
            // Weights at and near the ends of the range, and some in between.
            let thousandths = [0, 1, 10, 100, 120, 500, 999, 1000, 1000, 1000][input.int(below: 10)]
            switch field {
            case .accept:
                var parts = [tokens[input.int(below: tokens.count)], tokens[input.int(below: tokens.count)]]
                var names: Set<String> = []
                for _ in 0 ..< input.int(in: 0 ... 3) {
                    let name = parameterNames[input.int(below: parameterNames.count)]
                    let value = input.int(below: 2) == 0
                        ? tokens[input.int(below: tokens.count)]
                        : String((0 ..< input.int(in: 0 ... 4)).map { _ in valueCharacters[input.int(below: valueCharacters.count)] })
                    if names.insert(Reference.lowercasedASCII(name)).inserted { parts += [name, value] }
                }
                return Reference.Element(parts: parts, thousandths: thousandths)
            case .acceptCharset:
                return Reference.Element(parts: [tokens[input.int(below: tokens.count)]], thousandths: thousandths)
            case .acceptEncoding:
                return Reference.Element(parts: [codings[input.int(below: codings.count)]], thousandths: thousandths)
            case .acceptLanguage:
                if input.int(below: 8) == 0 { return Reference.Element(parts: ["*"], thousandths: thousandths) }
                var subtags = [String((0 ..< input.int(in: 1 ... 8)).map { _ in letters[input.int(below: letters.count)] })]
                for _ in 0 ..< input.int(in: 0 ... 2) {
                    subtags.append(String((0 ..< input.int(in: 1 ... 8)).map { _ in alphanumerics[input.int(below: alphanumerics.count)] }))
                }
                return Reference.Element(parts: [subtags.joined(separator: "-")], thousandths: thousandths)
            }
        }
    }

    /// The model spelled as the input picks among the forms RFC 9110 allows.
    static func spelled(_ model: [Reference.Element], _ field: Reference.Field, _ input: inout FuzzInput) -> String {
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
        // A qvalue for `thousandths` in any spelling §12.4.2 allows: trailing zeros up to three
        // decimals, a bare point, or no point at all where the decimals are zero.
        func qvalue(_ thousandths: Int) -> String {
            if thousandths == 1000 {
                return "1" + ["", ".", ".0", ".00", ".000"][input.int(below: 5)]
            }
            let decimals = String(String(thousandths + 1000).dropFirst())
            let kept = decimals.reversed().drop { $0 == "0" }.count
            let digits = String(decimals.prefix(kept + input.int(below: 4 - kept)))
            return digits.isEmpty && input.int(below: 2) == 0 ? "0" : "0." + digits
        }
        // `;q=` and the weight, or nothing for a weight of 1 some of the time.
        func weight(_ thousandths: Int) -> String? {
            if thousandths == 1000, input.int(below: 2) == 0 { return nil }
            return whitespace() + ";" + whitespace() + (input.int(below: 2) == 0 ? "q" : "Q") + "=" + qvalue(thousandths)
        }
        func element(_ element: Reference.Element) -> String {
            switch field {
            case .accept:
                var parameters: [String] = []
                for index in stride(from: 2, to: element.parts.count, by: 2) {
                    let (name, value) = (element.parts[index], element.parts[index + 1])
                    let isToken = !value.isEmpty && value.unicodeScalars.allSatisfy(Reference.isTokenCharacter)
                    let written = Reference.lowercasedASCII(name) == "charset" ? recased(value) : value
                    // Empty parameters; bounded, as every read past the input is 0.
                    let empty = (0 ..< input.int(below: 3)).map { _ in whitespace() + ";" }.joined()
                    parameters.append(empty + whitespace() + ";" + whitespace() + recased(name) + "=" + (isToken && input.int(below: 2) == 0 ? written : quoted(written)))
                }
                if let weight = weight(element.thousandths) {
                    parameters.insert(weight, at: input.int(below: parameters.count + 1))
                }
                return recased(element.parts[0]) + "/" + recased(element.parts[1]) + parameters.joined() + (input.int(below: 4) == 0 ? whitespace() + ";" : "")
            case .acceptCharset, .acceptEncoding, .acceptLanguage:
                return recased(element.parts[0]) + (weight(element.thousandths) ?? "")
            }
        }
        var text = whitespace() + emptyElements()
        for (index, preference) in model.enumerated() {
            if index > 0 { text += whitespace() + "," + emptyElements() }
            text += whitespace() + element(preference)
        }
        return text + emptyElements() + whitespace()
    }
}

extension Reference.Element {
    init(_ preference: Accept.Preference) {
        let range = preference.mediaRange
        self.init(parts: [range.type, range.subtype] + range.parameters.flatMap { [$0.name, $0.value] }, thousandths: preference.quality.thousandths)
    }

    init(_ preference: AcceptCharset.Preference) {
        self.init(parts: [preference.charset], thousandths: preference.quality.thousandths)
    }

    init(_ preference: AcceptEncoding.Preference) {
        let name = switch preference.coding {
        case .identity: "identity"
        case .any: "*"
        case let .contentCoding(coding): coding.name
        }
        self.init(parts: [name], thousandths: preference.quality.thousandths)
    }

    init(_ preference: AcceptLanguage.Preference) {
        self.init(parts: [preference.languageRange.subtags.joined(separator: "-")], thousandths: preference.quality.thousandths)
    }
}

/// The naive reference: content negotiation values read with regular expressions transliterated
/// from the ABNF.
enum Reference {
    enum Field: CaseIterable {
        case accept, acceptCharset, acceptEncoding, acceptLanguage
    }

    /// A preference as the reference reads it: for Accept the type, the subtype, then each
    /// parameter's name and value; for the others the charset, coding or language range; each as
    /// written, with the weight in thousandths.
    struct Element: Equatable, CustomStringConvertible {
        let parts: [String]
        let thousandths: Int

        var description: String { "\(parts)@\(thousandths)" }
    }

    // RFC 9110 §5.6.2 tchar and token, §5.6.3 OWS, §5.6.4 qdtext, quoted-pair and obs-text (any
    // scalar past ASCII), §5.6.6 parameters, §12.4.2 weight and qvalue, RFC 4647 §2.1
    // language-range. Possessive quantifiers: nothing after a token starts with a tchar, nothing
    // after OWS with a space or a tab, nothing after a subtag's eight characters is another of
    // them in a valid value, and a qvalue's fourth decimal fails whatever follows.
    static let token = #"[!#$%&'*+\-.^_`|~0-9A-Za-z]++"#
    static let quotedString = #""(?:[\t \x{21}\x{23}-\x{5B}\x{5D}-\x{7E}\x{80}-\x{10FFFF}]|\\[\t \x{21}-\x{7E}\x{80}-\x{10FFFF}])*+""#
    static let ows = #"[ \t]*+"#
    static let qvalue = #"(?:0(?:\.[0-9]{0,3}+)?|1(?:\.0{0,3}+)?)"#
    static let weight = "\(ows);\(ows)[qQ]=(\(qvalue))"
    static let parameter = "(\(token))=(\(token)|\(quotedString))"
    static let mediaRange = "(\(token))/(\(token))((?:\(ows);\(ows)(?:\(parameter))?)*+)"
    static let tokenElement = "(\(token))(?:\(weight))?"
    static let languageRange = #"(\*|[A-Za-z]{1,8}+(?:-[A-Za-z0-9]{1,8}+)*+)"#
    static let languageElement = "\(languageRange)(?:\(weight))?"
    // §5.6.1.2's recipient list form, `[ element ] *( OWS "," OWS [ element ] )`, written without
    // the choice of which OWS a space belongs to, as FuzzAcceptPatch's reference explains.
    static let separators = #"[ \t,]*+"#
    static func list(_ element: String) -> String {
        "\(separators)(?:\(element)(?:\(ows),\(separators)\(element))*+)?\(separators)"
    }

    // Compiled once, as compiling them for every input slows the run a hundredfold. Regex isn't
    // Sendable; libFuzzer calls the target on one thread.
    // The patterns are literals that compile, so the force unwraps can't fire.
    nonisolated(unsafe) static let acceptList = try! Regex(list(mediaRange)).matchingSemantics(.unicodeScalar)
    nonisolated(unsafe) static let tokenList = try! Regex(list(tokenElement)).matchingSemantics(.unicodeScalar)
    nonisolated(unsafe) static let languageList = try! Regex(list(languageElement)).matchingSemantics(.unicodeScalar)
    nonisolated(unsafe) static let mediaRangePattern = try! Regex(mediaRange).matchingSemantics(.unicodeScalar)
    nonisolated(unsafe) static let parameterPattern = try! Regex(parameter).matchingSemantics(.unicodeScalar)
    nonisolated(unsafe) static let tokenElementPattern = try! Regex(tokenElement).matchingSemantics(.unicodeScalar)
    nonisolated(unsafe) static let languageElementPattern = try! Regex(languageElement).matchingSemantics(.unicodeScalar)
    nonisolated(unsafe) static let qvaluePattern = try! Regex(qvalue).matchingSemantics(.unicodeScalar)

    /// Reads `fieldValue` as `field`, giving its preferences as written, or `nil` when the
    /// grammar rejects it, or an Accept media range gives a parameter name twice or a `q` that
    /// isn't one unquoted qvalue.
    static func preferences(_ fieldValue: String, _ field: Field) -> [Element]? {
        // In a value the whole pattern accepts, each match from the left is one element: a
        // separator can't start one, and an element read as far as it goes ends where the list
        // read it to.
        switch field {
        case .accept:
            guard (try? acceptList.wholeMatch(in: fieldValue)) != nil else { return nil }
            var elements: [Element] = []
            for match in fieldValue.matches(of: mediaRangePattern) {
                guard let type = match.output[1].substring, let subtype = match.output[2].substring, let rest = match.output[3].substring else { return nil }
                var parts = [String(type), String(subtype)]
                var weights: [Int] = []
                for found in rest.matches(of: parameterPattern) {
                    guard let name = found.output[1].substring, let value = found.output[2].substring else { return nil }
                    // RFC 9110 §12.5.1: any parameter named "q" is the weight.
                    if lowercasedASCII(String(name)) == "q" {
                        guard (try? qvaluePattern.wholeMatch(in: value)) != nil else { return nil }
                        weights.append(thousandths(String(value)))
                    } else {
                        parts += [String(name), unquoted(value)]
                    }
                }
                let names = stride(from: 2, to: parts.count, by: 2).map { lowercasedASCII(parts[$0]) }
                guard Set(names).count == names.count, weights.count <= 1 else { return nil }
                elements.append(Element(parts: parts, thousandths: weights.first ?? 1000))
            }
            return elements
        case .acceptCharset:
            return simpleElements(fieldValue, whole: tokenList, element: tokenElementPattern)
        case .acceptEncoding:
            // codings = content-coding / "identity" / "*" (RFC 9110 §12.5.3): `identity` in any
            // case (RFC 5234 §2.3) is the identity coding, read without its spelling.
            return simpleElements(fieldValue, whole: tokenList, element: tokenElementPattern)?.map { element in
                lowercasedASCII(element.parts[0]) == "identity" ? Element(parts: ["identity"], thousandths: element.thousandths) : element
            }
        case .acceptLanguage:
            return simpleElements(fieldValue, whole: languageList, element: languageElementPattern)
        }
    }

    /// The elements of a list of `value [ weight ]`, or `nil` when `whole` doesn't match.
    static func simpleElements(_ fieldValue: String, whole: Regex<AnyRegexOutput>, element: Regex<AnyRegexOutput>) -> [Element]? {
        guard (try? whole.wholeMatch(in: fieldValue)) != nil else { return nil }
        var elements: [Element] = []
        for match in fieldValue.matches(of: element) {
            guard let value = match.output[1].substring else { return nil }
            elements.append(Element(parts: [String(value)], thousandths: match.output[2].substring.map { thousandths(String($0)) } ?? 1000))
        }
        return elements
    }

    /// A qvalue's weight in thousandths: 1000 for a `1`, else its decimals padded to three.
    static func thousandths(_ qvalue: String) -> Int {
        if qvalue.hasPrefix("1") { return 1000 }
        let decimals = qvalue.dropFirst(2)
        return Int(String((decimals + "000").prefix(3))) ?? -1
    }

    /// The parts equality reads: for Accept lowercased type, subtype and names, a lowercased
    /// charset value, every other value as written, and parameters keyed by name so their order is
    /// ignored; for Accept-Encoding the lowercased coding, `x-gzip` read as `gzip` and `x-compress`
    /// as `compress`; for the others the lowercased text. The weight compares exactly; the order of the
    /// preferences matters.
    static func comparable(_ elements: [Element], _ field: Field) -> [[String]] {
        elements.map { element in
            let weight = String(element.thousandths)
            switch field {
            case .accept:
                let keys = stride(from: 2, to: element.parts.count, by: 2).map { index in
                    let name = lowercasedASCII(element.parts[index])
                    return "\(name)=\(name == "charset" ? lowercasedASCII(element.parts[index + 1]) : element.parts[index + 1])"
                }
                return [lowercasedASCII(element.parts[0]), lowercasedASCII(element.parts[1])] + keys.sorted() + [weight]
            case .acceptEncoding:
                // RFC 9110 §8.4.1.1 and §8.4.1.3: x-compress is compress, x-gzip is gzip.
                let coding = lowercasedASCII(element.parts[0])
                return [["x-gzip": "gzip", "x-compress": "compress"][coding] ?? coding, weight]
            case .acceptCharset, .acceptLanguage:
                return [lowercasedASCII(element.parts[0]), weight]
            }
        }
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
