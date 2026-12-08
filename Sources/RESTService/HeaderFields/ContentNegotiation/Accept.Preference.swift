internal import Parsing

extension Accept {
    /// One element of an `Accept` field (RFC 9110 §12.5.1): a media range and its weight,
    /// `media-range [ weight ]`.
    public struct Preference: Hashable, Sendable {
        /// The media types the preference is for.
        public let mediaRange: MediaRange
        /// How much the media range is preferred: 1000 thousandths when the element has no `q`
        /// (RFC 9110 §12.4.2), and 0 when the media range is not acceptable.
        public let quality: QualityValue

        /// A preference for `mediaRange` weighted `quality`.
        ///
        /// - Parameters:
        ///   - mediaRange: The media types the preference is for.
        ///   - quality: The weight. A weight of 1000 thousandths is sent with no `q`, which
        ///     RFC 9110 §12.4.2 reads as 1.
        public init(mediaRange: MediaRange, quality: QualityValue) {
            self.mediaRange = mediaRange
            self.quality = quality
        }

        /// The element as it is sent: the media range, then `;q=` and the weight unless it is 1,
        /// so the `q` comes after every media type parameter, as RFC 9110 §12.5.1 has a sender put
        /// it.
        var fieldValue: String {
            mediaRange.fieldValue + quality.weightSuffix
        }
    }
}

extension Accept.Preference {
    /// Reads `media-range [ weight ]` (RFC 9110 §12.5.1), the weight read from a parameter named
    /// `q`, in either case, wherever it sits among the media type parameters.
    ///
    /// It fails when the media range gives a parameter name twice, compared case-insensitively,
    /// or has more than one `q`.
    static func parser() -> some Parser<Substring.UTF8View, Accept.Preference> {
        // media-range = ( "*/*" / ( type "/" "*" ) / ( type "/" subtype ) ) parameters, and
        // Accept = #( media-range [ weight ] ) (RFC 9110 §12.5.1). `*` is a tchar, so one
        // `type "/" subtype` of tokens reads all three alternatives. parameters = *( OWS ";" OWS
        // [ parameter ] ) (§5.6.6), and weight = OWS ";" OWS "q=" qvalue (§12.4.2) has the same
        // start, so both are read in one loop that tells them apart by the parameter's name.
        Parse { (type: String, subtype: String, items: [ParameterOrWeight?]) in
            (type, subtype, items.compactMap(\.self))
        } with: {
            Token()
            "/".utf8
            Token()
            ParametersAndWeights()
        }
        .compactMap { (type: String, subtype: String, items: [ParameterOrWeight]) in
            Accept.Preference(type: type, subtype: subtype, items: items)
        }
    }

    /// The preference of a media range of `type` and `subtype` with `items` as its parameters
    /// and weight, or `nil` when they give a parameter name twice or more than one weight.
    private init?(type: String, subtype: String, items: [ParameterOrWeight]) {
        var parameters: [MediaType.Parameter] = []
        var weights: [QualityValue] = []
        for item in items {
            switch item {
            case .parameter(let parameter): parameters.append(parameter)
            case .weight(let weight): weights.append(weight)
            }
        }
        // RFC 6838 §4.3 makes a parameter given more than once an error. A second `q` is refused
        // for the same reason: RFC 9110 §12.5.1 has a recipient read any `q` as the weight, and
        // with two there is no telling which one the sender meant.
        guard parameters.hasDistinctNames, weights.count <= 1 else { return nil }
        self.init(
            mediaRange: MediaRange(uncheckedType: type, subtype: subtype, parameters: parameters),
            quality: weights.first ?? .one
        )
    }
}

/// Reads a media range's parameters and weight, `*( OWS ";" OWS [ parameter ] )` (RFC 9110
/// §5.6.6), each parameter named `q` read as the weight.
private struct ParametersAndWeights: Parser {
    // Each item starts with OWS and `;`, so this looks past the OWS for the `;` and stops when
    // there is none, rather than a `Many` that ends when an item fails: that would throw and
    // catch a parsing error after every media range, which on Linux costs microseconds a byte
    // test doesn't. For the same reason a parameter is read only when a token character, which
    // every parameter name starts with, follows the `;`. One that doesn't start a parameter, or
    // starts one that fails, fails the element either way: no rule that may follow a media range
    // continues with a token character.
    func parse(_ input: inout Substring.UTF8View) throws -> [ParameterOrWeight?] {
        var items: [ParameterOrWeight?] = []
        while true {
            var rest = input
            try OptionalWhitespace().parse(&rest)
            guard rest.first == UInt8(ascii: ";") else { return items }
            input = rest
            try ";".utf8.parse(&input)
            try OptionalWhitespace().parse(&input)
            if let byte = input.first, byte.isTokenCharacter {
                items.append(try ParameterOrWeight.parser().parse(&input))
            } else {
                items.append(nil)
            }
        }
    }
}

/// A media range's parameter, or its weight: what follows a `;` in an `Accept` element.
private enum ParameterOrWeight {
    case parameter(MediaType.Parameter)
    case weight(QualityValue)

    /// Reads `parameter-name "=" parameter-value` (RFC 9110 §5.6.6), or `"q=" qvalue` (§12.4.2)
    /// when the name is `q` in either case.
    static func parser() -> some Parser<Substring.UTF8View, ParameterOrWeight> {
        // RFC 9110 §12.5.1: "Recipients SHOULD process any parameter named "q" as weight,
        // regardless of parameter ordering." So a `q` before other parameters is the weight too.
        // Its value is a qvalue, read as §12.4.2's weight writes it, unquoted; `q="0.5"` fails,
        // as the weight grammar has no quoted form and the media type registry allows no
        // parameter named `q` for it to be instead.
        Token().flatMap { (name: String) in
            "=".utf8
            if name.asciiLowercased == "q" {
                QualityValue.parser().map(ParameterOrWeight.weight)
            } else {
                // parameter-value = ( token / quoted-string ) (RFC 9110 §5.6.6).
                TokenOrQuotedString()
                .map { (value: (text: String, isQuoted: Bool)) in ParameterOrWeight.parameter(MediaType.Parameter(uncheckedName: name, value: value.text)) }
            }
        }
    }
}
