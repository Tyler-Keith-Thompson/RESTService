// ContentEncoding, ContentLanguage and ContentLocation against a model. Each input picks a field,
// then one of three kinds of field value: pieces of the grammars strung together (tokens and
// tchar symbols, subtags of every length from one to nine, `x`, singletons, grandfathered tags,
// `-`, commas, whitespace, URI pieces such as a scheme, `//`, `/`, `?`, `#`, `%` and percent-
// encodings, `@`, quotes, controls and non-ASCII characters), a value built from a model (for the
// list fields zero to four codings or language tags, the tags assembled from RFC 5646 §2.1's parts,
// spelled in any case and joined in any of the ways RFC 9110 §5.6.1.2 has a recipient accept, OWS
// around each comma and empty elements anywhere; for Content-Location a reference from a scheme,
// an authority, path segments and a query, with OWS around it), or such a value with one to three
// bytes inserted, replaced or removed, mostly bytes the grammars give meaning to.
//
// For a list field: the field's type parses the value exactly when a naive reference accepts it
// (regular expressions transliterated from RFC 9110 §8.4's `#content-coding` with §8.4.1's token,
// and §8.5's `#language-tag` with RFC 5646 §2.1's Language-Tag in any case, each in §5.6.1.2's
// recipient list form), to the elements, in order and as written, that the reference reads. A
// parsed value serializes and parses back to the same elements, and serializes the same way
// again; a copy taken before that is still equal. Building a parsed value from its parts through
// the public initializers gives the same value, and a built model parses to itself. Equality
// agrees with comparing the elements in order as the reference compares them (codings lowercased
// with x-gzip read as gzip and x-compress as compress, RFC 9110 §8.4.1.1 and §8.4.1.3; tags
// lowercased, RFC 5646 §2.1.1), and equal values hash alike.
//
// For Content-Location: the value parses exactly when Location (which FuzzLink checks against a
// transliteration of RFC 3986) parses it and the reference has no `#`, since absolute-URI and
// partial-URI are a URI-reference without a fragment (RFC 9110 §4.1, §8.7), to the same reference
// and URL; a parsed value serializes and parses back to itself. Nothing may trap.

import Foundation
import FuzzSupport
import RESTService

@main
enum FuzzRepresentationMetadata {
    static func main() {
        runFuzzer(fuzz)
    }

    static let pieces = [
        "gzip", "GZIP", "x-gzip", "X-Compress", "deflate", "!#$%&'*+-.^_`|~", "en", "EN", "abc", "Latn", "419", "1901", "abcde", "abcdefgh",
        "abcdefghi", "x", "X", "a", "u", "i", "klingon", "oed", "-", ",", ", ", " ", "\t", ";", "=", "\"", "https:", "//", "/", "?", "#",
        "%41", "%", "@", "..", "é", "\u{01}", "\n", "",
    ]
    static let tokens = ["gzip", "GZIP", "x-gzip", "X-GZIP", "compress", "x-compress", "deflate", "x-deflate", "br", "identity", "a", "9", "!~", "*"]
    /// Subtags for each part of RFC 5646 §2.1's langtag, a few of each so tags collide often.
    static let languages = ["en", "zh", "abc", "abcd", "abcde", "abcdefgh"]
    static let extendedLanguages = ["cmn", "yue", "abc"]
    static let scripts = ["Latn", "Hant"]
    static let regions = ["US", "gb", "419"]
    static let variants = ["1901", "1a2b", "rozaj", "abcdefgh"]
    static let singletons = ["a", "u", "0", "Z"]
    static let extensionSubtags = ["ab", "myext", "12345678"]
    static let privateUseSubtags = ["a", "1", "phonebk", "abcdefgh"]
    static let grandfathered = ["i-klingon", "I-AMI", "en-GB-oed", "sgn-CH-DE", "art-lojban", "zh-min-nan"]
    static let schemes = ["https:", "http:", "urn:", "HTTP:"]
    static let authorities = ["//h", "//example.com", "//u@h", "//[::1]", "//h:8"]
    static let segments = ["a", "b", ".", "..", "%41", ";x=1", "@", "!", "~"]
    static let bases = ["http://a/b/c/d;p?q", "https://h/x/", "http://a/b/c/d;p?q#f", "http://u@a:8/b"]
    // Space, tab, `,`, `-`, `#`, `%`, `/`, `?`, `:`, `@`, `x`, `a`, `0`, `"`, NUL, DEL and a UTF-8
    // lead byte.
    static let grammarBytes: [UInt8] = [0x20, 0x09, 0x2C, 0x2D, 0x23, 0x25, 0x2F, 0x3F, 0x3A, 0x40, 0x78, 0x61, 0x30, 0x22, 0x00, 0x7F, 0xC3]

