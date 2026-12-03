// RangesSpecifier, AcceptRanges and IfRange against a model. Each input picks a field, then one of
// three kinds of field value: pieces of the grammars strung together (units in any case, `=`,
// digits, numbers either side of UInt64.max, `-`, other-range characters, commas, whitespace,
// quotes, `W/`, dates in each of RFC 9110 §5.6.7's forms, controls and non-ASCII characters), a
// value built from a model (for Range a unit and one to four int-ranges, suffix-ranges or, for a
// unit other than bytes, other-ranges, with leading zeros; for Accept-Ranges one to four units;
// both joined in any of the ways RFC 9110 §5.6.1.2 has a recipient accept, OWS around each comma
// and empty elements anywhere; for If-Range a strong or weak entity tag or a date), or such a
// value with one to three bytes inserted, replaced or removed, mostly bytes the grammars give
// meaning to.
//
// For Range and Accept-Ranges: the type parses the value exactly when a naive reference accepts it
// (the value split at its first `=` and its commas, each element trimmed of spaces and tabs and
// empty ones dropped, a unit checked as tchar, a range as other-range characters, then read as
// RFC 9110 §14.1.1's int-range or suffix-range when it is `digits "-" digits` with a side present,
// the numbers through the standard library's UInt64(_:), which gives nil past UInt64.max), to the
// unit and ranges, in order and as written, that the reference reads; an int-range whose last
// position is less than its first, a number past UInt64.max, an other-range in a bytes range set
// and an empty list are refused. A parsed value serializes and parses back to itself, and
// serializes the same way again; a copy taken before that is still equal. Building a parsed value
// from its parts through the public initializers gives the same value, and a built model parses
// to itself. Equality agrees with comparing units lowercased and ranges in order, and equal values
// hash alike.
//
// For If-Range: a value whose first byte past spaces and tabs is a double quote, or whose first
// two are `W/`, parses exactly when EntityTag (which FuzzEntityTag checks) reads it as a strong
// tag, and any other exactly when If-Modified-Since (which FuzzRetryAfter checks through the
// shared HTTP-date parser) reads it, to the same tag or instant; a parsed value round-trips, and
// the field's bytes, as UTF-8 and as ISO-8859-1, read and are sent as RFC 9110 §5.5's opaque
// obs-text (FuzzSupport/FieldBytes.swift). Nothing may trap.

import Foundation
import FuzzSupport
import RESTService

@main
enum FuzzRanges {
    static func main() {
        runFuzzer(fuzz)
    }

