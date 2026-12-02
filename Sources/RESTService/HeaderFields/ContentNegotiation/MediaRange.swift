/// A media range (RFC 9110 §12.5.1): a media type, or a group of them written with `*`, and the
/// media type parameters that apply to it, as an `Accept` field lists them.
///
/// RFC 9110 §12.5.1 defines it:
///
/// > `media-range = ( "*/*" / ( type "/" "*" ) / ( type "/" subtype ) ) parameters`
/// >
/// > The asterisk "*" character is used to group media types into ranges, with "*/*" indicating
/// > all media types and "type/*" indicating all subtypes of that type. The media-range can
/// > include media type parameters that are applicable to that range.
///
/// `*/*` is a ``type`` and a ``subtype`` of `*`, and `text/*` a ``subtype`` of `*`. The `q`
/// parameter is the weight of the ``Accept/Preference`` that holds the range, not one of its
/// ``parameters``.
///
/// Equality follows ``MediaType``'s: the type, the subtype and parameter names compare
/// case-insensitively, a `charset` value does too, every other parameter value compares exactly,
/// and parameter order doesn't matter.
public struct MediaRange: Hashable, Sendable {
    /// The top-level type, such as `text`, or `*` for every type, as it was written.
    public let type: String
    /// The subtype, such as `html`, or `*` for every subtype of ``type``, as it was written.
    public let subtype: String
    /// The media type parameters, in the order they were written, no two with the same name and
    /// none named `q`.
    public let parameters: [MediaType.Parameter]

    /// A media range of `type`, `subtype` and `parameters`.
    ///
    /// - Parameters:
    ///   - type: The top-level type, a token (RFC 9110 §5.6.2), or `*`.
    ///   - subtype: The subtype, a token, or `*`.
    ///   - parameters: The parameters, in the order they are sent; none by default.
    /// - Throws: ``MalformedContentNegotiation`` when `type` or `subtype` is not a token, two
    ///   parameters have the same name, compared case-insensitively, or a parameter is named `q`,
    ///   which RFC 9110 §12.5.1 has a recipient read as the weight.
    /// - Complexity: O(*n*) on average, where *n* is the length of `type`, `subtype` and the
    ///   parameters' names in UTF-8.
    public init(type: String, subtype: String, parameters: [MediaType.Parameter] = []) throws(MalformedContentNegotiation) {
        // `*` is a tchar, so the token check admits both wildcard forms. It admits `*/html` too:
        // RFC 9110 §12.5.1's third alternative, `type "/" subtype`, matches it, as `type` is a
        // token. The range names no registered type (RFC 6838 §4.2 starts a type name with a
        // letter or digit), but the grammar allows it, so it is kept rather than refused.
        guard type.utf8.isToken, subtype.utf8.isToken, parameters.hasDistinctNames, !parameters.hasWeight else {
            throw MalformedContentNegotiation()
        }
        self.init(uncheckedType: type, subtype: subtype, parameters: parameters)
    }

    /// A media range whose parts the caller has already checked.
    init(uncheckedType type: String, subtype: String, parameters: [MediaType.Parameter]) {
        self.type = type
        self.subtype = subtype
        self.parameters = parameters
    }

    /// The media range as it is sent: `type/subtype`, then `;name=value` for each parameter in
    /// order, a value quoted when it is not a token.
    var fieldValue: String {
        parameters.reduce("\(type)/\(subtype)") { "\($0);\($1.fieldValue)" }
    }
}

extension MediaRange {
    /// Whether the two ranges have the same type and subtype, compared case-insensitively, and
    /// the same parameters in any order, compared as ``MediaType/Parameter`` compares two.
    ///
    /// - Complexity: O(*n*) on average, where *n* is the length of both ranges in UTF-8.
    public static func == (lhs: Self, rhs: Self) -> Bool {
        // Keyed by name, which is distinct within a range, so the parameters compare in one pass
        // rather than each one searched for on the other side.
        lhs.type.asciiLowercased == rhs.type.asciiLowercased
            && lhs.subtype.asciiLowercased == rhs.subtype.asciiLowercased
            && lhs.parameters.byName == rhs.parameters.byName
    }

    /// Hashes the range so that ranges equal under `==` hash alike: the type and subtype
    /// lowercased, and the parameters by name, in any order.
    ///
    /// - Complexity: O(*n*), where *n* is the length of the range in UTF-8.
    public func hash(into hasher: inout Hasher) {
        hasher.combine(type.asciiLowercased)
        hasher.combine(subtype.asciiLowercased)
        // A dictionary's hash ignores its order, as its equality does.
        hasher.combine(parameters.byName)
    }
}

extension [MediaType.Parameter] {
    /// The parameters keyed by their names lowercased.
    fileprivate var byName: [String: MediaType.Parameter] {
        // Every initializer refuses a repeated name, so no key repeats; uniquingKeysWith only
        // spares the initializer a trap.
        Dictionary(map { ($0.name.asciiLowercased, $0) }, uniquingKeysWith: { first, _ in first })
    }
}

extension [MediaType.Parameter] {
    /// Whether a parameter is named `q`, in either case: the name RFC 9110 §12.4.2 gives the
    /// weight.
    fileprivate var hasWeight: Bool {
        contains { $0.name.asciiLowercased == "q" }
    }
}
