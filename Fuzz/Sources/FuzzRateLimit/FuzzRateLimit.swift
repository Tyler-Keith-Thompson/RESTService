// RateLimit's and RateLimitPolicy's parsers against a naive reference. Each input is one of three
// kinds of field value: pieces of the Structured Fields grammar strung together (identifiers,
// parameter keys and values of every bare item type, separators, whitespace and stray
// characters), a list built from a model of items with the draft's parameters and unknown ones,
// each value valid, of the wrong type or out of range, in any order and with any whitespace RFC
// 9651 allows, or such a list with one byte inserted, replaced or removed.
//
// The reference reads a value the way RFC 9651 §4.2 describes, written plainly: the bytes must be
// ASCII; leading spaces and trailing spaces and tabs are dropped; the rest splits into members at
// the commas outside Strings and Display Strings, each member trimmed of spaces and tabs and
// none empty; a member splits at its semicolons into a bare item and parameters, each matched by
// a regular expression transliterated from Appendix C's ABNF (the Byte Sequence's alphabet taken
// from §4.2.7's step 6); a String is unescaped, a Display String's bytes must be UTF-8, and a Byte
// Sequence is base64-decoded by hand, at most two `=` at its end, padding synthesized, pad bits
// ignored; and a parameter given twice keeps its last value, whose Byte Sequence must decode (an
// earlier one it replaced isn't checked, as the library never sees it). Then draft-ietf-httpapi-ratelimit-
// headers-12's rules: every member a Token or a String; for RateLimit (§3.1) `a` a non-negative
// Integer, `w` and `c` too when present and `pk` a Byte Sequence, else the whole field is
// malformed (§7); for RateLimit-Policy (§2.1) `q` a non-negative Integer, `qu` a String, `w` a
// positive Integer and `pk` a Byte Sequence, else that item alone is dropped.
//
// For any value: each parser accepts exactly when the reference does, to the same items in
// order; a parsed value serializes and parses back to itself, serializing the same way again;
// and the reference reads the serialization the same way. Nothing may trap.

import Foundation
import FuzzSupport
import RESTService

@main
enum FuzzRateLimit {
    static func main() {
        runFuzzer(fuzz)
    }

    static let pieces = [
        "a", "default", "DAY", "\"daily\"", "\"x y\"", "\"q\\\"t\"", "\"\\\\\"", "*", "A", ";", "; ", ";  ", "a=", "q=", "w=", "pk=", "c=", "qu=",
        "acme=", "0", "1", "60", "-1", "-0", "1.5", "1.", "999999999999999", "1000000000000000", "?1", "?0", "?2", ":YQ==:", ":YQ:", ":Y:",
        ":YQ=a:", "::", "\"requests\"", "requests", "@1", "%\"%c3%a9\"", "%\"%ff\"", "%\"%C3\"", ",", ", ", " ", "\t", "(", ")", "\\", "\"",
        "é", "\n", "=",
    ]
    static let names = ["day", "DAY", "\"day\"", "\"my policy\"", "a*b", "\"q\\\"t\"", "\"\"", "x:/y"]
    static let keys = ["a", "q", "w", "c", "pk", "qu", "acme", "x", "a", "q", "w"]
    static let values = [
        "0", "1", "60", "-1", "1.5", "999999999999999", "?1", ":YQ==:", ":YQ:", ":YR==:", "\"requests\"", "\"content-bytes\"", "requests",
        "@5", "%\"%c3%a9\"", ":YQ=a:", ":Y:", "\"5\"", "-0", "00", "86400",
    ]

    static func fuzz(_ input: inout FuzzInput) {
        switch input.int(below: 3) {
        case 0:
            let fieldValue = (0 ..< input.int(in: 0 ... 14)).map { _ in pieces[input.int(below: pieces.count)] }.joined()
            checkAnyValue(fieldValue)
        case 1:
            checkAnyValue(builtList(&input))
        default:
            var bytes = Array(builtList(&input).utf8)
            let position = input.int(below: bytes.count + 1)
            switch input.int(below: 3) {
            case 0: bytes.insert(UInt8(input.byte()), at: position)
            case 1 where position < bytes.count: bytes[position] = UInt8(input.byte())
            default: if position < bytes.count { bytes.remove(at: position) }
            }
            checkAnyValue(String(decoding: bytes, as: UTF8.self))
        }
    }

