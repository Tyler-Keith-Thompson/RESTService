import HTTPTypes
import RESTService

/// `text` as bytes a field may come as: each scalar from U+0080 through U+00FF as the one byte
/// of the same number, so the bytes aren't UTF-8 when it holds one, and every other scalar as its
/// UTF-8.
public func isoLatin1Spelling(_ text: String) -> [UInt8] {
    text.unicodeScalars.flatMap { scalar in
        (0x80 ... 0xFF).contains(scalar.value) ? [UInt8(scalar.value)] : Array(String(scalar).utf8)
    }
}

/// Checks reading `bytes` as a `Value` field through `HTTPFields`, and sending it back with
/// `setValue`, against a model of RFC 9110 §5.5's opaque obs-text: a field whose bytes are UTF-8
/// reads as `Value(_:context:)` reads that text, and any other as it reads the bytes as
/// ISO-8859-1 text (each byte the character of the same number), to the same text but unequal,
/// as the two came as different bytes. `setValue` sends a value read as UTF-8 as its field
/// value's UTF-8, and one read as ISO-8859-1 as its field value's ISO-8859-1 bytes, which read
/// back to the same value. Nothing may trap.
public func checkFieldBytes<Value: HTTPFieldValue>(_ type: Value.Type, _ bytes: [UInt8], context: Value.Context) {
    let name = Value.fieldName
    let fields = HTTPFields([HTTPField(name: name, value: bytes)])
    // The bytes the field holds, after HTTPField replaced controls and dropped whitespace at the
    // ends.
    let held: [UInt8] = fields[fields: name].first?.withUnsafeBytesOfValue { Array($0) } ?? []
    let isUTF8 = String(validating: held, as: UTF8.self) != nil
    let text = isUTF8 ? String(decoding: held, as: UTF8.self) : isoLatin1Text(held)
    let expected = try? Value(text, context: context)
    let actual = (try? fields.value(Value.self, context: context)) ?? nil
    check((actual == nil) == (expected == nil), "\(name) from \(held) read as \(String(describing: actual)), its text \(text.debugDescription) as \(String(describing: expected))")
    guard let actual, let expected else { return }
    check(actual.fieldValue == expected.fieldValue, "\(name) from \(held) sends \(actual.fieldValue.debugDescription), its text \(expected.fieldValue.debugDescription)")
    check((actual == expected) == isUTF8, "\(name) from \(held), UTF-8 \(isUTF8), equal to its text's value: \(actual == expected)")

    var sent = HTTPFields()
    sent.setValue(actual)
    let sentBytes: [[UInt8]] = sent[fields: name].map { $0.withUnsafeBytesOfValue { Array($0) } }
    let expectedBytes: [UInt8] = isUTF8 ? Array(actual.fieldValue.utf8) : isoLatin1Bytes(actual.fieldValue)
    check(sentBytes == [expectedBytes], "\(name) from \(held) sent as \(sentBytes), expected \(expectedBytes)")
    let reread = (try? sent.value(Value.self, context: context)) ?? nil
    if String(validating: expectedBytes, as: UTF8.self) == nil {
        check(reread == actual, "\(name) sent as \(expectedBytes) read back as \(String(describing: reread)), not \(actual)")
    } else {
        // A value read as ISO-8859-1 whose serialization dropped every byte that wasn't UTF-8
        // reads back as UTF-8: the same bytes, read as the text they spell.
        check(reread?.fieldValue == String(decoding: expectedBytes, as: UTF8.self), "\(name) sent as \(expectedBytes) read back as \(String(describing: reread))")
    }
}

/// `bytes` as ISO-8859-1 text: each byte the character of the same number.
func isoLatin1Text(_ bytes: [UInt8]) -> String {
    String(String.UnicodeScalarView(bytes.map { Unicode.Scalar($0) }))
}

/// `text`'s ISO-8859-1 bytes, each scalar up to U+00FF as one byte and any other as its UTF-8.
func isoLatin1Bytes(_ text: String) -> [UInt8] {
    text.unicodeScalars.flatMap { scalar in
        scalar.value <= 0xFF ? [UInt8(scalar.value)] : Array(String(scalar).utf8)
    }
}
