// ProblemDetails against a model. Each input is one of three kinds: a JSON text built from a model
// of members (standard names and extension ones, names given twice, any JSON value of the right
// type or another, nested arrays and objects, strings spelled with any escapes, numbers in any
// form RFC 8259 §6 allows, any whitespace), or occasionally a top-level value that isn't an
// object; such a text with one to three bytes inserted, replaced or removed, mostly bytes JSON's
// grammar gives meaning to; or a Content-Type built from pieces of the media type grammar.
//
// For a built text: an object reads, and each standard member is what the model's first member of
// that name says (RFC 9457 §3.1: a value of the wrong type ignored, `type` about:blank unless a
// string resolving by a table worked out from RFC 3986 §5.2, `status` a whole number from 100
// through 599), the extension members decode, through `extensions(as:)`, to the model's first
// member of each name, and a top-level value that isn't an object throws. For a mutated text,
// whatever reads keeps those ranges, and reading the same bytes again gives an equal value with an
// equal hash. For a Content-Type, the body is read exactly when the value is a media type whose
// type and subtype are `application/problem+json` in any case. Nothing may trap.

import Foundation
import FuzzSupport
import HTTPTypes
import RESTService

@main
enum FuzzProblemDetails {
    static func main() {
        runFuzzer(fuzz)
    }

    // A literal URL Foundation parses, so the force unwrap can't fire.
    static let base = URL(string: "https://api.example.org/foo/bar/123")!
    static let problemJSON = HTTPResponse(status: .badRequest, headerFields: [.contentType: "application/problem+json"])

    static let names = ["type", "title", "status", "detail", "instance", "balance", "accounts", "Type", "TITLE", "a", "", "é"]
    /// Strings a `type` or `instance` may hold, each with the URL it resolves to against ``base``,
    /// or `nil` when it isn't a URI-reference RFC 9457 lets stand.
    static let references: [(text: String, resolved: String?)] = [
        ("https://example.com/probs/out-of-credit", "https://example.com/probs/out-of-credit"),
        ("/types/123", "https://api.example.org/types/123"),
        ("example-problem", "https://api.example.org/foo/bar/example-problem"),
        ("../x", "https://api.example.org/foo/x"),
        ("about:blank", "about:blank"),
        ("tag:example@example.org,2021-09-17:OutOfLuck", "tag:example@example.org,2021-09-17:OutOfLuck"),
        ("?page=2", "https://api.example.org/foo/bar/123?page=2"),
        ("#f", "https://api.example.org/foo/bar/123#f"),
        ("", "https://api.example.org/foo/bar/123"),
        ("a b", nil),
        ("%zz", nil),
        ("https://bank.example@evil.example/", nil),
        ("é", nil),
    ]
    static let characters: [Character] = Array("aZ9 /\"\\\t\n\u{0}\u{1F}é日😀:")
    static let integers = [-1, 0, 30, 99, 100, 200, 404, 503, 599, 600, 999, 1000]
    static let spaces = ["", "", " ", "\t", "\n", "\r\n "]
    // Brackets, quotes, the backslash, `:` and `,`, a digit, a letter, `.`, `-`, `e`, NUL, a
    // UTF-8 lead byte and a byte UTF-8 never uses.
    static let grammarBytes: [UInt8] = Array("{}[]\"\\:, 0a.-e".utf8) + [0x00, 0xC3, 0xFF]
    static let mediaTypePieces = [
        "application", "APPLICATION", "Application", "text", "/", "problem+json", "PROBLEM+JSON", "Problem+Json", "json", "problem+xml",
        "problem", "+json", ";", " ", "\t", "charset=utf-8", "=", "\"", "a", ",", "",
    ]

    static func fuzz(_ input: inout FuzzInput) {
        switch input.int(below: 4) {
        case 0, 1:
            let model = Value.object(members(&input, depth: 0))
            let topLevel = input.int(below: 8) == 0 ? notAnObject(&input) : model
            checkBuilt(spelled(topLevel, &input), model: topLevel)
        case 2:
            var bytes = Array(spelled(.object(members(&input, depth: 0)), &input).utf8)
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
            checkAnyText(Data(bytes))
        default:
            let contentType = (0 ..< input.int(in: 0 ... 8)).map { _ in mediaTypePieces[input.int(below: mediaTypePieces.count)] }.joined()
            checkContentType(contentType)
        }
    }

