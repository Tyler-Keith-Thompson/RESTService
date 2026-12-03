// CacheControl against a model. Each input is one of four kinds: pieces of the grammar strung
// together (directive names in both cases, `=`, quotes, backslashes, commas, whitespace, digits,
// controls and non-ASCII characters), a list of directives built from a model and spelled in any
// of the ways RFC 9111 §5.2 and RFC 9110 §5.6.1.2 have a recipient accept (any case in a name, an
// argument as a token or a quoted-string with extra quoted-pairs, OWS around each comma, empty
// elements anywhere, field names in a quoted list with its own whitespace and empty elements), or
// such a spelling with one to three bytes inserted, replaced or removed, or an extension
// directive built from a name and an argument.
//
// For any value: it parses exactly when a naive reference (a regular expression transliterated
// from RFC 9111 §5.2's `#cache-directive` with §5.6.1.2's recipient list form) says it is valid,
// and then to the directives, in order, that the reference reads: a defined name with an argument
// its definition allows is its directive (delta-seconds clamped to 2^31, field names compared in
// lowercase), and anything else is an extension with its name and its argument unquoted. It
// serializes as the reference writes it (defined directives in their canonical form, extensions
// in the form they came in), and parses back to itself; a copy taken before that is still equal.
// Every pair of directives read is equal exactly when the reference's parts are, and equal ones
// hash alike. For a built list, it parses to its model. An extension builds exactly when its name
// is a token, its argument quotable, and the reference doesn't read the pair as a defined
// directive. Nothing may trap.

import FuzzSupport
import HTTPTypes
import RESTService

@main
enum FuzzCacheControl {
    static func main() {
        runFuzzer(fuzz)
    }

    static let pieces = [
        "max-age", "MAX-AGE", "max-stale", "min-fresh", "s-maxage", "no-cache", "private", "no-store", "Public", "must-revalidate", "x", "community",
        "=", "\"", "\\", ",", ", ", " ", "\t", "0", "5", "007", "2147483649", "-1", "a", "Set-Cookie", "é", "\u{01}", "\u{7F}", ";", "(", "",
    ]
    static let definedNames = [
        "max-age", "max-stale", "min-fresh", "s-maxage", "no-cache", "private", "no-store", "no-transform", "only-if-cached", "must-revalidate",
        "must-understand", "proxy-revalidate", "public",
    ]
    static let extensionNames = ["x", "Community", "immutable", "stale-while-revalidate", "a!#$%&'*+.^_`|~9"]
    static let fieldNames = ["a", "Set-Cookie", "x-B"]
    static let arguments = ["", "5", "007", "2147483648", "99999999999", "soon", "a b", "a, b", "Set-Cookie", "\"", "\\", "é", "\t", ";", ","]
    // Space, tab, `,`, `=`, `"`, `\`, a digit, a letter, `-`, NUL, DEL and a UTF-8 lead byte.
    static let grammarBytes: [UInt8] = [0x20, 0x09, 0x2C, 0x3D, 0x22, 0x5C, 0x35, 0x61, 0x2D, 0x00, 0x7F, 0xC3]

    static func fuzz(_ input: inout FuzzInput) {
        switch input.int(below: 4) {
        case 0:
            let fieldValue = (0 ..< input.int(in: 0 ... 14)).map { _ in pieces[input.int(below: pieces.count)] }.joined()
            checkAnyValue(fieldValue)
        case 1:
            let model = builtModel(&input)
            let fieldValue = spelled(model, &input)
            let actual = checkAnyValue(fieldValue)
            check(actual.map { $0.directives.map(Reference.Part.init) == model.map(\.part) } ?? false, "\(fieldValue.debugDescription), spelled from \(model), parsed as \(String(describing: actual))")
        case 2:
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
        default:
            let names = definedNames + extensionNames + ["", "a b", "é", "a=b"]
            let name = String(names[input.int(below: names.count)].map { input.int(below: 2) == 0 ? Character($0.uppercased()) : $0 })
            let argument = input.int(below: 3) == 0 ? nil : arguments[input.int(below: arguments.count)] + ["", "\u{01}", "\u{7F}"][input.int(below: 3)]
            checkExtension(name: name, argument: argument)
        }
    }

