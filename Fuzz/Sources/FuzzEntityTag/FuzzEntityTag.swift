// EntityTag, IfMatch and IfNoneMatch against a model. Each input is one of three kinds of field
// value: pieces of the grammar strung together (`W/`, `w/`, quotes, `*`, commas, whitespace,
// backslashes, controls and non-ASCII characters), a list of tags built from a model and spelled
// in any of the ways RFC 9110 §5.6.1.2 has a recipient accept (OWS around each comma, empty
// elements anywhere), or such a spelling with one to three bytes inserted, replaced or removed,
// mostly bytes the grammar gives meaning to.
//
// For any value: `EntityTag` parses it exactly when a naive reference (a regular expression
// transliterated from RFC 9110 §8.8.3's ABNF, with OWS around it) says it is one entity tag, and
// `IfMatch` and `IfNoneMatch` exactly when the reference says it is `"*" / #entity-tag` in the
// recipient's list form, to the tags, in order, that the reference reads. A parsed value
// serializes and parses back to itself, and serializes the same way again; a copy taken before
// that is still equal. For a built list, it parses to its model. Every pair of tags read compares
// as RFC 9110 §8.8.3.2's two functions, written out on bytes, say, equality agrees with bytes and
// weakness, and equal tags hash alike. Nothing may trap.

import Foundation
import FuzzSupport
import RESTService

@main
enum FuzzEntityTag {
    static func main() {
        runFuzzer(fuzz)
    }

    static let pieces = [
        "\"", "W/", "w/", "W", "/", "*", ",", ", ", " ,", " ", "\t", "a", "1", "!", "#", "~", "\\", "é", "\u{01}", "\u{7F}", "\n", "",
        "\"a\"", "W/\"a\"", "\"\"",
    ]
    // Characters an opaque tag may hold: few, so tags collide often, with etagc's edges and the
    // bytes a list gives meaning to.
    static let tagCharacters: [Character] = Array("a1!#~,*/W\\é")
    // Space, tab, `,`, `"`, `*`, `W`, `w`, `/`, `\`, `!`, NUL, DEL and a UTF-8 lead byte.
    static let grammarBytes: [UInt8] = [0x20, 0x09, 0x2C, 0x22, 0x2A, 0x57, 0x77, 0x2F, 0x5C, 0x21, 0x00, 0x7F, 0xC3]

