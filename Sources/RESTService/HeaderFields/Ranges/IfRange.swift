import Foundation
import HTTPTypes

/// The value of an `If-Range` request header field (RFC 9110 §13.1.5): a validator that makes a
/// `Range` request conditional, so a server sends the ranges if the representation is still the
/// one it names, and the whole representation otherwise.
///
/// RFC 9110 §13.1.5 defines it:
///
/// > `If-Range = entity-tag / HTTP-date`
///
/// It resumes a transfer: send the ranges still missing with the validator of the part already
/// held, and a 206 Partial Content holds those ranges, while a 200 holds the whole of a
/// representation that has changed since:
///
/// ```swift
/// let work = client.get(url) {
///     var request = $0
///     request.headerFields.setValue(try RangesSpecifier(unit: .bytes, rangeSet: [.intRange(firstPosition: received, lastPosition: nil)]))
///     request.headerFields.setValue(try IfRange(entityTag: entityTag))
///     return request
/// }
/// ```
///
/// RFC 9110 §13.1.5 has a client send the field only beside a `Range` field, never with a weak
/// entity tag, and with a date only when it has no entity tag for the representation and the date
/// is a strong validator (§8.8.2.2). So a value can't hold a weak tag: making or parsing one
/// throws. Whether a date is strong is the server's to know, so sending one is the caller's call.
/// The server compares an entity tag with the strong comparison and a date by exact match.
///
/// Read from a field whose bytes aren't all UTF-8, an entity tag holds its opaque tag as
/// ISO-8859-1 text and keeps the bytes it was read from, as ``EntityTag`` describes, so equality
/// compares those bytes and `HTTPFields.setValue(_:)` sends them.
public struct IfRange: HTTPFieldValue {
    /// The validator a value holds.
    public enum Validator: Hashable, Sendable {
        /// A strong entity tag, which the server compares with the strong comparison
        /// (``EntityTag/strongly(matches:)``).
        case entityTag(EntityTag)
        /// A modification date, a whole second from 1900-01-01 00:00:00 UTC through 9999-12-31
        /// 23:59:59 UTC, which the server compares with its `Last-Modified` date by exact match.
        case httpDate(Date)
    }

    /// The validator the representation must still have for the ranges to be sent.
    public let validator: Validator

    /// A value of `entityTag`.
    ///
    /// - Parameter entityTag: A strong entity tag, such as one read from a response's `ETag`.
    /// - Throws: ``MalformedRangeRequestField`` when `entityTag` is weak, which RFC 9110 §13.1.5
    ///   has a client never send.
    /// - Complexity: O(1).
    public init(entityTag: EntityTag) throws(MalformedRangeRequestField) {
        // "A client MUST NOT generate an If-Range header field containing an entity tag that is
        // marked as weak." (RFC 9110 §13.1.5)
        guard !entityTag.isWeak else { throw MalformedRangeRequestField() }
        validator = .entityTag(entityTag)
    }

    /// A value of `date`, to the second.
    ///
    /// An HTTP-date names a whole second, and RFC 5322 §3.3 (through RFC 9110 §5.6.7) has a sender
    /// write "any numeric year 1900 or later", so `date`'s fraction of a second is dropped, a date
    /// before 1900 becomes 1900-01-01 00:00:00 UTC, and a date after 9999 becomes 9999-12-31
    /// 23:59:59 UTC. That makes the validator's date the instant the field sends and parses back
    /// to.
    ///
    /// - Parameter date: The representation's modification date, such as a response's
    ///   ``LastModified`` date, which RFC 9110 §13.1.5 has a client send only when it has no entity
    ///   tag and the date is a strong validator.
    /// - Complexity: O(1).
    public init(date: Date) {
        validator = .httpDate(date.httpDatePrecision)
    }

    /// A value of `validator`, which the caller has already checked: a strong tag, or a date
    /// an HTTP-date can carry.
    init(uncheckedValidator validator: Validator) {
        self.validator = validator
    }
}

