extension FieldValueScanner {
    /// Reads `credentials` (RFC 9110 §11.4), `auth-scheme [ 1*SP ( token68 / #auth-param ) ]`,
    /// with OWS around it, to the end of the bytes.
    ///
    /// The `#auth-param` list is read in the recipient's form (§5.6.1.2), so empty elements are
    /// skipped; a token68, or a scheme with no space after it, takes no list.
    mutating func credentials() throws(Mismatch) -> Credentials {
        skipOptionalWhitespace()
        let scheme = try token()
        let start = try informationStart()
        var information = start.information
        if start.takesParameters {
            var parameters = information.parameters
            while true {
                skipOptionalWhitespace()
                guard !isAtEnd else { break }
                try expect(.comma)
                skipOptionalWhitespace()
                guard let next = peek, next != .comma else { continue }
                parameters.append(try authenticationParameter())
            }
            information = .parameters(parameters)
        }
        skipOptionalWhitespace()
        guard isAtEnd, information.parameters.hasDistinctNames else { throw Mismatch() }
        return Credentials(uncheckedScheme: scheme, information: information)
    }

    /// Reads `#challenge` (RFC 9110 §11.6.1) in the recipient's list form (§5.6.1.2) to the end
    /// of the bytes, with OWS around it.
    ///
    /// A challenge's own `#auth-param` list uses commas too, so a comma may end a parameter or a
    /// challenge. The grammar decides which, reading one list element at a time: an element that
    /// is `token BWS "="` is a parameter of the challenge before it, and any other element starts a
    /// challenge, as an auth-scheme is a token followed by a space, a comma or the end. A parameter
    /// whose challenge takes none (a token68, or a scheme with no space after it) breaks the
    /// grammar, and so does one before the first challenge.
    mutating func challenges() throws(Mismatch) -> [Challenge] {
        var challenges: [Challenge] = []
        // The challenge being read: its scheme, what it holds so far, and whether a parameter may
        // still join it.
        var scheme: String?
        var token68: String?
        var parameters: [AuthenticationParameter] = []
        var takesParameters = false
        func finish() throws(Mismatch) {
            guard let scheme else { return }
            guard parameters.hasDistinctNames else { throw Mismatch() }
            challenges.append(Challenge(uncheckedScheme: scheme, information: token68.map { .token68($0) } ?? .parameters(parameters)))
        }

        while true {
            skipOptionalWhitespace()
            guard let next = peek else { break }
            if next == .comma {
                advance()
                continue
            }
            if startsAuthenticationParameter {
                guard takesParameters else { throw Mismatch() }
                parameters.append(try authenticationParameter())
            } else {
                try finish()
                scheme = try token()
                let start = try informationStart()
                token68 = start.information.token68
                parameters = start.information.parameters
                takesParameters = start.takesParameters
            }
            skipOptionalWhitespace()
            guard !isAtEnd else { break }
            try expect(.comma)
        }
        try finish()
        return challenges
    }

    /// Reads what follows an auth-scheme up to the end of its first list element: nothing, when no
    /// space follows the scheme; a token68, when one runs to the element's end; or else the first
    /// auth-param, if the element holds one.
    ///
    /// - Returns: What was read, and whether the auth-params that follow belong to it, as they do
    ///   unless it is a token68 or a scheme with no space after it.
    private mutating func informationStart() throws(Mismatch) -> InformationStart {
        guard peek == .space else { return InformationStart(information: .parameters([]), takesParameters: false) }
        // 1*SP: the separator is spaces only, unlike OWS.
        while peek == .space { advance() }
        if let token68 = token68BeforeElementEnd() {
            return InformationStart(information: .token68(token68), takesParameters: false)
        }
        guard let next = peek, next.isTokenCharacter else {
            return InformationStart(information: .parameters([]), takesParameters: true)
        }
        return InformationStart(information: .parameters([try authenticationParameter()]), takesParameters: true)
    }

    /// Reads a token68 (RFC 9110 §11.2) when one runs from here to the end of the list element,
    /// optional whitespace then a comma or the end; otherwise reads nothing and returns `nil`.
    ///
    /// A token68 and an auth-param never both fit an element, as an auth-param's `=` is followed by
    /// a value and a token68's `=` only by more `=` or the element's end.
    private mutating func token68BeforeElementEnd() -> String? {
        let start = position
        while let byte = peek, byte.isToken68Character { advance() }
        guard position > start else { return nil }
        while peek == .equals { advance() }
        let end = position
        skipOptionalWhitespace()
        guard isAtEnd || peek == .comma else {
            position = start
            return nil
        }
        position = end
        // Only ASCII bytes were read, so they are UTF-8.
        return String(decoding: bytes[start ..< end], as: UTF8.self)
    }

    /// Whether an auth-param starts here: a token, optional whitespace (BWS), then `=`.
    private var startsAuthenticationParameter: Bool {
        var lookahead = self
        guard (try? lookahead.token()) != nil else { return false }
        lookahead.skipOptionalWhitespace()
        return lookahead.peek == .equals
    }

    /// Reads an auth-param, `token BWS "=" BWS ( token / quoted-string )` (RFC 9110 §11.2), a
    /// quoted-string without its quotes and each quoted-pair read as the byte after the backslash.
    private mutating func authenticationParameter() throws(Mismatch) -> AuthenticationParameter {
        let name = try token()
        // BWS, which RFC 9110 §5.6.3 defines as OWS and has a recipient parse and remove.
        skipOptionalWhitespace()
        try expect(.equals)
        skipOptionalWhitespace()
        let value = peek == .quotationMark ? try quotedString() : try token()
        return AuthenticationParameter(uncheckedName: name, value: value)
    }
}

/// What the scanner read after an auth-scheme, up to the end of its first list element.
private struct InformationStart {
    let information: AuthenticationInformation
    let takesParameters: Bool
}

extension UInt8 {
    fileprivate static let space: UInt8 = 0x20
    fileprivate static let quotationMark: UInt8 = 0x22
    fileprivate static let comma: UInt8 = 0x2C
    fileprivate static let equals: UInt8 = 0x3D
}