    /// A list of items from the model, with any of the draft's parameters and unknown ones, in any
    /// order, spelled with any whitespace RFC 9651 allows.
    static func builtList(_ input: inout FuzzInput) -> String {
        var fieldValue = String(repeating: " ", count: input.int(below: 3))
        for index in 0 ..< input.int(in: 0 ... 4) {
            if index > 0 { fieldValue += [",", ", ", " ,\t", "\t,  "][input.int(below: 4)] }
            fieldValue += names[input.int(below: names.count)]
            for _ in 0 ..< input.int(in: 0 ... 5) {
                fieldValue += ";" + String(repeating: " ", count: input.int(below: 3)) + keys[input.int(below: keys.count)]
                // A key alone is the Boolean true.
                if input.int(below: 8) != 0 { fieldValue += "=" + values[input.int(below: values.count)] }
            }
        }
        return fieldValue + ["", " ", "\t", " \t "][input.int(below: 4)]
    }

    static func checkAnyValue(_ fieldValue: String) {
        let items = Reference.items(fieldValue)

        let expectedLimits = items.flatMap { Reference.serviceLimits(from: $0) }
        let actualLimits = try? RateLimit(fieldValue)
        check(actualLimits.map { Reference.serviceLimits(of: $0) } == expectedLimits, "RateLimit \(fieldValue.debugDescription) parsed as \(String(describing: actualLimits)), expected \(String(describing: expectedLimits))")
        if let actualLimits {
            let serialized = actualLimits.fieldValue
            let reparsed = try? RateLimit(serialized)
            check(reparsed == actualLimits, "RateLimit \(fieldValue.debugDescription) parsed as \(actualLimits), whose \(serialized.debugDescription) parsed as \(String(describing: reparsed))")
            check(reparsed?.fieldValue == serialized, "RateLimit \(serialized.debugDescription) serialized again as \(String(describing: reparsed?.fieldValue.debugDescription))")
            let referenceRead = Reference.items(serialized).flatMap { Reference.serviceLimits(from: $0) }
            check(referenceRead == expectedLimits, "RateLimit \(serialized.debugDescription) reads in the reference as \(String(describing: referenceRead)), expected \(String(describing: expectedLimits))")
        }

        let expectedPolicies = items.flatMap { Reference.policies(from: $0) }
        let actualPolicies = try? RateLimitPolicy(fieldValue)
        check(actualPolicies.map { Reference.policies(of: $0) } == expectedPolicies, "RateLimit-Policy \(fieldValue.debugDescription) parsed as \(String(describing: actualPolicies)), expected \(String(describing: expectedPolicies))")
        if let actualPolicies {
            let serialized = actualPolicies.fieldValue
            let reparsed = try? RateLimitPolicy(serialized)
            check(reparsed == actualPolicies, "RateLimit-Policy \(fieldValue.debugDescription) parsed as \(actualPolicies), whose \(serialized.debugDescription) parsed as \(String(describing: reparsed))")
            check(reparsed?.fieldValue == serialized, "RateLimit-Policy \(serialized.debugDescription) serialized again as \(String(describing: reparsed?.fieldValue.debugDescription))")
            let referenceRead = Reference.items(serialized).flatMap { Reference.policies(from: $0) }
            check(referenceRead == expectedPolicies, "RateLimit-Policy \(serialized.debugDescription) reads in the reference as \(String(describing: referenceRead)), expected \(String(describing: expectedPolicies))")
        }
    }
}

/// A bare item as the reference reads it.
enum Bare: Equatable {
    case integer(Int64)
    case decimal
    case string(String)
    case token(String)
    /// The decoded bytes, or `nil` when the base64 doesn't decode.
    case byteSequence([UInt8]?)
    case boolean(Bool)
    case date
    case displayString
}

/// An item as the reference reads it: its bare item and its parameters, a key given twice
/// keeping its last value.
struct NaiveItem {
    let bare: Bare
    let parameters: [String: Bare]
}

/// A service limit as the reference reads it, names with their case.
struct NaiveLimit: Equatable, CustomStringConvertible {
    let name: String
    let available: UInt64
    let window: UInt64?
    let partitionKey: [UInt8]?
    let cost: UInt64?

    var description: String { "\(name.debugDescription);a=\(available);w=\(String(describing: window));pk=\(String(describing: partitionKey));c=\(String(describing: cost))" }
}

/// A quota policy as the reference reads it.
struct NaivePolicy: Equatable, CustomStringConvertible {
    let name: String
    let quota: UInt64
    let unit: String
    let window: UInt64?
    let partitionKey: [UInt8]?

    var description: String { "\(name.debugDescription);q=\(quota);qu=\(unit);w=\(String(describing: window));pk=\(String(describing: partitionKey))" }
}