    static let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)

    static let pieces = [
        "bytes", "BYTES", "Bytes", "items", "none", "=", "0", "1", "9", "00", "-", ",", ", ", " ", "\t", "18446744073709551615",
        "18446744073709551616", "99999999999999999999", "a", "x", "..", "!", "~", "+", ";", "*", "/", "\"", "W/", "w/", "\"a\"", "W/\"a\"",
        "Sun, 06 Nov 1994 08:49:37 GMT", "Sunday, 06-Nov-94 08:49:37 GMT", "Sun Nov  6 08:49:37 1994", "Wed", "é", "\u{01}", "\u{7F}", "\n", "",
    ]
    static let units = ["bytes", "BYTES", "Bytes", "items", "none", "x-unit", "!~"]
    static let positions: [UInt64] = [0, 1, 9, 10, 499, 500, 1 << 32, .max - 1, .max]
    // Other-ranges no int-range or suffix-range reads.
    static let otherRanges = ["a", "-", "a..b", "1-2-3", "x=y", "~!", "0x10-", "--1"]
    // Characters an opaque tag may hold: few, so tags collide often, with etagc's edges.
    static let tagCharacters: [Character] = Array("a1!#~,W/\\é")
    // Space, tab, `,`, `=`, `-`, `0`, `9`, `a`, `"`, `W`, `/`, NUL, DEL and a UTF-8 lead byte.
    static let grammarBytes: [UInt8] = [0x20, 0x09, 0x2C, 0x3D, 0x2D, 0x30, 0x39, 0x61, 0x22, 0x57, 0x2F, 0x00, 0x7F, 0xC3]

    static func fuzz(_ input: inout FuzzInput) {
        let field = input.int(below: 3)
        switch input.int(below: 3) {
        case 0:
            let fieldValue = (0 ..< input.int(in: 0 ... 14)).map { _ in pieces[input.int(below: pieces.count)] }.joined()
            checkAnyValue(fieldValue, field: field)
        case 1:
            let fieldValue = built(&input, field: field)
            checkAnyValue(fieldValue.text, field: field)
            checkModel(fieldValue, field: field)
        default:
            var bytes = Array(built(&input, field: field).text.utf8)
            for _ in 0 ... input.int(below: 3) {
                let position = input.int(below: bytes.count + 1)
                // Mostly a byte the grammars give meaning to, so the edits land near their edges.
                let byte = input.int(below: 4) == 0 ? UInt8(input.byte()) : grammarBytes[input.int(below: grammarBytes.count)]
                switch input.int(below: 3) {
                case 0: bytes.insert(byte, at: position)
                case 1 where position < bytes.count: bytes[position] = byte
                default: if position < bytes.count { bytes.remove(at: position) }
                }
            }
            checkAnyValue(String(decoding: bytes, as: UTF8.self), field: field)
        }
    }

    /// A field value built from a model, with the model.
    struct Built {
        let text: String
        let unit: String?
        let ranges: [RangeSpecifier]
        let units: [String]
        let validator: IfRange.Validator?
    }

    /// Builds a value of `field` from a model and spells it as the input picks.
    static func built(_ input: inout FuzzInput, field: Int) -> Built {
        func whitespace() -> String { ["", "", " ", "\t", " \t "][input.int(below: 5)] }
        func emptyElements() -> String { (0 ..< input.int(below: 3)).map { _ in whitespace() + "," }.joined() }
        func zeros() -> String { String(repeating: "0", count: input.int(below: 3)) }
        func list(_ elements: [String]) -> String {
            var text = emptyElements()
            for (index, element) in elements.enumerated() {
                if index > 0 { text += whitespace() + "," + emptyElements() }
                text += whitespace() + element
            }
            return text + emptyElements() + whitespace()
        }
        switch field {
        case 0:
            let unit = units[input.int(below: units.count)]
            let isBytes = unit.lowercased() == "bytes"
            let ranges: [(String, RangeSpecifier)] = (0 ..< input.int(in: 1 ... 4)).map { _ in
                let first = positions[input.int(below: positions.count)]
                let second = positions[input.int(below: positions.count)]
                switch input.int(below: isBytes ? 3 : 4) {
                case 0: return ("\(zeros())\(min(first, second))-\(zeros())\(max(first, second))", .intRange(firstPosition: min(first, second), lastPosition: max(first, second)))
                case 1: return ("\(zeros())\(first)-", .intRange(firstPosition: first, lastPosition: nil))
                case 2: return ("-\(zeros())\(first)", .suffixRange(suffixLength: first))
                default:
                    let text = otherRanges[input.int(below: otherRanges.count)]
                    return (text, .otherRange(text))
                }
            }
            return Built(text: whitespace() + unit + "=" + list(ranges.map(\.0)), unit: unit, ranges: ranges.map(\.1), units: [], validator: nil)
        case 1:
            let names = (0 ..< input.int(in: 1 ... 4)).map { _ in units[input.int(below: units.count)] }
            return Built(text: whitespace() + list(names), unit: nil, ranges: [], units: names, validator: nil)
        default:
            if input.int(below: 2) == 0 {
                let opaqueTag = String((0 ..< input.int(in: 0 ... 3)).map { _ in tagCharacters[input.int(below: tagCharacters.count)] })
                let isWeak = input.int(below: 3) == 0
                // Every character drawn is an etagc, so the tag builds.
                let entityTag = try! EntityTag(opaqueTag: opaqueTag, isWeak: isWeak)
                return Built(text: whitespace() + entityTag.fieldValue + whitespace(), unit: nil, ranges: [], units: [], validator: isWeak ? nil : .entityTag(entityTag))
            }
            // An instant from 1900 to about 4770, whole seconds the input picks.
            let high = Int64(input.byte())
            let middle = Int64(input.byte())
            let low = Int64(input.byte())
            let seconds = -2_208_988_800 + (high << 16 | middle << 8 | low) * 5_400 + Int64(input.byte())
            let value = IfRange(date: Date(timeIntervalSince1970: TimeInterval(seconds)))
            return Built(text: whitespace() + value.fieldValue + whitespace(), unit: nil, ranges: [], units: [], validator: value.validator)
        }
    }

    /// Checks that a built value parses to its model.
    static func checkModel(_ built: Built, field: Int) {
        switch field {
        case 0:
            let actual = try? RangesSpecifier(built.text)
            guard let unit = built.unit else { return }
            check(actual?.unit.name == unit && actual?.rangeSet == built.ranges, "\(built.text.debugDescription), built from \(unit) \(built.ranges), parsed as \(String(describing: actual))")
        case 1:
            let actual = try? AcceptRanges(built.text)
            check(actual?.units.map(\.name) == built.units, "\(built.text.debugDescription), built from \(built.units), parsed as \(String(describing: actual))")
        default:
            let actual = try? IfRange(built.text, context: receivedAt)
            check(actual?.validator == built.validator, "\(built.text.debugDescription), built from \(String(describing: built.validator)), parsed as \(String(describing: actual))")
        }
    }

    /// Checks every property of `fieldValue`, read as `field`'s type, against the reference.
    static func checkAnyValue(_ fieldValue: String, field: Int) {
        switch field {
        case 0: checkRange(fieldValue)
        case 1: checkAcceptRanges(fieldValue)
        default: checkIfRange(fieldValue)
        }
    }

    static func checkRange(_ fieldValue: String) {
        let actual = try? RangesSpecifier(fieldValue)
        let expected = Reference.ranges(fieldValue)
        check(actual?.unit.name == expected?.unit && actual?.rangeSet == expected?.rangeSet, "RangesSpecifier(\(fieldValue.debugDescription)) is \(String(describing: actual)), the reference read \(String(describing: expected))")
        guard let actual else { return }
        let snapshot = actual
        let reparsed = try? RangesSpecifier(actual.fieldValue)
        check(reparsed == actual && reparsed?.unit.name == actual.unit.name && reparsed?.fieldValue == actual.fieldValue, "\(actual) serialized as \(actual.fieldValue.debugDescription), which parsed as \(String(describing: reparsed))")
        let rebuilt = try? RangesSpecifier(unit: RangeUnit(actual.unit.name), rangeSet: actual.rangeSet)
        check(rebuilt == actual, "\(actual) rebuilt from its parts as \(String(describing: rebuilt))")
        check(snapshot == actual, "a copy of \(actual) changed")
        // Against a second value read from the same pieces, so equal ones are common.
        if let other = try? RangesSpecifier(fieldValue.uppercased()) {
            let expectedEqual = actual.unit.name.lowercased() == other.unit.name.lowercased() && actual.rangeSet == other.rangeSet
            check((actual == other) == expectedEqual, "\(actual) == \(other) is \(actual == other)")
            check(actual != other || actual.hashValue == other.hashValue, "\(actual) and \(other) are equal but hash differently")
        }
    }

    static func checkAcceptRanges(_ fieldValue: String) {
        let actual = try? AcceptRanges(fieldValue)
        let expected = Reference.units(fieldValue)
        check(actual?.units.map(\.name) == expected, "AcceptRanges(\(fieldValue.debugDescription)) is \(String(describing: actual)), the reference read \(String(describing: expected))")
        guard let actual else { return }
        let snapshot = actual
        let reparsed = try? AcceptRanges(actual.fieldValue)
        check(reparsed == actual && reparsed?.fieldValue == actual.fieldValue, "\(actual) serialized as \(actual.fieldValue.debugDescription), which parsed as \(String(describing: reparsed))")
        let rebuilt = try? AcceptRanges(actual.units.map { try RangeUnit($0.name) })
        check(rebuilt == actual, "\(actual) rebuilt from its parts as \(String(describing: rebuilt))")
        check(snapshot == actual, "a copy of \(actual) changed")
        if let other = try? AcceptRanges(fieldValue.uppercased()) {
            let expectedEqual = actual.units.map { $0.name.lowercased() } == other.units.map { $0.name.lowercased() }
            check((actual == other) == expectedEqual, "\(actual) == \(other) is \(actual == other)")
            check(actual != other || actual.hashValue == other.hashValue, "\(actual) and \(other) are equal but hash differently")
        }
    }

    static func checkIfRange(_ fieldValue: String) {
        // The same value as bytes through HTTPFields, as UTF-8 and with each character from
        // U+0080 through U+00FF as one byte, so it isn't UTF-8 (RFC 9110 §5.5).
        checkFieldBytes(IfRange.self, Array(fieldValue.utf8), context: receivedAt)
        checkFieldBytes(IfRange.self, isoLatin1Spelling(fieldValue), context: receivedAt)
        let actual = try? IfRange(fieldValue, context: receivedAt)
        let expected = Reference.ifRange(fieldValue)
        check(actual?.validator == expected, "IfRange(\(fieldValue.debugDescription)) is \(String(describing: actual)), the reference read \(String(describing: expected))")
        guard let actual else { return }
        let snapshot = actual
        let reparsed = try? IfRange(actual.fieldValue, context: receivedAt)
        check(reparsed == actual && reparsed?.fieldValue == actual.fieldValue, "\(actual) serialized as \(actual.fieldValue.debugDescription), which parsed as \(String(describing: reparsed))")
        let rebuilt: IfRange? = switch actual.validator {
        case let .entityTag(entityTag): try? IfRange(entityTag: entityTag)
        case let .httpDate(date): IfRange(date: date)
        }
        check(rebuilt == actual, "\(actual) rebuilt from its parts as \(String(describing: rebuilt))")
        check(snapshot == actual, "a copy of \(actual) changed")
    }
}