    /// Checks a text built from `model` against it.
    static func checkBuilt(_ text: String, model: Value) {
        let data = Data(text.utf8)
        guard case .object(let members) = model else {
            check((try? ProblemDetails(data: data, response: problemJSON, context: base)) == nil, "\(text.debugDescription), not an object, read")
            return
        }
        let read: ProblemDetails?
        do {
            read = try ProblemDetails(data: data, response: problemJSON, context: base)
        } catch {
            check(false, "\(text.debugDescription) threw \(error)")
            return
        }
        guard let actual = read else {
            check(false, "\(text.debugDescription) under application/problem+json read as nil")
            return
        }
        let expected = Reference(members)
        // `nil` when the member is a string outside the table, whose resolution the reference
        // doesn't know; checkAnyText's ranges still apply.
        if let expectedType = expected.type {
            check(actual.type.absoluteString == expectedType, "\(text.debugDescription) read type \(actual.type), the reference \(expectedType)")
        }
        check(actual.title == expected.title, "\(text.debugDescription) read title \(String(describing: actual.title)), the reference \(String(describing: expected.title))")
        check(actual.status?.code == expected.status, "\(text.debugDescription) read status \(String(describing: actual.status)), the reference \(String(describing: expected.status))")
        check(actual.detail == expected.detail, "\(text.debugDescription) read detail \(String(describing: actual.detail)), the reference \(String(describing: expected.detail))")
        if let expectedInstance = expected.instance {
            check(
                actual.instance?.absoluteString == expectedInstance,
                "\(text.debugDescription) read instance \(String(describing: actual.instance)), the reference \(String(describing: expectedInstance))"
            )
        }
        let decoded = try? actual.extensions(as: Decoded.self)
        check(decoded?.members == expected.firstMembers, "\(text.debugDescription) decoded as \(String(describing: decoded?.members)), the reference \(expected.firstMembers)")
        checkStable(data, actual)
    }

    /// Checks what any text reads as keeps the ranges RFC 9457 gives the members.
    static func checkAnyText(_ data: Data) {
        guard let actual = try? ProblemDetails(data: data, response: problemJSON, context: base) else { return }
        check(actual.type.scheme != nil, "\(data) read a type without a scheme: \(actual.type)")
        check(actual.instance.map { $0.scheme != nil } ?? true, "\(data) read an instance without a scheme")
        check(actual.status.map { (100 ... 599).contains($0.code) } ?? true, "\(data) read status \(String(describing: actual.status))")
        _ = try? actual.extensions(as: Decoded.self)
        checkStable(data, actual)
    }

    /// Checks that reading `data` again gives a value equal to `actual`, with an equal hash, and
    /// that a copy is equal too.
    static func checkStable(_ data: Data, _ actual: ProblemDetails) {
        let again = try? ProblemDetails(data: data, response: problemJSON, context: base)
        check(again == actual && again?.hashValue == actual.hashValue, "\(data) read differently a second time")
        let copy = actual
        check(copy == actual, "a copy of \(actual) isn't equal to it")
    }