    static func fuzz(_ input: inout FuzzInput) {
        let field = Reference.Field.allCases[input.int(below: Reference.Field.allCases.count)]
        switch input.int(below: 3) {
        case 0:
            let fieldValue = (0 ..< input.int(in: 0 ... 16)).map { _ in pieces[input.int(below: pieces.count)] }.joined()
            checkValue(fieldValue, field, &input)
        case 1:
            let (model, fieldValue) = built(field, &input)
            let actual = checkValue(fieldValue, field, &input)
            if field != .contentLocation {
                check(actual.map { Reference.comparable($0, field) == Reference.comparable(model, field) } ?? false, "\(field) \(fieldValue.debugDescription), built from \(model), parsed as \(String(describing: actual))")
            }
        default:
            var bytes = Array(built(field, &input).fieldValue.utf8)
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
            checkValue(String(decoding: bytes, as: UTF8.self), field, &input)
        }
    }

    /// Checks every property of `fieldValue` as `field`, and returns the elements a list field's
    /// type read, or `nil` for a malformed value or Content-Location.
    @discardableResult
    static func checkValue(_ fieldValue: String, _ field: Reference.Field, _ input: inout FuzzInput) -> [String]? {
        switch field {
        case .contentEncoding:
            return checkList(fieldValue, field, ContentEncoding.self, elements: { $0.codings.map(\.name) }, built: { elements in
                let codings = elements.compactMap { try? ContentCoding($0) }
                return codings.count == elements.count ? ContentEncoding(codings) : nil
            }, variants: { [ContentEncoding($0.codings.reversed()), ContentEncoding(Array($0.codings.dropLast())), ContentEncoding($0.codings + $0.codings.prefix(1))] })
        case .contentLanguage:
            return checkList(fieldValue, field, ContentLanguage.self, elements: { $0.tags.map { $0.subtags.joined(separator: "-") } }, built: { elements in
                let tags = elements.compactMap { try? LanguageTag(subtags: $0.split(separator: "-", omittingEmptySubsequences: false).map(String.init)) }
                return tags.count == elements.count ? ContentLanguage(tags) : nil
            }, variants: { [ContentLanguage($0.tags.reversed()), ContentLanguage(Array($0.tags.dropLast())), ContentLanguage($0.tags + $0.tags.prefix(1))] })
        case .contentLocation:
            // Every base is a literal URL that parses, so the force unwrap can't fire.
            let base = URL(string: bases[input.int(below: bases.count)])!
            checkLocation(fieldValue, base)
            return nil
        }
    }

    static func checkList<Value: HTTPFieldValue>(
        _ fieldValue: String,
        _ field: Reference.Field,
        _ type: Value.Type,
        elements: (Value) -> [String],
        built: ([String]) -> Value?,
        variants: (Value) -> [Value]
    ) -> [String]? where Value.Context == Void {
        let actual = try? Value(fieldValue, context: ())
        let expected = Reference.elements(fieldValue, field)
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

        let rebuilt = built(actualElements)
        check(rebuilt.map { elements($0) == actualElements && $0 == actual } ?? false, "\(field) built from \(actualElements) is \(String(describing: rebuilt))")

        for other in variants(actual) {
            let expectedEqual = Reference.comparable(actualElements, field) == Reference.comparable(elements(other), field)
            check((actual == other) == expectedEqual, "\(actual) == \(other) is \(actual == other), the reference says \(expectedEqual)")
            if actual == other {
                check(actual.hashValue == other.hashValue, "\(actual) and \(other) are equal but hash differently")
            }
        }
        return actualElements
    }