/// The naive reference: values split at `=` and commas, elements trimmed, and each read plainly.
enum Reference {
    static func isWhitespace(_ scalar: Unicode.Scalar) -> Bool { scalar == " " || scalar == "\t" }

    /// tchar (RFC 9110 §5.6.2).
    static func isTokenCharacter(_ scalar: Unicode.Scalar) -> Bool {
        ("a" ... "z").contains(scalar) || ("A" ... "Z").contains(scalar) || ("0" ... "9").contains(scalar)
            || "!#$%&'*+-.^_`|~".unicodeScalars.contains(scalar)
    }

    /// other-range's characters, `%x21-2B / %x2D-7E` (RFC 9110 §14.1.1).
    static func isOtherRangeCharacter(_ scalar: Unicode.Scalar) -> Bool {
        (0x21 ... 0x2B).contains(scalar.value) || (0x2D ... 0x7E).contains(scalar.value)
    }

    /// `scalars` without the spaces and tabs at either end.
    static func trimmed(_ scalars: ArraySlice<Unicode.Scalar>) -> ArraySlice<Unicode.Scalar> {
        let start = scalars.firstIndex { !isWhitespace($0) } ?? scalars.endIndex
        let end = scalars.lastIndex { !isWhitespace($0) }.map { $0 + 1 } ?? start
        return scalars[start ..< max(start, end)]
    }

