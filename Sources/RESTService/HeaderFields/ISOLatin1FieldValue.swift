import HTTPTypes

// RFC 9110 §5.5: "A recipient SHOULD treat other allowed octets in field content (i.e.,
// obs-text) as opaque data." A `String` holds only UTF-8, so a field value holding a byte that
// isn't part of UTF-8 can't reach `init(_:context:)` as it came: `HTTPField.value` reads each such
// byte as U+FFFD. A field type whose grammar carries obs-text (a quoted-string, a comment, an
// entity tag) conforms to this protocol instead, and `HTTPFields.value(_:context:)` hands it such a
// value read as ISO-8859-1, each byte the scalar of the same number, the charset §5.5 says HTTP
// once allowed. Every grammar here treats all bytes from 0x80 up alike, so the parsers read that
// text unchanged, and the scalars U+0080 through U+00FF in the parsed text are the bytes that
// came. `setValue(_:)` sends them back as those bytes.
//
// The protocol is internal so `HTTPFieldValue` stays as it is for conformers outside the package;
// `HTTPFields` finds it with a dynamic cast. A value is flagged only by
// `init(isoLatin1FieldValue:context:)`, never by an initializer a caller reaches.
/// A field value whose text can hold obs-text, read as ISO-8859-1 when the field's bytes aren't
/// UTF-8.
protocol ISOLatin1FieldValue: HTTPFieldValue {
    /// Parses a field value whose bytes aren't UTF-8, given as ISO-8859-1 text: each byte as the
    /// scalar of the same number.
    init(isoLatin1FieldValue fieldValue: String, context: Context) throws(Failure)

    /// The bytes `setValue(_:)` sends, or `nil` when the value holds no text read as ISO-8859-1,
    /// so ``HTTPFieldValue/fieldValue``'s UTF-8 is sent.
    var isoLatin1FieldValueBytes: [UInt8]? { get }
}

/// A field value that is read as ISO-8859-1 or not as a whole, and records which.
protocol ISOLatin1FlaggedFieldValue: ISOLatin1FieldValue {
    /// Whether the value was read from a field whose bytes aren't UTF-8, so its text is
    /// ISO-8859-1: part of equality, since those bytes differ from the same text's UTF-8.
    var isISOLatin1: Bool { get set }
}

extension ISOLatin1FlaggedFieldValue {
    init(isoLatin1FieldValue fieldValue: String, context: Context) throws(Failure) {
        self = try Self(fieldValue, context: context)
        isISOLatin1 = true
    }

    var isoLatin1FieldValueBytes: [UInt8]? {
        isISOLatin1 ? fieldValue.isoLatin1Bytes : nil
    }
}

extension String {
    /// The text's bytes as ISO-8859-1: each scalar up to U+00FF as the byte of the same number.
    ///
    /// Text parsed from ISO-8859-1 holds no other scalar, as each piece of it is either a byte
    /// of the field or ASCII the serializer adds; any other scalar is sent as its UTF-8, rather
    /// than trapping on a value that can't arise.
    var isoLatin1Bytes: [UInt8] {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(unicodeScalars.count)
        for scalar in unicodeScalars {
            if scalar.value <= 0xFF {
                bytes.append(UInt8(scalar.value))
            } else {
                bytes.append(contentsOf: String(scalar).utf8)
            }
        }
        return bytes
    }
}

extension HTTPField {
    /// Whether the field's value bytes are UTF-8, so `value` holds them all.
    ///
    /// - Complexity: O(*n*) in the length of the value.
    var isUTF8: Bool {
        withUnsafeBytesOfValue { bytes in
            // ASCII first, the common case, which needs no decoding.
            bytes.allSatisfy { $0 < 0x80 }
                || !transcode(bytes.makeIterator(), from: UTF8.self, to: UTF32.self, stoppingOnError: true, into: { _ in })
        }
    }
}

extension [HTTPField] {
    /// The fields' values joined with `separator`, each byte read as the ISO-8859-1 scalar of the
    /// same number.
    ///
    /// - Complexity: O(*n*) in the total length of the values.
    func isoLatin1Value(separator: String) -> String {
        var scalars = String.UnicodeScalarView()
        for (index, field) in enumerated() {
            if index > 0 { scalars.append(contentsOf: separator.unicodeScalars) }
            field.withUnsafeBytesOfValue { bytes in
                scalars.append(contentsOf: bytes.lazy.map { Unicode.Scalar($0) })
            }
        }
        return String(scalars)
    }
}