    /// Checks every property of `fieldValue` against the reference, and returns what parsing read.
    @discardableResult
    static func checkAnyValue(_ fieldValue: String) -> CacheControl? {
        // The same value as bytes through HTTPFields, as UTF-8 and with each character from
        // U+0080 through U+00FF as one byte, so it isn't UTF-8 (RFC 9110 §5.5).
        checkFieldBytes(CacheControl.self, Array(fieldValue.utf8), context: ())
        checkFieldBytes(CacheControl.self, isoLatin1Spelling(fieldValue), context: ())
        let actual = try? CacheControl(fieldValue)
        let expected = Reference.directives(fieldValue)
        check(actual?.directives.map(Reference.Part.init) == expected?.map(\.part), "CacheControl(\(fieldValue.debugDescription)) is \(String(describing: actual)), the reference read \(String(describing: expected))")
        guard let actual, let expected else { return actual }

        let snapshot = actual
        let expectedFieldValue = expected.map(\.serialized).joined(separator: ", ")
        check(actual.fieldValue == expectedFieldValue, "\(actual) serialized as \(actual.fieldValue.debugDescription), the reference wrote \(expectedFieldValue.debugDescription)")
        let reparsed = try? CacheControl(actual.fieldValue)
        check(reparsed == actual && reparsed?.fieldValue == actual.fieldValue, "\(actual) serialized as \(actual.fieldValue.debugDescription), which parsed as \(String(describing: reparsed))")
        check(snapshot == actual, "a copy of \(actual) changed")
        let expectedMaxAge = expected.lazy.compactMap { if case .seconds("max-age", let seconds) = $0.part { seconds } else { nil } }.first
        check(actual.maxAge == expectedMaxAge, "\(actual).maxAge is \(String(describing: actual.maxAge)), the reference read \(String(describing: expectedMaxAge))")

        for first in actual.directives {
            for second in actual.directives {
                let expectedEqual = Reference.Part(first) == Reference.Part(second)
                check((first == second) == expectedEqual, "\(first) == \(second) is \(first == second), the reference says \(expectedEqual)")
                if first == second {
                    check(first.hashValue == second.hashValue, "\(first) and \(second) are equal but hash differently")
                }
            }
        }
        return actual
    }

    /// Checks that an extension builds exactly when the reference says it may, and then parses
    /// back from its serialization.
    static func checkExtension(name: String, argument: String?) {
        let actual = try? CacheControl.Extension(name: name, argument: argument)
        let quotable = argument?.utf8.allSatisfy { $0 == 0x09 || (0x20 ... 0x7E).contains($0) || $0 >= 0x80 } ?? true
        let isDefined: Bool
        if case .other = Reference.part(name: name, argument: argument) { isDefined = false } else { isDefined = true }
        let expected = Reference.isToken(name) && quotable && !isDefined
        check((actual != nil) == expected, "Extension(name: \(name.debugDescription), argument: \(String(describing: argument?.debugDescription))) is \(String(describing: actual)), expected it to build: \(expected)")
        guard let actual else { return }
        check(actual.name == name && actual.argument == argument, "\(actual) doesn't hold \(name.debugDescription) and \(String(describing: argument))")
        let value = CacheControl([.extension(actual)])
        let reparsed = try? CacheControl(value.fieldValue)
        check(reparsed == value && reparsed?.fieldValue == value.fieldValue, "\(value) serialized as \(value.fieldValue.debugDescription), which parsed as \(String(describing: reparsed))")
    }

    /// A directive to spell: a name from the table and an argument, which may make it an extension.
    struct Built: CustomStringConvertible {
        let name: String
        /// The argument's parts: delta-seconds digits, field names, or extension text.
        let argument: Argument?

        enum Argument {
            case text(String)
            case fieldNames([String])
        }

