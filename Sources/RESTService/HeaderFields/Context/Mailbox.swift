internal import Parsing

// RFC 5322's address grammar, as `From` reads it (RFC 9110 §10.1.2). Its input holds only
// visible ASCII characters, spaces and horizontal tabs, which `From` checks first, so the rules
// below may lean on that: on such input RFC 9110's quoted-string and comment (§5.6.4, §5.6.5)
// read exactly what RFC 5322's do (§3.2.4, §3.2.2), the two differing only in obs-text, CR and LF.
// No field value holds a CR or LF, so FWS (§3.2.2) and obs-FWS (§4.2) are both `1*WSP` here.

/// Reads a mailbox, `mailbox = name-addr / addr-spec` (RFC 5322 §3.4), with the obsolete forms
/// of §4.4 and §4.1 that its rules reference, giving the display name, if any, and the address
/// in the form it is sent.
///
/// The input must hold only visible ASCII characters, spaces and horizontal tabs.
struct Mailbox: Parser {
    // A name-addr's display name and an addr-spec's local part both start with words, so this
    // reads the words, dots and CFWS at the start once, then looks at the byte after them: `<`
    // makes them a display name, `@` a local part, which AddressSpecification reads again from
    // the start. Each byte is read at most twice, and nothing is tried and backtracked.
    func parse(_ input: inout Substring.UTF8View) throws -> (displayName: String?, address: String) {
        var rest = input
        let lexicalTokens = try LexicalTokens().parse(&rest)
        switch rest.first {
        case UInt8(ascii: "<"):
            // name-addr = [display-name] angle-addr (RFC 5322 §3.4).
            let displayName = try lexicalTokens.displayName()
            input = rest
            return (displayName, try AngleAddress().parse(&input))
        case UInt8(ascii: "@"):
            return (nil, try AddressSpecification().parse(&input))
        default:
            throw MalformedContextField()
        }
    }
}

/// Reads an addr-spec, `local-part "@" domain` (RFC 5322 §3.4.1), with CFWS around it and the
/// obsolete forms of §4.4, giving the address in the form it is sent: the local part as a
/// dot-atom when it can be one and a quoted-string otherwise, and the domain as a dot-atom or a
/// domain-literal, without comments or folding whitespace.
///
/// The input must hold only visible ASCII characters, spaces and horizontal tabs.
struct AddressSpecification: Parser {
    func parse(_ input: inout Substring.UTF8View) throws -> String {
        // addr-spec = local-part "@" domain; local-part = dot-atom / quoted-string /
        // obs-local-part (RFC 5322 §3.4.1). obs-local-part = word *("." word) (§4.4) holds the
        // other two, as an atom's CFWS may surround each word, so the words are read as one.
        let lexicalTokens = try LexicalTokens().parse(&input)
        guard let localPart = lexicalTokens.dotSeparatedWords(allowingQuotedStrings: true) else { throw MalformedContextField() }
        try "@".utf8.parse(&input)
        let domain = try Domain().parse(&input)
        // §3.4.1: "If the string can be represented as a dot-atom ... then the dot-atom form
        // SHOULD be used and the quoted-string form SHOULD NOT be used."
        return (localPart.utf8.isDotAtomText ? localPart : localPart.quotedString) + "@" + domain
    }
}

/// Reads an angle-addr, `[CFWS] "<" addr-spec ">" [CFWS]` (RFC 5322 §3.4), or the obsolete
/// `obs-angle-addr = [CFWS] "<" obs-route addr-spec ">" [CFWS]` (§4.4), starting at its `<`,
/// giving the address. A route is read and dropped, as §4.4 has it: "When interpreting
/// addresses, the route portion SHOULD be ignored."
private struct AngleAddress: Parser {
    func parse(_ input: inout Substring.UTF8View) throws -> String {
        try "<".utf8.parse(&input)
        try CommentsAndWhitespace().parse(&input)
        // obs-domain-list = *(CFWS / ",") "@" domain *("," [CFWS] ["@" domain]) (§4.4). A
        // local part starts with neither `,` nor `@`, so either begins a route.
        if input.first == UInt8(ascii: ",") || input.first == UInt8(ascii: "@") {
            try ObsoleteRoute().parse(&input)
        }
        let address = try AddressSpecification().parse(&input)
        try ">".utf8.parse(&input)
        try CommentsAndWhitespace().parse(&input)
        return address
    }
}

/// Reads an obs-route, `obs-domain-list ":"` (RFC 5322 §4.4), and drops it.
private struct ObsoleteRoute: Parser {
    func parse(_ input: inout Substring.UTF8View) throws {
        // obs-domain-list = *(CFWS / ",") "@" domain *("," [CFWS] ["@" domain]) (§4.4). Each
        // step looks at the next byte, so no alternative is tried and backtracked.
        while input.first == UInt8(ascii: ",") {
            try ",".utf8.parse(&input)
            try CommentsAndWhitespace().parse(&input)
        }
        try "@".utf8.parse(&input)
        _ = try Domain().parse(&input)
        while input.first == UInt8(ascii: ",") {
            try ",".utf8.parse(&input)
            try CommentsAndWhitespace().parse(&input)
            if input.first == UInt8(ascii: "@") {
                try "@".utf8.parse(&input)
                _ = try Domain().parse(&input)
            }
        }
        try ":".utf8.parse(&input)
    }
}