    /// The non-empty elements of a comma-separated list, each trimmed (RFC 9110 §5.6.1.2).
    static func listElements(_ scalars: ArraySlice<Unicode.Scalar>) -> [String] {
        scalars.split(separator: ",", omittingEmptySubsequences: false)
            .map { trimmed($0) }
            .filter { !$0.isEmpty }
            .map { String(String.UnicodeScalarView($0)) }
    }

    /// Reads `element`, a run of other-range characters: `digits "-" digits` with a side present
    /// is an int-range or a suffix-range, `nil` when a number is past UInt64.max or the last
    /// position is less than the first; anything else is an other-range.
    static func rangeSpecifier(_ element: String) -> RangeSpecifier? {
        let parts = element.unicodeScalars.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false).map { String(String.UnicodeScalarView($0)) }
        func isDigits(_ text: String) -> Bool { text.unicodeScalars.allSatisfy { ("0" ... "9").contains($0) } }
        guard parts.count == 2, isDigits(parts[0]), isDigits(parts[1]), !(parts[0].isEmpty && parts[1].isEmpty) else { return .otherRange(element) }
        if parts[0].isEmpty { return UInt64(parts[1]).map { .suffixRange(suffixLength: $0) } }
        guard let first = UInt64(parts[0]) else { return nil }
        if parts[1].isEmpty { return .intRange(firstPosition: first, lastPosition: nil) }
        guard let last = UInt64(parts[1]), last >= first else { return nil }
        return .intRange(firstPosition: first, lastPosition: last)
    }

    /// Reads a `Range` value, `range-unit "=" 1#range-spec`, with OWS around it.
    static func ranges(_ fieldValue: String) -> (unit: String, rangeSet: [RangeSpecifier])? {
        let scalars = trimmed(Array(fieldValue.unicodeScalars)[...])
        guard let equals = scalars.firstIndex(of: "=") else { return nil }
        let unit = scalars[..<equals]
        guard !unit.isEmpty, unit.allSatisfy(isTokenCharacter) else { return nil }
        let isBytes = String(String.UnicodeScalarView(unit)).lowercased() == "bytes"
        let elements = listElements(scalars[(equals + 1)...])
        guard !elements.isEmpty else { return nil }
        var rangeSet: [RangeSpecifier] = []
        for element in elements {
            guard element.unicodeScalars.allSatisfy(isOtherRangeCharacter), let range = rangeSpecifier(element) else { return nil }
            if case .otherRange = range, isBytes { return nil }
            rangeSet.append(range)
        }
        return (String(String.UnicodeScalarView(unit)), rangeSet)
    }

    /// Reads an `Accept-Ranges` value, `1#range-unit`.
    static func units(_ fieldValue: String) -> [String]? {
        let elements = listElements(Array(fieldValue.unicodeScalars)[...])
        guard !elements.isEmpty, elements.allSatisfy({ $0.unicodeScalars.allSatisfy(isTokenCharacter) }) else { return nil }
        return elements
    }

    /// Reads an `If-Range` value: an entity tag when it starts with a double quote or `W/`, which
    /// must be strong, else an HTTP-date.
    static func ifRange(_ fieldValue: String) -> IfRange.Validator? {
        let scalars = trimmed(Array(fieldValue.unicodeScalars)[...])
        if scalars.first == "\"" || scalars.starts(with: "W/".unicodeScalars) {
            guard let entityTag = try? EntityTag(fieldValue), !entityTag.isWeak else { return nil }
            return .entityTag(entityTag)
        }
        return (try? IfModifiedSince(fieldValue, context: FuzzRanges.receivedAt)).map { .httpDate($0.date) }
    }
}