    static func checkLocation(_ fieldValue: String, _ base: URL) {
        let actual = try? ContentLocation(fieldValue, context: base)
        let location = try? Location(fieldValue, context: base)
        let expected = location.flatMap { $0.reference.contains("#") ? nil : $0 }
        check(actual?.reference == expected?.reference && actual?.url == expected?.url, "Content-Location \(fieldValue.debugDescription) against \(base) read as \(String(describing: actual)), Location as \(String(describing: location))")
        guard let actual else { return }
        let snapshot = actual
        let reparsed = try? ContentLocation(actual.fieldValue, context: base)
        check(reparsed == actual && reparsed?.hashValue == actual.hashValue, "\(actual) serialized as \(actual.fieldValue.debugDescription), which parsed as \(String(describing: reparsed))")
        check(snapshot == actual, "a copy of \(actual) changed")
    }

    /// A model of the field and its value spelled as the input picks among the forms RFC 9110
    /// allows: for the list fields the elements as written; for Content-Location none.
    static func built(_ field: Reference.Field, _ input: inout FuzzInput) -> (model: [String], fieldValue: String) {
        func whitespace() -> String { ["", "", " ", "\t", " \t "][input.int(below: 5)] }
        func emptyElements() -> String { (0 ..< input.int(below: 3)).map { _ in whitespace() + "," }.joined() }
        func pick(_ choices: [String]) -> String { choices[input.int(below: choices.count)] }
        // ASCII letters only, the case the comparisons ignore.
        func recased(_ text: String) -> String {
            String(String.UnicodeScalarView(text.unicodeScalars.map { scalar in
                guard scalar.isASCII, scalar.properties.isAlphabetic else { return scalar }
                let lower = Reference.lowercasedASCII(String(scalar)).unicodeScalars.first ?? scalar
                return input.int(below: 2) == 0 ? lower : Unicode.Scalar(lower.value - 32) ?? scalar
            }))
        }
        func languageTag() -> String {
            switch input.int(below: 8) {
            case 0: return pick(grandfathered)
            case 1: return "x" + (0 ... input.int(below: 3)).map { _ in "-" + pick(privateUseSubtags) }.joined()
            default:
                let language = pick(languages)
                var subtags = [language]
                if language.utf8.count <= 3 { subtags += (0 ..< input.int(below: 4)).map { _ in pick(extendedLanguages) } }
                if input.int(below: 2) == 0 { subtags.append(pick(scripts)) }
                if input.int(below: 2) == 0 { subtags.append(pick(regions)) }
                subtags += (0 ..< input.int(below: 3)).map { _ in pick(variants) }
                // Distinct singletons, as a model tag needn't repeat one to be well-formed.
                for singleton in singletons where input.int(below: 4) == 0 {
                    subtags.append(singleton)
                    subtags += (0 ... input.int(below: 2)).map { _ in pick(extensionSubtags) }
                }
                if input.int(below: 3) == 0 {
                    subtags.append("x")
                    subtags += (0 ... input.int(below: 2)).map { _ in pick(privateUseSubtags) }
                }
                return subtags.joined(separator: "-")
            }
        }
        switch field {
        case .contentEncoding, .contentLanguage:
            let model = (0 ..< input.int(in: 0 ... 4)).map { _ in recased(field == .contentEncoding ? pick(tokens) : languageTag()) }
            var text = whitespace() + emptyElements()
            for (index, element) in model.enumerated() {
                if index > 0 { text += whitespace() + "," + emptyElements() }
                text += whitespace() + element
            }
            return (model, text + emptyElements() + whitespace())
        case .contentLocation:
            var reference = ""
            if input.int(below: 3) == 0 { reference += pick(schemes) }
            if input.int(below: 3) == 0 { reference += pick(authorities) }
            for _ in 0 ..< input.int(below: 4) {
                reference += (input.int(below: 3) == 0 && reference.isEmpty ? "" : "/") + pick(segments)
            }
            if input.int(below: 3) == 0 { reference += "?" + pick(segments) }
            return ([], whitespace() + reference + whitespace())
        }
    }
}

/// The naive reference: representation metadata lists read with regular expressions
/// transliterated from the ABNF.
enum Reference {
    enum Field: CaseIterable {
        case contentEncoding, contentLanguage, contentLocation
    }