/// Reads a domain, `dot-atom / domain-literal / obs-domain` (RFC 5322 §3.4.1, §4.4), with CFWS
/// around it, as it is sent: the atoms joined with `.`, or the literal in brackets as written.
private struct Domain: Parser {
    func parse(_ input: inout Substring.UTF8View) throws -> String {
        try CommentsAndWhitespace().parse(&input)
        guard input.first == UInt8(ascii: "[") else {
            // obs-domain = atom *("." atom) (§4.4) holds dot-atom, as an atom's CFWS may
            // surround each atom, so the atoms are read as one.
            let lexicalTokens = try LexicalTokens().parse(&input)
            guard let domain = lexicalTokens.dotSeparatedWords(allowingQuotedStrings: false) else { throw MalformedContextField() }
            return domain
        }
        // domain-literal = [CFWS] "[" *([FWS] dtext) [FWS] "]" [CFWS] (§3.4.1), dtext = %d33-90
        // / %d94-126 / obs-dtext, obs-dtext = obs-NO-WS-CTL / quoted-pair (§4.4), and
        // quoted-pair = ("\" (VCHAR / WSP)) / obs-qp (§3.2.1). §4 has a receiver accept
        // obs-dtext's quoted-pair, so the literal is kept as written, each quoted-pair's backslash
        // included: decoding `\]` to `]` would leave a literal that can't be sent. obs-NO-WS-CTL
        // and obs-qp are control characters, which `From` has already refused (RFC 9110 §5.5).
        let start = input
        try "[".utf8.parse(&input)
        try DomainLiteralContent().parse(&input)
        try "]".utf8.parse(&input)
        let literal = start[start.startIndex ..< input.startIndex]
        try CommentsAndWhitespace().parse(&input)
        return String(decoding: literal, as: UTF8.self)
    }
}

/// Reads the content of a domain-literal, `*([FWS] dtext) [FWS]` (RFC 5322 §3.4.1) with §4.4's
/// obs-dtext quoted-pairs, up to its closing `]`.
///
/// The input must hold only visible ASCII characters, spaces and horizontal tabs.
private struct DomainLiteralContent: Parser {
    // Each piece starts with a byte of its own (dtext and WSP exclude `\` and `]`), so this looks
    // at the next byte and reads the one piece it begins, ending at the `]` rather than on a
    // thrown failure. A quoted-pair takes the byte after its backslash whatever it is, so in
    // `[a\]` the `\]` is a quoted-pair and the literal has no closing bracket.
    func parse(_ input: inout Substring.UTF8View) throws {
        while true {
            switch input.first {
            case UInt8(ascii: "]"):
                return
            case UInt8(ascii: "\\"):
                // quoted-pair = "\" (VCHAR / WSP) (§3.2.1); the end of the input throws.
                try "\\".utf8.parse(&input)
                _ = try Prefix(1, while: { (byte: UInt8) in byte.isMailboxCharacter }).parse(&input)
            default:
                // A run of dtext and FWS at once, rather than a byte at a time. Any other byte,
                // or the end of the input, leaves the literal unterminated, and this throws.
                _ = try Prefix(1...) { (byte: UInt8) in byte.isDomainText || byte.isWhitespace }.parse(&input)
            }
        }
    }
}

/// Skips `[CFWS]` (RFC 5322 §3.2.2): any run of spaces, horizontal tabs and comments, and tells
/// whether it skipped any.
private struct CommentsAndWhitespace: Parser {
    // CFWS = (1*([FWS] comment) [FWS]) / FWS, with FWS = 1*WSP in a field value (§3.2.2). A
    // comment starts with `(` and FWS with a space or tab, so this looks at the next byte.
    // RFC 9110's Comment reads RFC 5322's on this input, and limits its nesting.
    @discardableResult
    func parse(_ input: inout Substring.UTF8View) throws -> Bool {
        var skipped = false
        while let byte = input.first {
            if byte.isWhitespace {
                try RequiredWhitespace().parse(&input)
            } else if byte == UInt8(ascii: "(") {
                _ = try Comment().parse(&input)
            } else {
                return skipped
            }
            skipped = true
        }
        return skipped
    }
}

/// A lexical token of a phrase or a local part (RFC 5322 §3.2): a word, a `.`, or a run of CFWS.
private enum LexicalToken {
    /// An atom's atext, or a quoted-string's content with each quoted-pair read as the character
    /// after the backslash (§3.2.3, §3.2.4).
    case word(String, isQuoted: Bool)
    case period
    /// A run of CFWS, which §3.2.2 has read "as a single space character" between tokens.
    case space
}