enum Reference {
    // Appendix C's ABNF, the Byte Sequence's alphabet from §4.2.7 step 6. Built once rather than
    // per input; libFuzzer runs one input at a time on one thread, so nothing shares them.
    nonisolated(unsafe) static let integer = try! Regex("-?[0-9]{1,15}")
    nonisolated(unsafe) static let decimal = try! Regex("-?[0-9]{1,12}\\.[0-9]{1,3}")
    nonisolated(unsafe) static let string = try! Regex("\"(?:[ !#-\\[\\]-~]|\\\\[\"\\\\])*\"")
    nonisolated(unsafe) static let token = try! Regex("[A-Za-z*][!#$%&'*+\\-.\\^_`|~0-9A-Za-z:/]*")
    nonisolated(unsafe) static let byteSequence = try! Regex(":[A-Za-z0-9+/=]*:")
    nonisolated(unsafe) static let boolean = try! Regex("\\?[01]")
    nonisolated(unsafe) static let date = try! Regex("@-?[0-9]{1,15}")
    nonisolated(unsafe) static let displayString = try! Regex("%\"(?:[ !#$&-~]|%[0-9a-f]{2})*\"")
    nonisolated(unsafe) static let key = try! Regex("[a-z*][a-z0-9_\\-.*]*")

    /// The List's items, or `nil` when the value is not a List of Items (Inner Lists aren't read)
    /// or a bare item is malformed.
    static func items(_ fieldValue: String) -> [NaiveItem]? {
        guard fieldValue.utf8.allSatisfy({ $0 < 0x80 }) else { return nil }
        var text = Substring(fieldValue)
        while text.first == " " { text.removeFirst() }
        // Only spaces lead; a tab there is where the first bare item fails.
        if text.first == "\t" { return nil }
        while text.last == " " || text.last == "\t" { text.removeLast() }
        if text.isEmpty { return [] }
        var items: [NaiveItem] = []
        for member in split(text, at: ",") {
            var member = member
            while member.first == " " || member.first == "\t" { member.removeFirst() }
            while member.last == " " || member.last == "\t" { member.removeLast() }
            guard !member.isEmpty else { return nil }
            let pieces = split(member, at: ";")
            guard let item = bare(pieces[0]) else { return nil }
            var parameters: [String: Bare] = [:]
            for piece in pieces.dropFirst() {
                var piece = piece
                while piece.first == " " { piece.removeFirst() }
                let name = piece.prefix { $0 != "=" }
                guard (try? key.wholeMatch(in: name)) != nil else { return nil }
                if name.count == piece.count {
                    parameters[String(name)] = .boolean(true)
                } else {
                    guard let value = bare(piece.dropFirst(name.count + 1)) else { return nil }
                    parameters[String(name)] = value
                }
            }
            // Checked once a key given twice keeps its last value: the package hands over only
            // that one, so a replaced Byte Sequence's base64 goes unchecked (see Item+RateLimit).
            guard !parameters.values.contains(.byteSequence(nil)) else { return nil }
            items.append(NaiveItem(bare: item, parameters: parameters))
        }
        return items
    }

    /// `text` split at each `separator` outside a String or Display String.
    static func split(_ text: Substring, at separator: Character) -> [Substring] {
        var parts: [Substring] = []
        var start = text.startIndex
        var index = text.startIndex
        var previous: Character?
        while index < text.endIndex {
            let character = text[index]
            if character == "\"" {
                // A Display String has no escapes; a String has `\"` and `\\`.
                let escapes = previous != "%"
                index = text.index(after: index)
                while index < text.endIndex, text[index] != "\"" {
                    if escapes, text[index] == "\\" { index = text.index(after: index) }
                    if index < text.endIndex { index = text.index(after: index) }
                }
                if index < text.endIndex { index = text.index(after: index) }
                previous = "\""
                continue
            }
            if character == separator {
                parts.append(text[start ..< index])
                start = text.index(after: index)
            }
            previous = character
            index = text.index(after: index)
        }
        parts.append(text[start...])
        return parts
    }

    static func bare(_ text: Substring) -> Bare? {
        if (try? decimal.wholeMatch(in: text)) != nil { return .decimal }
        if (try? integer.wholeMatch(in: text)) != nil { return Int64(text).map(Bare.integer) }
        if (try? string.wholeMatch(in: text)) != nil {
            var value = ""
            var escaped = false
            for character in text.dropFirst().dropLast() {
                if !escaped, character == "\\" { escaped = true; continue }
                escaped = false
                value.append(character)
            }
            return .string(value)
        }
        if (try? token.wholeMatch(in: text)) != nil { return .token(String(text)) }
        if (try? byteSequence.wholeMatch(in: text)) != nil { return .byteSequence(decodeBase64(text.dropFirst().dropLast())) }
        if (try? boolean.wholeMatch(in: text)) != nil { return .boolean(text.last == "1") }
        if (try? date.wholeMatch(in: text)) != nil { return .date }
        if (try? displayString.wholeMatch(in: text)) != nil {
            var bytes: [UInt8] = []
            var remaining = Array(text.utf8.dropFirst(2).dropLast())
            while !remaining.isEmpty {
                if remaining[0] == UInt8(ascii: "%") {
                    bytes.append(UInt8(String(decoding: remaining[1 ... 2], as: UTF8.self), radix: 16)!)
                    remaining.removeFirst(3)
                } else {
                    bytes.append(remaining.removeFirst())
                }
            }
            return String(validating: bytes, as: UTF8.self) == nil ? nil : .displayString
        }
        return nil
    }