    // RFC 9110 §5.6.2 token, §5.6.3 OWS, RFC 5646 §2.1 Language-Tag in any case (§2.1.1).
    static let token = #"[!#$%&'*+\-.^_`|~0-9A-Za-z]+"#
    static let ows = #"[ \t]*"#
    static let languageTag: String = {
        let alphanum = "[A-Za-z0-9]"
        let language = "(?:[A-Za-z]{2,3}(?:-[A-Za-z]{3}){0,3}|[A-Za-z]{4}|[A-Za-z]{5,8})"
        let script = "(?:-[A-Za-z]{4})?"
        let region = "(?:-(?:[A-Za-z]{2}|[0-9]{3}))?"
        let variant = "(?:-(?:\(alphanum){5,8}|[0-9]\(alphanum){3}))*"
        let extensions = "(?:-[0-9A-WYZa-wyz](?:-\(alphanum){2,8})+)*"
        let privateUse = "[xX](?:-\(alphanum){1,8})+"
        let langtag = "\(language)\(script)\(region)\(variant)\(extensions)(?:-\(privateUse))?"
        let irregular = "en-gb-oed|i-ami|i-bnn|i-default|i-enochian|i-hak|i-klingon|i-lux|i-mingo|i-navajo|i-pwn|i-tao|i-tay|i-tsu|sgn-be-fr|sgn-be-nl|sgn-ch-de"
        let regular = "art-lojban|cel-gaulish|no-bok|no-nyn|zh-guoyu|zh-hakka|zh-min|zh-min-nan|zh-xiang"
        return "(?:\(langtag)|\(privateUse)|(?i:\(irregular)|\(regular)))"
    }()

    // Compiled once, as compiling them for every input slows the run a hundredfold. Regex isn't
    // Sendable; libFuzzer calls the target on one thread.
    // The patterns are literals that compile, so the force unwraps can't fire.
    nonisolated(unsafe) static let tokenPattern = try! Regex(token).matchingSemantics(.unicodeScalar)
    nonisolated(unsafe) static let languageTagPattern = try! Regex(languageTag).matchingSemantics(.unicodeScalar)
    nonisolated(unsafe) static let owsPattern = try! Regex(ows).matchingSemantics(.unicodeScalar)

    /// Reads `fieldValue` as `field`'s list, giving its elements as written, or `nil` when the
    /// grammar rejects it.
    ///
    /// §5.6.1.2's recipient list form, `[ element ] *( OWS "," OWS [ element ] )`: split at every
    /// comma (no element holds one), trim OWS from each piece, drop the empty ones, and match the
    /// rest whole.
    static func elements(_ fieldValue: String, _ field: Field) -> [String]? {
        let pattern = field == .contentEncoding ? tokenPattern : languageTagPattern
        var elements: [String] = []
        for piece in fieldValue.split(separator: ",", omittingEmptySubsequences: false) {
            let trimmed = trimmingOWS(piece)
            if trimmed.isEmpty { continue }
            guard (try? pattern.wholeMatch(in: trimmed)) != nil else { return nil }
            elements.append(String(trimmed))
        }
        return elements
    }

    /// The piece without spaces and tabs at either end.
    static func trimmingOWS(_ piece: Substring) -> Substring {
        let isOWS = { (scalar: Unicode.Scalar) in scalar == " " || scalar == "\t" }
        var scalars = piece.unicodeScalars[...]
        while let first = scalars.first, isOWS(first) { scalars.removeFirst() }
        while let last = scalars.last, isOWS(last) { scalars.removeLast() }
        return Substring(scalars)
    }

    /// The elements as equality reads them: lowercased, and for codings x-gzip as gzip and
    /// x-compress as compress. Order matters.
    static func comparable(_ elements: [String], _ field: Field) -> [String] {
        elements.map { element in
            let lowercased = lowercasedASCII(element)
            guard field == .contentEncoding else { return lowercased }
            return ["x-gzip": "gzip", "x-compress": "compress"][lowercased] ?? lowercased
        }
    }

    /// ASCII letters lowercased, as HTTP compares case-insensitively.
    static func lowercasedASCII(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.map { ("A" ... "Z").contains($0) ? Unicode.Scalar($0.value + 32)! : $0 }))
    }
}