/// Reads the words, periods and CFWS that start a phrase, a local part or a domain (RFC 5322
/// §3.2), up to the first byte none of them starts with.
private struct LexicalTokens: Parser {
    // Each token starts with a byte of its own (atext, `"`, `.`, or a space, tab or `(`), so
    // this looks at the next byte and reads the one token it begins, ending at a byte none
    // begins rather than on a thrown failure.
    func parse(_ input: inout Substring.UTF8View) throws -> [LexicalToken] {
        var tokens: [LexicalToken] = []
        while let byte = input.first {
            if byte.isAtomText {
                // atom = [CFWS] 1*atext [CFWS] (§3.2.3); its CFWS is read as a token of its own.
                let atom = try Prefix(1...) { (byte: UInt8) in byte.isAtomText }.parse(&input)
                tokens.append(.word(String(decoding: atom, as: UTF8.self), isQuoted: false))
            } else if byte == UInt8(ascii: "\"") {
                // quoted-string = [CFWS] DQUOTE *([FWS] qcontent) [FWS] DQUOTE [CFWS] (§3.2.4):
                // its FWS is part of its content, read as RFC 9110's quoted-string reads it.
                tokens.append(.word(try QuotedString().parse(&input), isQuoted: true))
            } else if byte == UInt8(ascii: ".") {
                try ".".utf8.parse(&input)
                tokens.append(.period)
            } else if byte.isWhitespace || byte == UInt8(ascii: "(") {
                try CommentsAndWhitespace().parse(&input)
                tokens.append(.space)
            } else {
                break
            }
        }
        return tokens
    }
}

extension [LexicalToken] {
    /// The display name these tokens spell, as RFC 5322 §3.4's `[display-name]` reads it: `nil`
    /// for none, as when the tokens are CFWS alone, and the name for a phrase.
    ///
    /// `display-name = phrase`, `phrase = 1*word / obs-phrase`, and `obs-phrase = word *(word /
    /// "." / CFWS)` (§3.2.5, §4.1), so a display name starts with a word, and may hold periods
    /// after it, as in `John Q. Public`. Its text is the words and periods in order, with a single
    /// space wherever CFWS stood between two of them, as §3.2.2 reads a run of CFWS between
    /// tokens.
    ///
    /// - Throws: ``MalformedContextField`` when the tokens are neither CFWS alone nor a phrase,
    ///   such as a phrase starting with a period.
    fileprivate func displayName() throws(MalformedContextField) -> String? {
        let significant = drop { $0.isSpace }.reversed().drop { $0.isSpace }.reversed()
        guard let first = significant.first else { return nil }
        guard case .word = first else { throw MalformedContextField() }
        return significant.map { token in
            switch token {
            case let .word(text, _): text
            case .period: "."
            case .space: " "
            }
        }.joined()
    }

    /// The words separated by periods that these tokens spell, ignoring CFWS, as `word *("."
    /// word)` (RFC 5322 §4.4's obs-local-part, holding §3.2.3's dot-atom) or `atom *("." atom)`
    /// (§4.4's obs-domain) reads them: the words' text joined with `.`, or `nil` when the tokens
    /// aren't such a sequence, or hold a quoted-string where `allowingQuotedStrings` is `false`.
    fileprivate func dotSeparatedWords(allowingQuotedStrings: Bool) -> String? {
        var text = ""
        var expectsWord = true
        for token in self {
            switch token {
            case .space:
                continue
            case let .word(word, isQuoted):
                guard expectsWord, allowingQuotedStrings || !isQuoted else { return nil }
                text += word
                expectsWord = false
            case .period:
                guard !expectsWord else { return nil }
                text += "."
                expectsWord = true
            }
        }
        return expectsWord ? nil : text
    }
}

extension LexicalToken {
    fileprivate var isSpace: Bool {
        if case .space = self { true } else { false }
    }
}

extension UInt8 {
    /// Whether the byte is atext: a letter, a digit, or one of the nineteen symbols RFC 5322
    /// §3.2.3 lists, every visible ASCII character but its specials.
    var isAtomText: Bool {
        switch self {
        case 0x30 ... 0x39, 0x41 ... 0x5A, 0x61 ... 0x7A: true
        case 0x21, 0x23, 0x24, 0x25, 0x26, 0x27, 0x2A, 0x2B, 0x2D, 0x2F, 0x3D, 0x3F, 0x5E, 0x5F, 0x60, 0x7B, 0x7C, 0x7D, 0x7E: true
        default: false
        }
    }

    /// Whether the byte is dtext: a visible ASCII character but `[`, `]` and `\` (RFC 5322
    /// §3.4.1).
    fileprivate var isDomainText: Bool { (0x21 ... 0x5A).contains(self) || (0x5E ... 0x7E).contains(self) }

    /// Whether the byte may appear in a `From` field value: a visible ASCII character, a space or
    /// a horizontal tab, the octets RFC 5322's grammar builds a mailbox from (VCHAR and WSP).
    var isMailboxCharacter: Bool { (0x21 ... 0x7E).contains(self) || isWhitespace }
}

extension String.UTF8View {
    /// Whether the text is a dot-atom-text, `1*atext *("." 1*atext)` (RFC 5322 §3.2.3).
    var isDotAtomText: Bool {
        split(separator: UInt8(ascii: "."), omittingEmptySubsequences: false).allSatisfy { atom in
            !atom.isEmpty && atom.allSatisfy(\.isAtomText)
        }
    }
}