        /// What the reference reads the directive as.
        var part: Reference.Part {
            switch argument {
            case nil: Reference.part(name: name, argument: nil)
            case .text(let text): Reference.part(name: name, argument: text)
            case .fieldNames(let names): Reference.part(name: name, argument: names.joined(separator: ","))
            }
        }

        var description: String { "\(name)\(argument.map { "=\($0)" } ?? "")" }
    }

    /// Up to five directives, defined and extensions, with arguments that fit or don't.
    static func builtModel(_ input: inout FuzzInput) -> [Built] {
        (0 ..< input.int(in: 0 ... 5)).map { _ in
            let names = definedNames + extensionNames
            let name = names[input.int(below: names.count)]
            let argument: Built.Argument? = switch input.int(below: 3) {
            case 0: nil
            case 1: .text(arguments[input.int(below: arguments.count)])
            default:
                // A list spelled with its own whitespace and empty elements reads as field names
                // only for the two directives that take them; for any other name it would be
                // extension text that depends on the spelling.
                name == "no-cache" || name == "private"
                    ? .fieldNames((0 ..< input.int(in: 1 ... 3)).map { _ in fieldNames[input.int(below: fieldNames.count)] })
                    : .text(fieldNames[input.int(below: fieldNames.count)])
            }
            return Built(name: name, argument: argument)
        }
    }

    /// The directives spelled as a list, with any case in their names, whitespace around each
    /// comma, empty elements and argument forms as the input picks.
    static func spelled(_ model: [Built], _ input: inout FuzzInput) -> String {
        func whitespace() -> String { ["", "", " ", "\t", " \t "][input.int(below: 5)] }
        func emptyElements() -> String { (0 ..< input.int(below: 3)).map { _ in whitespace() + "," }.joined() }
        func quoted(_ text: String) -> String {
            // Escapes `"` and `\`, and sometimes a character that needs no escape.
            "\"" + text.map { character in
                character == "\"" || character == "\\" || input.int(below: 4) == 0 ? "\\\(character)" : "\(character)"
            }.joined() + "\""
        }
        var text = whitespace() + emptyElements()
        for (index, directive) in model.enumerated() {
            if index > 0 { text += whitespace() + "," + emptyElements() }
            text += whitespace() + String(directive.name.map { input.int(below: 2) == 0 ? Character($0.uppercased()) : $0 })
            switch directive.argument {
            case nil:
                break
            case .text(let argument):
                // The token form only where the argument is a token, so the spelling stays valid.
                text += "=" + (Reference.isToken(argument) && input.int(below: 2) == 0 ? argument : quoted(argument))
            case .fieldNames(let names):
                if names.count == 1, input.int(below: 2) == 0 {
                    text += "=" + names[0]
                } else {
                    let list = emptyElements() + names.map { whitespace() + $0 + whitespace() }.joined(separator: "," + emptyElements()) + emptyElements()
                    text += "=" + quoted(list)
                }
            }
        }
        return text + emptyElements() + whitespace()
    }
}

/// The naive reference: a value read with regular expressions transliterated from the ABNF, and
/// each directive classified by a table.
enum Reference {
    /// A directive as plain parts, compared as RFC 9111 compares directives.
    enum Part: Equatable, CustomStringConvertible {
        /// A delta-seconds directive by its lowercase name; `nil` only for a bare `max-stale`.
        case seconds(String, UInt64?)
        /// A directive without an argument, by its lowercase name.
        case flag(String)
        /// `no-cache` or `private`, with its field names in lowercase.
        case fieldNames(String, [String])
        /// An extension: its name in lowercase and its argument.
        case other(String, String?)

