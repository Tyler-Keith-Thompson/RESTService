import Foundation
internal import RawStructuredFieldValues

// Structured Fields (RFC 9651) are read and written by Apple's swift-http-structured-headers, its
// RawStructuredFieldValues layer. Its Codable layer, StructuredFieldValues, was rejected: it decodes
// the whole field or throws, and RateLimit-Policy must drop a single malformed item and keep the
// rest (draft-ietf-httpapi-ratelimit-headers-12 §2.1). A parser of our own, with swift-parsing,
// was rejected too: Apple's package already implements RFC 9651's parsing algorithms (§4.2),
// which take precedence over its ABNF (Appendix C).

extension [Item] {
    /// The items of `fieldValue`, a List whose members are Tokens or Strings, as both RateLimit
    /// fields are (draft-ietf-httpapi-ratelimit-headers-12 §2 and §3).
    ///
    /// - Throws: ``MalformedRateLimit`` when `fieldValue` is not a List (RFC 9651 §4.2), a
    ///   parameter holds a Byte Sequence whose base64 doesn't decode, or a member is an Inner List
    ///   or an Item of another type.
    init(rateLimitList fieldValue: String) throws(MalformedRateLimit) {
        let members: [ItemOrInnerList]
        do {
            var parser = StructuredFieldValueParser([UInt8](fieldValue.utf8))
            members = try parser.parseListFieldValue()
        } catch {
            throw MalformedRateLimit()
        }
        self = try members.map { member throws(MalformedRateLimit) in
            guard case .item(let item) = member, item.policyIdentifier != nil,
                  item.byteSequencesDecode else { throw MalformedRateLimit() }
            return item
        }
    }

    /// The List as it is sent: each member, then `, `, the form RFC 9651 §4.1.1 serializes.
    var listFieldValue: String {
        // Every item is built by `init(policyIdentifier:parameters:)` from a checked value: a
        // Token or a String of printable ASCII, Integers within RFC 9651 §3.3.1's range and Byte
        // Sequences from `base64EncodedString()`, under lowercase keys. Those are the only
        // things the serializer refuses (RFC 9651 §4.1), so the `try!` can't fire, and a crash
        // here is a broken invariant of this module rather than an input a caller could handle.
        var serializer = StructuredFieldValueSerializer()
        let bytes = try! serializer.writeListFieldValue(map { .item($0) })
        return String(decoding: bytes, as: UTF8.self)
    }
}

extension Item {
    /// An item naming `policyIdentifier`, as a Token when it is one and a String otherwise, with
    /// `parameters` in order, those without a value left out.
    init(policyIdentifier: QuotaPolicy.Identifier, parameters: KeyValuePairs<String, RFC9651BareItem?>) {
        let name = policyIdentifier.name
        var map = OrderedMap<String, RFC9651BareItem>()
        for (key, value) in parameters {
            if let value { map[key] = value }
        }
        self.init(bareItem: name.structuredHeadersIsValidToken ? .token(name) : .string(name), parameters: map)
    }

    /// The policy the item identifies: its Token or String; `nil` for another type.
    var policyIdentifier: QuotaPolicy.Identifier? {
        switch rfc9651BareItem {
        case .token(let name), .string(let name):
            // Tokens and Strings hold printable ASCII alone (RFC 9651 §3.3.3, §3.3.4).
            QuotaPolicy.Identifier(uncheckedName: name)
        default:
            nil
        }
    }

    // The package checks a Byte Sequence's characters and leaves the base64 undecoded, but RFC
    // 9651 §4.2.7 fails the parse "If base64 decoding fails", and §4.2 then ignores "the entire
    // field value". So an unknown parameter's Byte Sequence is decoded too, and discarded. One a
    // later value of the same key replaced (§4.2.3.2) is gone before this runs, so its base64
    // isn't checked, where RFC 9651 would fail the field; catching it would mean scanning the
    // field's text again by hand, for a value a server has no reason to send.
    /// Whether every Byte Sequence among the item's parameters decodes.
    var byteSequencesDecode: Bool {
        rfc9651Parameters.allSatisfy { _, value in
            guard case .undecodedByteSequence = value else { return true }
            return value.byteSequence != nil
        }
    }

    /// The value of the parameter `key`, or `nil` when the item has none.
    ///
    /// A key given twice reads as its last value, as RFC 9651 §4.2.3.2 has a parser keep.
    subscript(parameter key: String) -> RFC9651BareItem? {
        rfc9651Parameters[key]
    }
}

extension RFC9651BareItem {
    /// The value when it is a non-negative Integer, the type of `q`, `a`, `w` and `c`; otherwise
    /// `nil`.
    var nonNegativeInteger: UInt64? {
        guard case .integer(let value) = self, value >= 0 else { return nil }
        return UInt64(value)
    }

    /// The bytes when the value is a Byte Sequence that decodes, the type of `pk`; otherwise `nil`.
    ///
    /// RFC 9651 §4.2.7 has the base64 decoded "synthesizing padding if necessary", and its parser
    /// "SHOULD NOT fail when "=" padding is not present", nor "when non-zero pad bits are
    /// present". So padding may be missing, and only `=` at the end, at most two, is padding.
    var byteSequence: Data? {
        guard case .undecodedByteSequence(let base64) = self else { return nil }
        let content = base64.utf8.prefix { $0 != UInt8(ascii: "=") }
        let padded = base64.utf8.dropFirst(content.count)
        guard padded.count <= 2, padded.allSatisfy({ $0 == UInt8(ascii: "=") }), content.count % 4 != 1 else { return nil }
        let padding = String(repeating: "=", count: (4 - content.count % 4) % 4)
        return Data(base64Encoded: String(decoding: content, as: UTF8.self) + padding)
    }

    /// The Integer `value`, which the caller has checked is within RFC 9651 §3.3.1's range.
    init(checkedInteger value: UInt64) {
        self = .integer(Int64(value))
    }

    /// The Byte Sequence of `bytes`.
    init(byteSequence bytes: Data) {
        self = .undecodedByteSequence(bytes.base64EncodedString())
    }
}

extension UInt64 {
    /// The largest Integer a Structured Field holds, 999,999,999,999,999 (RFC 9651 §3.3.1).
    static let maximumStructuredFieldInteger: UInt64 = 999_999_999_999_999
}

extension Duration {
    /// The duration as a whole number of seconds a Structured Fields Integer holds, or `nil` when
    /// it is negative, has a fraction of a second, or is past 999,999,999,999,999 seconds.
    var structuredFieldSeconds: UInt64? {
        let (seconds, attoseconds) = components
        guard attoseconds == 0, seconds >= 0, UInt64(seconds) <= .maximumStructuredFieldInteger else { return nil }
        return UInt64(seconds)
    }
}