    /// Checks the body is read exactly when `contentType` is `application/problem+json`.
    static func checkContentType(_ contentType: String) {
        let response = HTTPResponse(status: .badRequest, headerFields: [.contentType: contentType])
        let actual = try? ProblemDetails(data: Data(#"{"title":"t"}"#.utf8), response: response, context: base)
        // MediaType's parser is fuzzed against a reference of its own (FuzzMediaType).
        let mediaType = try? MediaType(contentType)
        let expected = mediaType.map { $0.type.lowercased() == "application" && $0.subtype.lowercased() == "problem+json" } ?? false
        check((actual != nil) == expected, "\(contentType.debugDescription) read \(String(describing: actual)), the reference says \(expected)")
        check(actual.map { $0.title == "t" } ?? true, "\(contentType.debugDescription) read the wrong title")
    }

    // MARK: The model

    /// A JSON value. Numbers keep the text they are written with.
    indirect enum Value: Equatable, CustomStringConvertible {
        case string(String)
        /// The text, and its value when it is whole.
        case number(text: String, whole: Int?)
        case bool(Bool)
        case null
        case array([Value])
        case object([(name: String, value: Value)])

        static func == (lhs: Value, rhs: Value) -> Bool {
            switch (lhs, rhs) {
            case (.string(let a), .string(let b)): a == b
            case (.number(let a, _), .number(let b, _)): Double(a) == Double(b)
            case (.bool(let a), .bool(let b)): a == b
            case (.null, .null): true
            case (.array(let a), .array(let b)): a == b
            case (.object(let a), .object(let b)): a.map(\.name) == b.map(\.name) && a.map(\.value) == b.map(\.value)
            default: false
            }
        }

        var description: String {
            switch self {
            case .string(let text): text.debugDescription
            case .number(let text, _): text
            case .bool(let value): "\(value)"
            case .null: "null"
            case .array(let values): "\(values)"
            case .object(let members): "{\(members.map { "\($0.name.debugDescription): \($0.value)" }.joined(separator: ", "))}"
            }
        }

        /// The value as `JSONDecoder` hands an object's members over: each name once, its first
        /// member, sorted by name.
        var normalized: Value {
            switch self {
            case .array(let values): .array(values.map(\.normalized))
            case .object(let members): .object(firstMembers(members).map { ($0.name, $0.value.normalized) })
            default: self
            }
        }
    }

    /// Each name's first member, sorted by name, as RFC 8259 §4 leaves a repeated name to the
    /// parser and `JSONDecoder` keeps the first.
    static func firstMembers(_ members: [(name: String, value: Value)]) -> [(name: String, value: Value)] {
        var seen = Set<String>()
        return members.filter { seen.insert($0.name).inserted }.sorted { $0.name < $1.name }
    }

    static func members(_ input: inout FuzzInput, depth: Int) -> [(name: String, value: Value)] {
        (0 ..< input.int(in: 0 ... 6)).map { _ in
            let name = names[input.int(below: names.count)]
            return (name, value(for: name, &input, depth: depth))
        }
    }

    /// A value for the member `name`: mostly one of the type RFC 9457 gives it, when it has one.
    static func value(for name: String, _ input: inout FuzzInput, depth: Int) -> Value {
        guard input.int(below: 3) != 0 else { return anyValue(&input, depth: depth) }
        switch name {
        case "type", "instance": return .string(references[input.int(below: references.count)].text)
        case "status": return number(&input)
        default: return anyValue(&input, depth: depth)
        }
    }

    static func anyValue(_ input: inout FuzzInput, depth: Int) -> Value {
        switch input.int(below: depth < 2 ? 7 : 5) {
        case 0: .string(String((0 ..< input.int(in: 0 ... 5)).map { _ in characters[input.int(below: characters.count)] }))
        case 1: number(&input)
        case 2: .bool(input.int(below: 2) == 0)
        case 3: .null
        case 4: .string(references[input.int(below: references.count)].text)
        case 5: .array((0 ..< input.int(in: 0 ... 3)).map { _ in anyValue(&input, depth: depth + 1) })
        default: .object(members(&input, depth: depth + 1))
        }
    }

    /// A number in one of the forms RFC 8259 §6 allows, whole or not.
    static func number(_ input: inout FuzzInput) -> Value {
        let integer = integers[input.int(below: integers.count)]
        switch input.int(below: 6) {
        case 0: return .number(text: "\(integer)", whole: integer)
        case 1: return .number(text: "\(integer).0", whole: integer)
        case 2: return .number(text: "\(integer)E0", whole: integer)
        // Zero takes no more digits after it (RFC 8259 §6), so it is scaled the other way, with
        // an explicit sign: Foundation's JSONDecoder refuses `0e1` as a Double (macOS 27), though
        // it reads `0e+1`, `-0e1` and `0e-1`, and the extensions below decode numbers as Doubles.
        case 3: return .number(text: integer == 0 ? "0e+1" : "\(integer)0e-1", whole: integer)
        case 4: return .number(text: "\(integer).5", whole: nil)
        // Past a Double's range, positive so a decoder that refuses it is compared as +infinity.
        default: return .number(text: "\(abs(integer))e400", whole: integer == 0 ? 0 : nil)
        }
    }

    static func notAnObject(_ input: inout FuzzInput) -> Value {
        switch input.int(below: 4) {
        case 0: .array((0 ..< input.int(in: 0 ... 3)).map { _ in anyValue(&input, depth: 1) })
        case 1: .string("t")
        case 2: number(&input)
        default: .null
        }
    }

    /// The value as JSON text, with the whitespace and escapes the input picks.
    static func spelled(_ value: Value, _ input: inout FuzzInput) -> String {
        func space() -> String { spaces[input.int(below: spaces.count)] }
        let text: String
        switch value {
        case .string(let string): text = quoted(string, &input)
        case .number(let number, _): text = number
        case .bool(let bool): text = bool ? "true" : "false"
        case .null: text = "null"
        case .array(let values): text = "[" + values.map { spelled($0, &input) }.joined(separator: ",") + space() + "]"
        case .object(let members):
            text = "{" + members.map { quoted($0.name, &input) + space() + ":" + spelled($0.value, &input) }.map { space() + $0 }.joined(separator: ",") + space() + "}"
        }
        return space() + text + space()
    }

    /// `string` as a JSON string (RFC 8259 §7): `"` and `\` escaped, controls as `\u` escapes,
    /// and any other character escaped or not as the input picks.
    static func quoted(_ string: String, _ input: inout FuzzInput) -> String {
        var text = "\""
        for scalar in string.unicodeScalars {
            switch scalar {
            case "\"": text += "\\\""
            case "\\": text += "\\\\"
            case "/" where input.int(below: 2) == 0: text += "\\/"
            case "\n" where input.int(below: 2) == 0: text += "\\n"
            case "\t" where input.int(below: 2) == 0: text += "\\t"
            case _ where scalar.value < 0x20 || input.int(below: 4) == 0: text += utf16Escapes(scalar, &input)
            default: text.unicodeScalars.append(scalar)
            }
        }
        return text + "\""
    }

    /// `\uXXXX` for each UTF-16 code unit of `scalar`, so one past the BMP is a surrogate pair.
    static func utf16Escapes(_ scalar: Unicode.Scalar, _ input: inout FuzzInput) -> String {
        String(scalar).utf16.map { unit in
            let hex = String(unit, radix: 16, uppercase: input.int(below: 2) == 0)
            return "\\u" + String(repeating: "0", count: 4 - hex.count) + hex
        }.joined()
    }
}

/// The naive reference: what RFC 9457 §3.1 reads from an object's members.
struct Reference {
    /// The type's URL, or `nil` when it is a string outside the table.
    var type: String?
    var title: String?
    var status: Int?
    var detail: String?
    /// The instance's URL, `.some(nil)` when there is none, or `nil` when it is a string outside
    /// the table.
    var instance: String??
    /// Each name's first member, as a decoder of the whole object sees it.
    let firstMembers: [String: FuzzProblemDetails.Value]

    init(_ members: [(name: String, value: FuzzProblemDetails.Value)]) {
        let first = FuzzProblemDetails.firstMembers(members)
        firstMembers = Dictionary(uniqueKeysWithValues: first.map { ($0.name, $0.value.normalized) })
        // `.some(nil)` for a member that isn't a string or a string that isn't a URI-reference,
        // `nil` for a string outside the table.
        func resolved(_ value: FuzzProblemDetails.Value?) -> String?? {
            guard case .string(let text) = value else { return .some(nil) }
            return FuzzProblemDetails.references.first { $0.text == text }.map(\.resolved)
        }
        func string(_ value: FuzzProblemDetails.Value?) -> String? {
            guard case .string(let text) = value else { return nil }
            return text
        }
        type = resolved(firstMembers["type"]).map { $0 ?? "about:blank" }
        title = string(firstMembers["title"])
        detail = string(firstMembers["detail"])
        instance = resolved(firstMembers["instance"])
        if case .number(_, let whole?) = firstMembers["status"], (100 ... 599).contains(whole) { status = whole }
    }
}

/// The whole object decoded as `extensions(as:)` hands it to a caller's type, into the model's
/// values.
struct Decoded: Decodable {
    let members: [String: FuzzProblemDetails.Value]

    struct Name: CodingKey {
        let stringValue: String
        init(stringValue: String) { self.stringValue = stringValue }
        var intValue: Int? { nil }
        init?(intValue: Int) { nil }
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: Name.self)
        var members: [String: FuzzProblemDetails.Value] = [:]
        for name in container.allKeys {
            members[name.stringValue] = try container.decode(DecodedValue.self, forKey: name).value
        }
        self.members = members
    }
}

/// Any JSON value, decoded into the model's.
struct DecodedValue: Decodable {
    let value: FuzzProblemDetails.Value

    init(from decoder: any Decoder) throws {
        if let object = try? decoder.container(keyedBy: Decoded.Name.self) {
            value = .object(try object.allKeys.map { ($0.stringValue, try object.decode(DecodedValue.self, forKey: $0).value) }.sorted { $0.0 < $1.0 })
        } else if var array = try? decoder.unkeyedContainer() {
            var values: [FuzzProblemDetails.Value] = []
            while !array.isAtEnd { values.append(try array.decode(DecodedValue.self).value) }
            value = .array(values)
        } else {
            let single = try decoder.singleValueContainer()
            if single.decodeNil() {
                value = .null
            } else if let bool = try? single.decode(Bool.self) {
                value = .bool(bool)
            } else if let string = try? single.decode(String.self) {
                value = .string(string)
            } else {
                // A number too large for a Double, such as 1e400, decodes as no number; it is kept
                // as text the model compares by value, which is infinite on both sides.
                let number = (try? single.decode(Double.self)) ?? .infinity
                value = .number(text: "\(number)", whole: nil)
            }
        }
    }
}