    /// Base64 decoded one character at a time: at most two `=`, all at the end, padding
    /// synthesized, and leftover bits dropped.
    static func decodeBase64(_ text: Substring) -> [UInt8]? {
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/")
        let content = text.prefix { $0 != "=" }
        let padding = text.dropFirst(content.count)
        guard padding.count <= 2, padding.allSatisfy({ $0 == "=" }), content.count % 4 != 1 else { return nil }
        var bytes: [UInt8] = []
        var bits = 0
        var bitCount = 0
        for character in content {
            guard let value = alphabet.firstIndex(of: character) else { return nil }
            bits = (bits << 6) | value
            bitCount += 6
            if bitCount >= 8 {
                bitCount -= 8
                bytes.append(UInt8((bits >> bitCount) & 0xFF))
            }
        }
        return bytes
    }

    static func name(_ bare: Bare) -> String? {
        switch bare {
        case .token(let name), .string(let name): name
        default: nil
        }
    }

    static func nonNegative(_ bare: Bare?) -> UInt64? {
        guard case .integer(let value) = bare, value >= 0 else { return nil }
        return UInt64(value)
    }

    /// RateLimit's service limits, or `nil` when one item breaks §3.1, which makes the field
    /// malformed (§7).
    static func serviceLimits(from items: [NaiveItem]) -> [NaiveLimit]? {
        var limits: [NaiveLimit] = []
        for item in items {
            guard let name = name(item.bare), let available = nonNegative(item.parameters["a"]) else { return nil }
            var window: UInt64?
            if let value = item.parameters["w"] {
                guard let seconds = nonNegative(value) else { return nil }
                window = seconds
            }
            var cost: UInt64?
            if let value = item.parameters["c"] {
                guard let units = nonNegative(value) else { return nil }
                cost = units
            }
            var partitionKey: [UInt8]?
            if let value = item.parameters["pk"] {
                guard case .byteSequence(let bytes?) = value else { return nil }
                partitionKey = bytes
            }
            limits.append(NaiveLimit(name: name, available: available, window: window, partitionKey: partitionKey, cost: cost))
        }
        return limits
    }

    /// RateLimit-Policy's policies, each item that breaks §2.1 dropped, or `nil` when a member is
    /// neither a Token nor a String.
    static func policies(from items: [NaiveItem]) -> [NaivePolicy]? {
        var policies: [NaivePolicy] = []
        for item in items {
            guard let name = name(item.bare) else { return nil }
            guard let quota = nonNegative(item.parameters["q"]) else { continue }
            var unit = "requests"
            if let value = item.parameters["qu"] {
                guard case .string(let text) = value else { continue }
                unit = text
            }
            var window: UInt64?
            if let value = item.parameters["w"] {
                guard let seconds = nonNegative(value), seconds > 0 else { continue }
                window = seconds
            }
            var partitionKey: [UInt8]?
            if let value = item.parameters["pk"] {
                guard case .byteSequence(let bytes?) = value else { continue }
                partitionKey = bytes
            }
            policies.append(NaivePolicy(name: name, quota: quota, unit: unit, window: window, partitionKey: partitionKey))
        }
        return policies
    }

    static func seconds(_ duration: Duration?) -> UInt64? {
        duration.map { UInt64($0.components.seconds) }
    }

    static func serviceLimits(of value: RateLimit) -> [NaiveLimit] {
        value.serviceLimits.map {
            NaiveLimit(name: $0.policy.name, available: $0.availableQuota, window: seconds($0.effectiveWindow), partitionKey: $0.partitionKey.map(Array.init), cost: $0.cost)
        }
    }

    static func policies(of value: RateLimitPolicy) -> [NaivePolicy] {
        value.policies.map {
            NaivePolicy(name: $0.identifier.name, quota: $0.quota, unit: $0.quotaUnit.name, window: seconds($0.window), partitionKey: $0.partitionKey.map(Array.init))
        }
    }
}