        init(_ directive: CacheControl.Directive) {
            switch directive {
            case .maxAge(let seconds): self = .seconds("max-age", seconds)
            case .maxStale(let seconds): self = .seconds("max-stale", seconds)
            case .minFresh(let seconds): self = .seconds("min-fresh", seconds)
            case .sMaxAge(let seconds): self = .seconds("s-maxage", seconds)
            case .noCache(let names): self = .fieldNames("no-cache", names.map(\.canonicalName))
            case .private(let names): self = .fieldNames("private", names.map(\.canonicalName))
            case .noStore: self = .flag("no-store")
            case .noTransform: self = .flag("no-transform")
            case .onlyIfCached: self = .flag("only-if-cached")
            case .mustRevalidate: self = .flag("must-revalidate")
            case .mustUnderstand: self = .flag("must-understand")
            case .proxyRevalidate: self = .flag("proxy-revalidate")
            case .public: self = .flag("public")
            case .extension(let directive): self = .other(lowercased(directive.name), directive.argument)
            }
        }

        var description: String {
            switch self {
            case .seconds(let name, let seconds): "\(name)=\(String(describing: seconds))"
            case .flag(let name): name
            case .fieldNames(let name, let names): "\(name)=\(names)"
            case .other(let name, let argument): "extension \(name)=\(String(describing: argument?.debugDescription))"
            }
        }
    }

    /// A directive the reference read: its parts, and how it is serialized.
    struct Read: CustomStringConvertible {
        let part: Part
        let serialized: String
        var description: String { "\(part) as \(serialized.debugDescription)" }
    }

    static func lowercased(_ text: String) -> String {
        String(decoding: text.utf8.map { (0x41 ... 0x5A).contains($0) ? $0 + 0x20 : $0 }, as: UTF8.self)
    }

    static func isToken(_ text: String) -> Bool {
        (try? tokenPattern.wholeMatch(in: text)) != nil
    }

    /// Delta-seconds, `1*DIGIT`, read with its leading zeros dropped and any value past 2^31 as
    /// 2^31, or `nil` when the text is not one.
    static func deltaSeconds(_ text: String) -> UInt64? {
        guard !text.isEmpty, text.unicodeScalars.allSatisfy({ ("0" ... "9").contains($0) }) else { return nil }
        let digits = text.drop { $0 == "0" }
        guard digits.count <= 10, let value = UInt64(digits.isEmpty ? "0" : String(digits)) else { return 2_147_483_648 }
        return min(value, 2_147_483_648)
    }

    /// The elements of a comma-separated list, each trimmed of spaces and tabs, empty ones dropped.
    static func elements(_ text: String) -> [String] {
        text.split(separator: ",", omittingEmptySubsequences: false).map { element in
            String(element.drop { $0 == " " || $0 == "\t" }.reversed().drop { $0 == " " || $0 == "\t" }.reversed())
        }.filter { !$0.isEmpty }
    }

    /// `#field-name` in lowercase, or `nil` when an element is not a token.
    static func fieldNames(_ text: String) -> [String]? {
        let names = elements(text)
        guard names.allSatisfy(isToken) else { return nil }
        return names.map(lowercased)
    }

    /// The directive `name` with `argument`, unquoted, reads as: RFC 9111's directive when its
    /// definition allows the argument, an extension otherwise.
    static func part(name: String, argument: String?) -> Part {
        let lowercaseName = lowercased(name)
        switch (lowercaseName, argument) {
        case ("max-stale", nil):
            return .seconds(lowercaseName, nil)
        case ("max-age", let argument?), ("max-stale", let argument?), ("min-fresh", let argument?), ("s-maxage", let argument?):
            if let seconds = deltaSeconds(argument) { return .seconds(lowercaseName, seconds) }
        case ("no-cache", nil), ("private", nil):
            return .fieldNames(lowercaseName, [])
        case ("no-cache", let argument?), ("private", let argument?):
            if let names = fieldNames(argument) { return .fieldNames(lowercaseName, names) }
        case ("no-store", nil), ("no-transform", nil), ("only-if-cached", nil), ("must-revalidate", nil), ("must-understand", nil), ("proxy-revalidate", nil),
             ("public", nil):
            return .flag(lowercaseName)
        default:
            break
        }
        return .other(lowercaseName, argument)
    }