extension IfRange {
    /// Parses an `If-Range` field value, `entity-tag / HTTP-date` (RFC 9110 §13.1.5).
    ///
    /// A value whose first byte, after spaces and tabs, is a double quote, or whose first two are
    /// `W/`, is an entity tag, as §13.1.5 tells the two apart by "examining the first three
    /// characters for a DQUOTE"; it is read as ``EntityTag/init(_:context:)`` reads one. Any other
    /// value is an HTTP-date, read in any of its three forms as ``IfModifiedSince/init(_:context:)``
    /// reads one.
    ///
    /// The field takes a single validator, so an `If-Range` field on more than one line, which
    /// `HTTPFields.value(_:context:)` hands in joined with a comma, throws.
    ///
    /// - Parameters:
    ///   - fieldValue: The field's value.
    ///   - context: When the message arrived. Only an RFC 850 date reads it, for its century.
    /// - Throws: ``MalformedRangeRequestField`` when `fieldValue` is neither one entity tag nor
    ///   one HTTP-date, or is a weak entity tag, which RFC 9110 §13.1.5 has a client never send.
    /// - Complexity: O(*n*), where *n* is the length of `fieldValue` in UTF-8.
    public init(_ fieldValue: String, context: Date) throws(MalformedRangeRequestField) {
        // If-Range = entity-tag / HTTP-date (RFC 9110 §13.1.5). An entity-tag starts with DQUOTE
        // or `W/`, and an HTTP-date with a day name, which is letters only, so `W/` tells a weak
        // tag from `Wed` and the first byte settles the rest: one parser reads the value.
        let value = fieldValue.utf8.drop { $0 == 0x20 || $0 == 0x09 }
        if value.first == UInt8(ascii: "\"") || value.starts(with: "W/".utf8) {
            let entityTag: EntityTag
            do {
                entityTag = try EntityTag(fieldValue)
            } catch {
                throw MalformedRangeRequestField()
            }
            try self.init(entityTag: entityTag)
        } else {
            let date: Date
            do {
                date = try Date(httpDate: fieldValue, receivedAt: context)
            } catch {
                throw MalformedRangeRequestField()
            }
            self.init(uncheckedValidator: .httpDate(date))
        }
    }

    /// The value as it is sent: the entity tag in double quotes, or the date as an IMF-fixdate,
    /// the form RFC 9110 §5.6.7 has a sender generate.
    ///
    /// - Complexity: O(*n*), where *n* is the length of the entity tag's opaque tag.
    public var fieldValue: String {
        switch validator {
        case let .entityTag(entityTag): entityTag.fieldValue
        case let .httpDate(date): date.imfFixdate
        }
    }

    /// `If-Range`.
    public static var fieldName: HTTPField.Name { .ifRange }
}

// The entity tag records whether it was read as ISO-8859-1, as in `IfMatch`, so an `If-Range` a
// caller makes of a tag read from an `ETag` field sends the bytes the tag came as.
extension IfRange: ISOLatin1FieldValue {
    /// Parses an `If-Range` field value given as ISO-8859-1 text, read from bytes that aren't all
    /// UTF-8, as ``init(_:context:)`` does, and records that it was.
    ///
    /// - Parameters:
    ///   - fieldValue: The field's value, each byte as the character of the same number.
    ///   - context: When the message arrived, which an RFC 850 date reads for its century.
    /// - Throws: ``MalformedRangeRequestField`` when `fieldValue` is not a value of the field.
    public init(isoLatin1FieldValue fieldValue: String, context: Date) throws(MalformedRangeRequestField) {
        let value = try IfRange(fieldValue, context: context)
        guard case var .entityTag(entityTag) = value.validator else {
            self = value
            return
        }
        entityTag.isISOLatin1 = true
        self.init(uncheckedValidator: .entityTag(entityTag))
    }

    /// The value's serialized text as ISO-8859-1 bytes, each entity tag read as ISO-8859-1 sent
    /// as the bytes it came as, or `nil` when no tag was read that way.
    ///
    /// - Complexity: O(*n*), where *n* is the length of ``fieldValue``.
    public var isoLatin1FieldValueBytes: [UInt8]? {
        guard case let .entityTag(entityTag) = validator, entityTag.isISOLatin1 else { return nil }
        // A tag held here is strong, so it is sent without `W/`.
        return Array("\"".utf8) + entityTag.opaqueTagBytes + Array("\"".utf8)
    }
}
