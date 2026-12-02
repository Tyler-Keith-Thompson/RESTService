// Age against a model. Each input is one of three kinds of field value: pieces of the grammar
// strung together (digits, runs long enough to pass 2^31 and UInt64, signs, a decimal point,
// letters, commas, spaces, tabs, controls and non-ASCII characters), a list built from a model
// whose first member is delta-seconds, leading zeros allowed, with empty members before it, any
// optional whitespace and any members after it, or such a list with one to three bytes inserted,
// replaced or removed, mostly bytes the grammar gives meaning to.
//
// For any value: `Age` parses it exactly when a naive reference reading RFC 9111 §5.1 accepts it
// (split at every comma, empty and whitespace-only members before the first skipped as RFC 9110
// §5.6.1.2 has a recipient skip them, the first member's spaces and tabs trimmed, and that member
// ASCII digits alone), to the reference's number: the digits as the standard library's UInt64
// reads them, capped at 2^31 (RFC 9111 §1.2.2), or 2^31 when that is nil. A parsed value serializes
// as its number in decimal and parses back to itself; a copy taken before that is still equal. For
// a built list, it parses to its model's first member. Nothing may trap.

import FuzzSupport
import RESTService

@main
enum FuzzAge {
    static func main() {
        runFuzzer(fuzz)
    }

    static let pieces = [
        "0", "1", "9", "00", "60", "2147483647", "2147483648", "2147483649", "18446744073709551615", "18446744073709551616", "-", "+",
        ".", "e", "x", "abc", ",", ", ", " ,", " ", "\t", "\n", "\r", "\u{00}", "é", "١", "",
    ]
    // Space, tab, `,`, digits 0, 1 and 9, `-`, `.`, `a`, NUL, LF and a UTF-8 lead byte.
    static let grammarBytes: [UInt8] = [0x20, 0x09, 0x2C, 0x30, 0x31, 0x39, 0x2D, 0x2E, 0x61, 0x00, 0x0A, 0xC3]
    static let maximum: UInt64 = 2_147_483_648

    static func fuzz(_ input: inout FuzzInput) {
        switch input.int(below: 3) {
        case 0:
            let fieldValue = (0 ..< input.int(in: 0 ... 12)).map { _ in pieces[input.int(below: pieces.count)] }.joined()
            checkAnyValue(fieldValue)
        case 1:
            let (fieldValue, expected) = builtList(&input)
            let actual = checkAnyValue(fieldValue)
            check(actual?.seconds == expected, "\(fieldValue.debugDescription) parsed as \(String(describing: actual)), expected \(expected)")
        default:
            var bytes = Array(builtList(&input).fieldValue.utf8)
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

    /// Checks the properties every value has, and returns what it parsed as.
    @discardableResult
    static func checkAnyValue(_ fieldValue: String) -> Age? {
        let actual = try? Age(fieldValue)
        let expected = reference(fieldValue)
        check(actual?.seconds == expected, "\(fieldValue.debugDescription) parsed as \(String(describing: actual)), the reference reads \(String(describing: expected))")
        guard let actual else { return nil }
        let copy = actual
        let serialized = actual.fieldValue
        check(serialized == String(actual.seconds), "\(actual) serialized as \(serialized.debugDescription)")
        let reparsed = try? Age(serialized)
        check(reparsed == actual, "\(fieldValue.debugDescription) parsed as \(actual), whose \(serialized.debugDescription) parsed as \(String(describing: reparsed))")
        check(copy == actual && Age(seconds: actual.seconds) == actual, "\(actual) changed after serializing, or doesn't equal its own seconds")
        return actual
    }

    /// RFC 9111 §5.1 read plainly: the first non-empty member, trimmed, must be digits alone.
    static func reference(_ fieldValue: String) -> UInt64? {
        // Scalars rather than Characters, so a comma followed by a combining mark is still a comma.
        let members = fieldValue.unicodeScalars.split(separator: ",", omittingEmptySubsequences: false).map { member in
            String(String.UnicodeScalarView(member.drop { $0 == " " || $0 == "\t" }.reversed().drop { $0 == " " || $0 == "\t" }.reversed()))
        }
        guard let first = members.first(where: { !$0.isEmpty }) else { return nil }
        guard first.unicodeScalars.allSatisfy({ ("0" ... "9").contains($0) }) else { return nil }
        return min(UInt64(first) ?? .max, maximum)
    }

    /// A list whose first member is delta-seconds, spelled as the input picks, and the number it
    /// reads as.
    static func builtList(_ input: inout FuzzInput) -> (fieldValue: String, expected: UInt64) {
        let whitespace = [" ", "\t", "  ", " \t"]
        func ows(_ input: inout FuzzInput) -> String {
            input.int(below: 2) == 0 ? "" : whitespace[input.int(below: whitespace.count)]
        }
        let digits = (0 ..< input.int(in: 1 ... 22)).map { _ in String(input.int(below: 10)) }.joined()
        let zeros = String(repeating: "0", count: input.int(below: 3))
        let empties = (0 ..< input.int(below: 3)).map { _ in ows(&input) + "," }.joined()
        let rest = (0 ..< input.int(below: 3)).map { _ in "," + ows(&input) + pieces[input.int(below: pieces.count)] }.joined()
        let fieldValue = empties + ows(&input) + zeros + digits + ows(&input) + rest
        return (fieldValue, min(UInt64(digits) ?? .max, maximum))
    }
}
