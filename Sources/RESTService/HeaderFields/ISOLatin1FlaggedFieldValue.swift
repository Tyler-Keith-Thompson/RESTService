import HTTPErrors
import HTTPTypes

// RFC 9110 §5.5: "A recipient SHOULD treat other allowed octets in field content (i.e.,
// obs-text) as opaque data." HTTPErrors' `ISOLatin1FieldValue` is how a field type whose grammar
// carries obs-text (a quoted-string, a comment, an entity tag) gets a field whose bytes aren't
// UTF-8 as ISO-8859-1 text, and sends it back as those bytes. Every grammar here treats all bytes
// from 0x80 up alike, so the parsers read that text unchanged.
//
// HTTPErrors keeps its own helper protocol internal, so this one repeats its few lines; each
// conformer still writes the two public witnesses `ISOLatin1FieldValue` requires, as a protocol
// extension here can't be public. A value is flagged only by `init(isoLatin1FieldValue:context:)`,
// never by an initializer a caller reaches.
/// A field value that is read as ISO-8859-1 or not as a whole, and records which.
protocol ISOLatin1FlaggedFieldValue: ISOLatin1FieldValue {
    /// Whether the value was read from a field whose bytes aren't UTF-8, so its text is
    /// ISO-8859-1: part of equality, since those bytes differ from the same text's UTF-8.
    var isISOLatin1: Bool { get set }
}

extension ISOLatin1FlaggedFieldValue {
    /// Parses `fieldValue` as `init(_:context:)` does, and flags the value as read from
    /// ISO-8859-1 text.
    ///
    /// - Throws: The type's `Failure` when `fieldValue` is not a value of the field.
    init(flaggingISOLatin1FieldValue fieldValue: String, context: Context) throws(Failure) {
        self = try Self(fieldValue, context: context)
        isISOLatin1 = true
    }

    /// The serialized text's ISO-8859-1 bytes for a flagged value, and `nil` for any other.
    var flaggedISOLatin1FieldValueBytes: [UInt8]? {
        isISOLatin1 ? fieldValue.isoLatin1Bytes : nil
    }
}

extension String {
    /// The text's bytes as ISO-8859-1: each scalar up to U+00FF as the byte of the same number.
    ///
    /// Text parsed from ISO-8859-1 holds no other scalar, as each piece of it is either a byte
    /// of the field or ASCII the serializer adds; any other scalar is sent as its UTF-8, rather
    /// than trapping on a value that can't arise.
    ///
    /// - Complexity: O(*n*) in the length of the text.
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