    static func fuzz(_ input: inout FuzzInput) {
        switch input.int(below: 3) {
        case 0:
            let fieldValue = (0 ..< input.int(in: 0 ... 14)).map { _ in pieces[input.int(below: pieces.count)] }.joined()
            checkAnyValue(fieldValue)
        case 1:
            let model = builtModel(&input)
            let fieldValue = spelled(model, &input)
            let actual = checkAnyValue(fieldValue)
            check(actual.map { $0.map(Reference.Tag.init) == model } ?? false, "\(fieldValue.debugDescription), spelled from \(model), parsed as \(String(describing: actual))")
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

    /// Checks every property of `fieldValue` against the reference, and returns the tags
    /// `IfNoneMatch` read, or `nil` for `*` or a malformed list.
    @discardableResult
    static func checkAnyValue(_ fieldValue: String) -> [EntityTag]? {
        // The same value as bytes through HTTPFields, as UTF-8 and with each character from
        // U+0080 through U+00FF as one byte, so it isn't UTF-8 (RFC 9110 §5.5).
        checkFieldBytes(EntityTag.self, Array(fieldValue.utf8), context: ())
        checkFieldBytes(EntityTag.self, isoLatin1Spelling(fieldValue), context: ())
        checkFieldBytes(IfMatch.self, Array(fieldValue.utf8), context: ())
        checkFieldBytes(IfMatch.self, isoLatin1Spelling(fieldValue), context: ())
        checkFieldBytes(IfNoneMatch.self, Array(fieldValue.utf8), context: ())
        checkFieldBytes(IfNoneMatch.self, isoLatin1Spelling(fieldValue), context: ())
        let actualTag = try? EntityTag(fieldValue)
        let expectedTag = Reference.entityTag(fieldValue)
        check(actualTag.map(Reference.Tag.init) == expectedTag, "EntityTag(\(fieldValue.debugDescription)) is \(String(describing: actualTag)), the reference read \(String(describing: expectedTag))")
        if let actualTag {
            let snapshot = actualTag
            let reparsed = try? EntityTag(actualTag.fieldValue)
            check(reparsed == actualTag && reparsed?.fieldValue == actualTag.fieldValue, "\(actualTag) serialized as \(actualTag.fieldValue.debugDescription), which parsed as \(String(describing: reparsed))")
            check(snapshot == actualTag, "a copy of \(actualTag) changed")
        }

        let actualIfMatch = try? IfMatch(fieldValue)
        let actualIfNoneMatch = try? IfNoneMatch(fieldValue)
        let expectedList = Reference.list(fieldValue)
        check(Reference.List(actualIfMatch) == expectedList, "IfMatch(\(fieldValue.debugDescription)) is \(String(describing: actualIfMatch)), the reference read \(String(describing: expectedList))")
        check(Reference.List(actualIfNoneMatch) == expectedList, "IfNoneMatch(\(fieldValue.debugDescription)) is \(String(describing: actualIfNoneMatch)), the reference read \(String(describing: expectedList))")
        if let actualIfMatch {
            let snapshot = actualIfMatch
            let reparsed = try? IfMatch(actualIfMatch.fieldValue)
            check(reparsed == actualIfMatch && reparsed?.fieldValue == actualIfMatch.fieldValue, "\(actualIfMatch) serialized as \(actualIfMatch.fieldValue.debugDescription), which parsed as \(String(describing: reparsed))")
            check(snapshot == actualIfMatch, "a copy of \(actualIfMatch) changed")
        }
        if let actualIfNoneMatch {
            let reparsed = try? IfNoneMatch(actualIfNoneMatch.fieldValue)
            check(reparsed == actualIfNoneMatch && reparsed?.fieldValue == actualIfNoneMatch.fieldValue, "\(actualIfNoneMatch) serialized as \(actualIfNoneMatch.fieldValue.debugDescription), which parsed as \(String(describing: reparsed))")
        }

        guard case .entityTags(let tags) = actualIfNoneMatch else { return nil }
        for first in tags {
            for second in tags {
                checkComparison(first, second)
            }
        }
        return tags
    }

    /// Checks the two comparisons, equality and the hash of a pair against their definitions.
    static func checkComparison(_ first: EntityTag, _ second: EntityTag) {
        let sameBytes = Array(first.opaqueTag.utf8) == Array(second.opaqueTag.utf8)
        let expectedStrong = !first.isWeak && !second.isWeak && sameBytes
        let expectedEqual = first.isWeak == second.isWeak && sameBytes
        check(first.strongly(matches: second) == expectedStrong, "\(first) strongly matching \(second) is \(first.strongly(matches: second))")
        check(first.weakly(matches: second) == sameBytes, "\(first) weakly matching \(second) is \(first.weakly(matches: second))")
        check((first == second) == expectedEqual, "\(first) == \(second) is \(first == second)")
        if first == second {
            check(first.hashValue == second.hashValue, "\(first) and \(second) are equal but hash differently")
        }
    }

    /// Up to five tags with short opaque tags from a small alphabet.
    static func builtModel(_ input: inout FuzzInput) -> [Reference.Tag] {
        (0 ..< input.int(in: 0 ... 5)).map { _ in
            Reference.Tag(
                isWeak: input.int(below: 2) == 0,
                opaqueTag: String((0 ..< input.int(in: 0 ... 3)).map { _ in tagCharacters[input.int(below: tagCharacters.count)] })
            )
        }
    }

    /// The tags spelled as a list, with whitespace around each comma and empty elements as the
    /// input picks.
    static func spelled(_ model: [Reference.Tag], _ input: inout FuzzInput) -> String {
        func whitespace() -> String { ["", "", " ", "\t", " \t "][input.int(below: 5)] }
        func emptyElements() -> String { (0 ..< input.int(below: 3)).map { _ in whitespace() + "," }.joined() }
        var text = whitespace() + emptyElements()
        for (index, tag) in model.enumerated() {
            if index > 0 { text += whitespace() + "," + emptyElements() }
            text += whitespace() + (tag.isWeak ? "W/" : "") + "\"" + tag.opaqueTag + "\""
        }
        return text + emptyElements() + whitespace()
    }
}

/// The naive reference: entity tags and lists read with regular expressions transliterated from
/// the ABNF.
enum Reference {
    /// An entity tag as plain parts, compared on its bytes.
    struct Tag: Equatable, CustomStringConvertible {
        let isWeak: Bool
        let opaqueTag: String

        init(isWeak: Bool, opaqueTag: String) {
            self.isWeak = isWeak
            self.opaqueTag = opaqueTag
        }

        init(_ entityTag: EntityTag) {
            self.init(isWeak: entityTag.isWeak, opaqueTag: entityTag.opaqueTag)
        }

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.isWeak == rhs.isWeak && Array(lhs.opaqueTag.utf8) == Array(rhs.opaqueTag.utf8)
        }

        var description: String { (isWeak ? "W/" : "") + opaqueTag.debugDescription }
    }

    /// An `If-Match` or `If-None-Match` value as plain parts.
    enum List: Equatable {
        case any
        case entityTags([Tag])
        case malformed

        init(_ value: IfMatch?) {
            switch value {
            case .any: self = .any
            case .entityTags(let tags): self = .entityTags(tags.map(Tag.init))
            case nil: self = .malformed
            }
        }

        init(_ value: IfNoneMatch?) {
            switch value {
            case .any: self = .any
            case .entityTags(let tags): self = .entityTags(tags.map(Tag.init))
            case nil: self = .malformed
            }
        }
    }

    // RFC 9110 §8.8.3 entity-tag, weak, opaque-tag and etagc (obs-text is any scalar past ASCII,
    // whose UTF-8 bytes are all 0x80 or more); §5.6.3 OWS; §13.1.1 and §13.1.2 `"*" / #entity-tag`
    // with §5.6.1.2's recipient list form, `[ element ] *( OWS "," OWS [ element ] )`, inside the
    // OWS around a field value. Written as it is, that form backtracks exponentially over runs of
    // spaces and commas, as each space can belong to the OWS on either side of a comma. This is the
    // same language without the choice: any spaces, tabs and commas before the first tag and after
    // the last, and between two tags a run of them holding at least one comma. Possessive
    // quantifiers, as nothing after a run can start with a space, a tab or a comma.
    static let ows = #"[ \t]*+"#
    static let separators = #"[ \t,]*+"#
    static let entityTagRule = #"(W/)?"([\x{21}\x{23}-\x{7E}\x{80}-\x{10FFFF}]*+)""#
    static let listRule = "(?:\(ows)\\*\(ows)|\(separators)(?:\(entityTagRule)(?:\(ows),\(separators)\(entityTagRule))*+)?\(separators))"
    // Compiled once, as compiling them for every input slows the run a hundredfold. Regex isn't
    // Sendable; libFuzzer calls the target on one thread.
    // The patterns are literals that compile, so the force unwraps can't fire.
    nonisolated(unsafe) static let entityTagPattern = try! Regex(entityTagRule).matchingSemantics(.unicodeScalar)
    nonisolated(unsafe) static let wholeEntityTagPattern = try! Regex("\(ows)\(entityTagRule)\(ows)").matchingSemantics(.unicodeScalar)
    nonisolated(unsafe) static let wholeListPattern = try! Regex(listRule).matchingSemantics(.unicodeScalar)

    /// Reads `fieldValue` as one entity tag, or gives `nil` when the grammar rejects it.
    static func entityTag(_ fieldValue: String) -> Tag? {
        guard let match = try? wholeEntityTagPattern.wholeMatch(in: fieldValue), let opaque = match.output[2].substring else { return nil }
        return Tag(isWeak: match.output[1].substring != nil, opaqueTag: String(opaque))
    }

    /// Reads `fieldValue` as `"*" / #entity-tag`.
    static func list(_ fieldValue: String) -> List {
        guard (try? wholeListPattern.wholeMatch(in: fieldValue)) != nil else { return .malformed }
        if fieldValue.unicodeScalars.contains("*"), !fieldValue.unicodeScalars.contains("\"") { return .any }
        // In a value the whole pattern accepts, quotes pair up as tags, so the tags are the
        // pattern's matches from the left.
        return .entityTags(fieldValue.matches(of: entityTagPattern).map { match in
            Tag(isWeak: match.output[1].substring != nil, opaqueTag: String(match.output[2].substring ?? ""))
        })
    }
}