    // RFC 9110 §5.6.2 token, §5.6.4 quoted-string (qdtext and quoted-pair, obs-text being any
    // scalar past ASCII, whose UTF-8 bytes are all 0x80 or more), §5.6.3 OWS; RFC 9111 §5.2
    // `#cache-directive` with §5.6.1.2's recipient list form, `[ element ] *( OWS "," OWS
    // [ element ] )`, inside the OWS around a field value. Written as it is, that form backtracks
    // exponentially over runs of spaces and commas, as each space can belong to the OWS on either
    // side of a comma. This is the same language without the choice: any spaces, tabs and commas
    // before the first directive and after the last, and between two directives a run of them
    // holding at least one comma. Possessive quantifiers, as nothing after a run can start with a
    // character the run takes.
    static let tokenRule = #"[!#$%&'*+\-.^_`|~0-9A-Za-z]++"#
    static let quotedRule = #""((?:[\t \x{21}\x{23}-\x{5B}\x{5D}-\x{7E}\x{80}-\x{10FFFF}]|\\[\t \x{21}-\x{7E}\x{80}-\x{10FFFF}])*+)""#
    static let directiveRule = "(\(tokenRule))(?:=(?:(\(tokenRule))|\(quotedRule)))?"
    static let listRule = #"[ \t,]*+"# + "(?:\(directiveRule)(?:[ \\t]*+,[ \\t,]*+\(directiveRule))*+)?" + #"[ \t,]*+"#
    // Compiled once, as compiling them for every input slows the run a hundredfold. Regex isn't
    // Sendable; libFuzzer calls the target on one thread.
    // The patterns are literals that compile, so the force unwraps can't fire.
    nonisolated(unsafe) static let tokenPattern = try! Regex(tokenRule).matchingSemantics(.unicodeScalar)
    nonisolated(unsafe) static let directivePattern = try! Regex(directiveRule).matchingSemantics(.unicodeScalar)
    nonisolated(unsafe) static let wholeListPattern = try! Regex(listRule).matchingSemantics(.unicodeScalar)
    nonisolated(unsafe) static let quotedPairPattern = try! Regex(#"\\(.)"#).matchingSemantics(.unicodeScalar)

    /// Reads `fieldValue` as `#cache-directive`, or gives `nil` when the grammar rejects it.
    static func directives(_ fieldValue: String) -> [Read]? {
        guard (try? wholeListPattern.wholeMatch(in: fieldValue)) != nil else { return nil }
        // In a value the whole pattern accepts, separators hold no token character or quote, so
        // the directives are the pattern's matches from the left.
        return fieldValue.matches(of: directivePattern).map { match in
            let name = String(match.output[1].substring ?? "")
            if let token = match.output[2].substring {
                return read(name: name, argument: String(token), isQuoted: false)
            }
            if let quoted = match.output[3].substring {
                let unquoted = String(quoted).replacing(quotedPairPattern) { String($0.output[1].substring ?? "") }
                return read(name: name, argument: unquoted, isQuoted: true)
            }
            return read(name: name, argument: nil, isQuoted: false)
        }
    }

    /// The directive read, with the serialization RFC 9111's sender rules give it, or the form it
    /// came in for an extension.
    static func read(name: String, argument: String?, isQuoted: Bool) -> Read {
        let directive = part(name: name, argument: argument)
        let serialized: String = switch directive {
        case .seconds(let name, let seconds): seconds.map { "\(name)=\($0)" } ?? name
        case .flag(let name): name
        case .fieldNames(let name, _):
            // The names as written, in their case.
            argument.map(elements).flatMap { $0.isEmpty ? nil : "\(name)=\"\($0.joined(separator: ", "))\"" } ?? name
        case .other:
            argument.map { argument in
                guard isQuoted else { return "\(name)=\(argument)" }
                let escaped = argument.unicodeScalars.map { $0 == "\"" || $0 == "\\" ? "\\\($0)" : "\($0)" }.joined()
                return "\(name)=\"\(escaped)\""
            } ?? name
        }
        return Read(part: directive, serialized: serialized)
    }
}
