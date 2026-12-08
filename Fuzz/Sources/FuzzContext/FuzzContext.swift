// UserAgent, Server, From and Referer against a model. Each input picks a field, then one of three
// kinds of field value: pieces of the grammars strung together (tokens, `/`, spaces, tabs,
// parentheses, backslashes, quotes, `<`, `>`, `@`, `.`, `,`, `:`, `[`, `]`, URI pieces such as a
// scheme, `//`, `?` and `#`, controls and non-ASCII characters), a value built from a model (for
// User-Agent and Server a product, then products and comments, each comment's text spelled with
// any characters escaped or not and parentheses nested up to 34 deep, with any run of spaces and
// tabs between elements and around the value; for From an address of atoms or a quoted local part
// and atoms or a domain-literal of dtext, spaces, tabs and quoted-pairs, with or without a display
// name of atoms or a quoted-string, each part with comments and whitespace around it and the
// obsolete forms of RFC 5322 §4.4 now and then; for Referer a reference from a scheme, an authority with or without a userinfo, path
// segments and a query, with OWS around it), or such a value with one to three bytes inserted,
// replaced or removed, mostly bytes the grammars give meaning to.
//
// For User-Agent and Server: the field's type parses the value exactly when a naive reference
// accepts it (a walk over the bytes transliterated from RFC 9110 §10.1.5's `product *( RWS (
// product / comment ) )`, with §5.6.2's token, §5.6.3's RWS and OWS, and §5.6.5's comment read by
// counting parentheses, refusing one nested more than 32 deep), to the elements the reference
// reads, in order. Both types read every value the same way. A parsed value serializes as the
// reference writes it (a single space between elements; in a comment a backslash before each
// parenthesis and backslash only) and parses back to itself; built from its parts through the
// public initializers, it is equal; a built model parses to itself.
//
// For From: a value built from a model parses to the model's address, in RFC 5322 §3's form, and
// display name. A value from `a@[` through a final `]` parses exactly when a naive reference (a
// byte walk of RFC 5322 §3.4.1's domain-literal with §4.4's obs-dtext quoted-pairs) accepts its
// domain, to the address as written. Any value that parses serializes and parses back to itself, and builds from its
// address and display name through the public initializer to an equal value.
//
// For Referer: the value parses exactly when ContentLocation (which FuzzRepresentationMetadata
// checks against Location) parses it and the reference has no userinfo, to the same reference and
// URL; a parsed value serializes and parses back to itself. Nothing may trap.

import Foundation
import FuzzSupport
import RESTService

@main
enum FuzzContext {
    static func main() {
        runFuzzer(fuzz)
    }

    enum Field: CaseIterable {
        case userAgent, server, from, referer
    }

    static let pieces = [
        "Mozilla", "5.0", "libwww", "a", "!#$%&'*+-.^_`|~", "/", " ", "  ", "\t", "(", ")", "\\", "\"", "<", ">", "@", ".", ",", ":", ";", "[", "]",
        "example", "org", "https:", "//", "?", "#", "%41", "%", "u@h", "\u{E9}", "\u{01}", "\n", "\u{7F}", "",
    ]
    static let tokens = ["Mozilla", "5.0", "libwww", "2.17b3", "a", "9", "!#$%&'*+-.^_`|~", "x-y"]
    static let commentCharacters = ["a", "b c", "\t", " ", ";", ",", "\"", "/", "(", ")", "\\", "\u{E9}", "\u{1F600}"]
    static let atoms = ["john", "doe", "example", "org", "a", "9", "!#$%&'*+-/=?^_`{|}~"]
    static let quotedCharacters = ["a", " ", "\t", "\"", "\\", "@", ",", ".", "(", ")", "<", ">", "[", "]", ";", ":"]
    // A domain-literal's content: dtext, spaces and tabs, and RFC 5322 §4.4's obs-dtext quoted-pairs.
    static let literalPieces = ["192.0.2.1", "IPv6:2001:db8::1", "a", " ", "\t", "\\[", "\\]", "\\\\", "\\a", "\\ ", "\\\t"]
    static let cfws = [" ", "\t", " (c) ", "(a (nested) comment)", "(\\))"]
    static let schemes = ["https:", "http:", "ftp:", "about:", "urn:"]
    static let authorities = ["//h", "//example.com", "//u@h", "//u:p@h", "//[::1]", "//h:8"]
    static let segments = ["a", "b", ".", "..", "%41", ";x=1", "@", "!", "~", "blank"]
    static let bases = ["http://a/b/c/d;p?q", "https://h/x/", "http://u@a:8/b", "https://h/x/y/"]
    // Space, tab, `(`, `)`, `\`, `/`, `"`, `<`, `>`, `@`, `.`, `,`, `#`, `a`, NUL, DEL and a UTF-8
    // lead byte.
    static let grammarBytes: [UInt8] = [0x20, 0x09, 0x28, 0x29, 0x5C, 0x2F, 0x22, 0x3C, 0x3E, 0x40, 0x2E, 0x2C, 0x23, 0x61, 0x00, 0x7F, 0xC3]

    static func fuzz(_ input: inout FuzzInput) {
        let field = Field.allCases[input.int(below: Field.allCases.count)]
        switch input.int(below: 3) {
        case 0:
            let fieldValue = (0 ..< input.int(in: 0 ... 16)).map { _ in pieces[input.int(below: pieces.count)] }.joined()
            checkValue(fieldValue, field, &input)
        case 1:
            let (model, fieldValue) = built(field, &input)
            checkValue(fieldValue, field, &input, model: model)
        default:
            var bytes = Array(built(field, &input).fieldValue.utf8)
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
            checkValue(String(decoding: bytes, as: UTF8.self), field, &input)
        }
    }

    /// What a built value must parse to: the elements of a product list, or a mailbox's address
    /// and display name.
    enum Model {
        case elements([ProductOrComment])
        /// A product list holding a comment nested more than 32 deep, which must throw.
        case tooDeep
        case mailbox(address: String, displayName: String?)
        case none
    }

    static func checkValue(_ fieldValue: String, _ field: Field, _ input: inout FuzzInput, model: Model = .none) {
        switch field {
        case .userAgent, .server:
            checkProducts(fieldValue, field, model: model)
        case .from:
            checkFrom(fieldValue, model: model)
        case .referer:
            // Every base is a literal URL that parses, so the force unwrap can't fire.
            let base = URL(string: bases[input.int(below: bases.count)])!
            checkReferer(fieldValue, base)
        }
    }

    static func checkProducts(_ fieldValue: String, _ field: Field, model: Model) {
        // The same value as bytes through HTTPFields, as UTF-8 and with each character from
        // U+0080 through U+00FF as one byte, so it isn't UTF-8 (RFC 9110 §5.5).
        checkFieldBytes(UserAgent.self, Array(fieldValue.utf8), context: ())
        checkFieldBytes(UserAgent.self, isoLatin1Spelling(fieldValue), context: ())
        checkFieldBytes(Server.self, Array(fieldValue.utf8), context: ())
        checkFieldBytes(Server.self, isoLatin1Spelling(fieldValue), context: ())
        let userAgent = try? UserAgent(fieldValue)
        let server = try? Server(fieldValue)
        let actual = field == .userAgent ? userAgent?.elements : server?.elements
        let expected = Reference.elements(fieldValue)
        check(actual == expected, "\(field) \(fieldValue.debugDescription) parsed as \(String(describing: actual)), the reference read \(String(describing: expected))")
        check(userAgent?.elements == server?.elements, "\(fieldValue.debugDescription) read as User-Agent \(String(describing: userAgent)) but as Server \(String(describing: server))")
        if case let .elements(elements) = model {
            check(actual == elements, "\(field) \(fieldValue.debugDescription), built from \(elements), parsed as \(String(describing: actual))")
        }
        if case .tooDeep = model {
            check(actual == nil, "\(field) \(fieldValue.debugDescription) holds a comment nested past 32 but parsed as \(String(describing: actual))")
        }
        guard let userAgent, let server, let elements = actual, case let .product(first) = elements.first else { return }

        let expectedFieldValue = Reference.serialized(elements)
        check(userAgent.fieldValue == expectedFieldValue && server.fieldValue == expectedFieldValue, "\(elements) serialized as \(userAgent.fieldValue.debugDescription), the reference writes \(expectedFieldValue.debugDescription)")
        let reparsed = try? UserAgent(userAgent.fieldValue)
        check(reparsed == userAgent && reparsed?.hashValue == userAgent.hashValue, "\(userAgent) serialized as \(userAgent.fieldValue.debugDescription), which parsed as \(String(describing: reparsed))")
        let reparsedServer = try? Server(server.fieldValue)
        check(reparsedServer == server && reparsedServer?.hashValue == server.hashValue, "\(server) serialized as \(server.fieldValue.debugDescription), which parsed as \(String(describing: reparsedServer))")

        let rebuilt = try? UserAgent(first, Array(elements.dropFirst()))
        check(rebuilt == userAgent, "User-Agent built from \(elements) is \(String(describing: rebuilt))")
        let rebuiltServer = try? Server(first, Array(elements.dropFirst()))
        check(rebuiltServer == server, "Server built from \(elements) is \(String(describing: rebuiltServer))")
        let rebuiltProduct = try? Product(name: first.name, version: first.version)
        check(rebuiltProduct == first, "Product built from \(first) is \(String(describing: rebuiltProduct))")
    }

    static func checkFrom(_ fieldValue: String, model: Model) {
        let actual = try? From(fieldValue)
        if case let .mailbox(address, displayName) = model {
            check(actual?.address == address && actual?.displayName == displayName, "From \(fieldValue.debugDescription), built from \(address) and \(String(describing: displayName)), parsed as \(String(describing: actual))")
        }
        // `a@[` through a final `]`: an addr-spec whose domain is a domain-literal ending the value
        // (CFWS after it would end in a space, a tab or `)`), exactly when the reference accepts
        // the rest, and then kept as written.
        if fieldValue.hasPrefix("a@["), fieldValue.hasSuffix("]") {
            let literal = String(fieldValue.dropFirst(2))
            let expected = Reference.isDomainLiteral(literal) ? fieldValue : nil
            check(actual?.address == expected, "From \(fieldValue.debugDescription) parsed as \(String(describing: actual)), the reference read \(String(describing: expected))")
        }
        guard let actual else { return }
        let snapshot = actual
        let reparsed = try? From(actual.fieldValue)
        check(reparsed == actual && reparsed?.hashValue == actual.hashValue, "\(actual) serialized as \(actual.fieldValue.debugDescription), which parsed as \(String(describing: reparsed))")
        check(reparsed?.fieldValue == actual.fieldValue, "\(actual.fieldValue.debugDescription) serialized differently after a round trip")
        let rebuilt = try? From(address: actual.address, displayName: actual.displayName)
        check(rebuilt == actual, "From built from \(actual.address.debugDescription) and \(String(describing: actual.displayName)) is \(String(describing: rebuilt))")
        check(snapshot == actual, "a copy of \(actual) changed")
    }

    static func checkReferer(_ fieldValue: String, _ base: URL) {
        let actual = try? Referer(fieldValue, context: base)
        let contentLocation = try? ContentLocation(fieldValue, context: base)
        let expected = contentLocation.flatMap { Reference.hasUserinfo($0.reference) ? nil : $0 }
        check(actual?.reference == expected?.reference && actual?.url == expected?.url, "Referer \(fieldValue.debugDescription) against \(base) read as \(String(describing: actual)), Content-Location as \(String(describing: contentLocation))")
        guard let actual else { return }
        let reparsed = try? Referer(actual.fieldValue, context: base)
        check(reparsed == actual && reparsed?.hashValue == actual.hashValue, "\(actual) serialized as \(actual.fieldValue.debugDescription), which parsed as \(String(describing: reparsed))")
    }

    /// A model of the field and its value, spelled as the input picks among the forms the RFCs
    /// allow.
    static func built(_ field: Field, _ input: inout FuzzInput) -> (model: Model, fieldValue: String) {
        func pick(_ choices: [String]) -> String { choices[input.int(below: choices.count)] }
        func whitespace() -> String { [" ", " ", "  ", "\t", " \t "][input.int(below: 5)] }
        func optionalWhitespace() -> String { ["", "", " ", "\t", " \t "][input.int(below: 5)] }
        func optionalComments() -> String { input.int(below: 2) == 0 ? "" : pick(cfws) }
        switch field {
        case .userAgent, .server:
            func product() -> (ProductOrComment, String) {
                let name = pick(tokens)
                let version = input.int(below: 2) == 0 ? nil : pick(tokens)
                // Every token is a literal token, so the force try can't fire.
                return (.product(try! Product(name: name, version: version)), version.map { "\(name)/\($0)" } ?? name)
            }
            var deepest = 1
            func comment() -> (ProductOrComment, String) {
                // Some comments start nested near the limit of 32, so both sides of it come up.
                let start = input.int(below: 4) == 0 ? input.int(in: 30 ... 34) : 1
                var spelled = String(repeating: "(", count: start)
                var text = String(repeating: "(", count: start - 1)
                var depth = start
                deepest = max(deepest, depth)
                for _ in 0 ..< input.int(below: 6) {
                    switch input.int(below: 4) {
                    case 0:
                        spelled += "("
                        text += "("
                        depth += 1
                        deepest = max(deepest, depth)
                    case 1 where depth > 1:
                        spelled += ")"
                        text += ")"
                        depth -= 1
                    default:
                        let piece = pick(commentCharacters)
                        text += piece
                        spelled += piece.unicodeScalars.map { scalar in
                            let mustEscape = scalar == "(" || scalar == ")" || scalar == "\\"
                            return mustEscape || (scalar.isASCII && input.int(below: 4) == 0) ? "\\\(scalar)" : "\(scalar)"
                        }.joined()
                    }
                }
                spelled += String(repeating: ")", count: depth)
                text += String(repeating: ")", count: depth - 1)
                return (.comment(text), spelled)
            }
            let (first, firstSpelling) = product()
            var elements = [first]
            var fieldValue = optionalWhitespace() + firstSpelling
            for _ in 0 ..< input.int(below: 5) {
                let (element, spelling) = input.int(below: 2) == 0 ? product() : comment()
                elements.append(element)
                fieldValue += whitespace() + spelling
            }
            return (deepest > 32 ? .tooDeep : .elements(elements), fieldValue + optionalWhitespace())
        case .from:
            let quotedLocalPart = input.int(below: 4) == 0
            let localAtoms = quotedLocalPart ? [] : (0 ... input.int(below: 3)).map { _ in pick(atoms) }
            let quotedText = (0 ..< input.int(below: 4)).map { _ in pick(quotedCharacters) }.joined()
            let localPart = quotedLocalPart ? quoted(quotedText) : localAtoms.map { atom in
                // obs-local-part (RFC 5322 §4.4): a word may be a quoted-string, with CFWS
                // around each period.
                input.int(below: 4) == 0 ? quoted(atom) : atom
            }.joined(separator: input.int(below: 4) == 0 ? optionalComments() + "." + optionalComments() : ".")
            let expectedLocalPart = quotedLocalPart ? (Reference.isDotAtomText(quotedText) ? quotedText : quoted(quotedText)) : localAtoms.joined(separator: ".")
            let literal = input.int(below: 5) == 0
            let domainAtoms = (0 ... input.int(below: 3)).map { _ in pick(atoms) }
            let domain = literal ? "[" + (0 ..< input.int(below: 5)).map { _ in pick(literalPieces) }.joined() + "]" : domainAtoms.joined(separator: input.int(below: 4) == 0 ? optionalComments() + "." + optionalComments() : ".")
            let expectedDomain = literal ? domain : domainAtoms.joined(separator: ".")
            let address = optionalComments() + localPart + "@" + optionalComments() + domain + optionalComments()
            let expectedAddress = expectedLocalPart + "@" + expectedDomain
            switch input.int(below: 3) {
            case 0:
                return (.mailbox(address: expectedAddress, displayName: nil), address)
            case 1:
                let words = (0 ... input.int(below: 3)).map { _ in pick(atoms) }
                let route = input.int(below: 4) == 0 ? "@relay.example," + optionalComments() + "@other.example:" : ""
                let fieldValue = optionalComments() + words.joined(separator: pick(cfws)) + optionalComments() + "<" + route + address + ">" + optionalComments()
                return (.mailbox(address: expectedAddress, displayName: words.joined(separator: " ")), fieldValue)
            default:
                let name = (0 ..< input.int(below: 5)).map { _ in pick(quotedCharacters) }.joined()
                return (.mailbox(address: expectedAddress, displayName: name), quoted(name) + optionalWhitespace() + "<" + address + ">")
            }
        case .referer:
            var reference = ""
            if input.int(below: 3) == 0 { reference += pick(schemes) }
            if input.int(below: 3) == 0 { reference += pick(authorities) }
            for _ in 0 ..< input.int(below: 4) {
                reference += (input.int(below: 3) == 0 && reference.isEmpty ? "" : "/") + pick(segments)
            }
            if input.int(below: 3) == 0 { reference += "?" + pick(segments) }
            return (.none, optionalWhitespace() + reference + optionalWhitespace())
        }
    }

    /// The text as an RFC 5322 quoted-string, escaping `"` and `\`.
    static func quoted(_ text: String) -> String {
        "\"" + text.unicodeScalars.map { $0 == "\"" || $0 == "\\" ? "\\\($0)" : "\($0)" }.joined() + "\""
    }
}

/// The naive reference: User-Agent and Server read by walking the bytes as the ABNF reads them.
enum Reference {
    static func isToken(_ byte: UInt8) -> Bool {
        (0x30 ... 0x39).contains(byte) || (0x41 ... 0x5A).contains(byte) || (0x61 ... 0x7A).contains(byte) || Array("!#$%&'*+-.^_`|~".utf8).contains(byte)
    }

    static func isWhitespace(_ byte: UInt8) -> Bool { byte == 0x20 || byte == 0x09 }

    /// HTAB, SP, VCHAR or obs-text (RFC 9110 §5.6.4).
    static func isQuotable(_ byte: UInt8) -> Bool { byte == 0x09 || byte == 0x20 || (0x21 ... 0x7E).contains(byte) || byte >= 0x80 }

    /// Reads `product *( RWS ( product / comment ) )` with OWS around it, or `nil` when the
    /// grammar rejects the value.
    static func elements(_ fieldValue: String) -> [ProductOrComment]? {
        var bytes = Array(fieldValue.utf8)[...]
        while let first = bytes.first, isWhitespace(first) { bytes.removeFirst() }
        while let last = bytes.last, isWhitespace(last) { bytes.removeLast() }
        var index = bytes.startIndex
        func token() -> String? {
            let start = index
            while index < bytes.endIndex, isToken(bytes[index]) { index += 1 }
            return start == index ? nil : String(decoding: bytes[start ..< index], as: UTF8.self)
        }
        func product() -> ProductOrComment? {
            guard let name = token() else { return nil }
            var version: String?
            if index < bytes.endIndex, bytes[index] == UInt8(ascii: "/") {
                index += 1
                guard let read = token() else { return nil }
                version = read
            }
            return try? .product(Product(name: name, version: version))
        }
        // A comment by counting parentheses: the text is every byte inside the outermost pair,
        // each quoted-pair as its second byte, nested parentheses kept.
        func comment() -> ProductOrComment? {
            var depth = 0
            var text: [UInt8] = []
            repeat {
                guard index < bytes.endIndex else { return nil }
                let byte = bytes[index]
                index += 1
                switch byte {
                case UInt8(ascii: "("):
                    depth += 1
                    guard depth <= 32 else { return nil }
                    if depth > 1 { text.append(byte) }
                case UInt8(ascii: ")"):
                    depth -= 1
                    if depth > 0 { text.append(byte) }
                case UInt8(ascii: "\\"):
                    guard index < bytes.endIndex, isQuotable(bytes[index]) else { return nil }
                    text.append(bytes[index])
                    index += 1
                default:
                    guard isQuotable(byte) else { return nil }
                    text.append(byte)
                }
            } while depth > 0
            return .comment(String(decoding: text, as: UTF8.self))
        }
        guard let first = product() else { return nil }
        var elements = [first]
        while index < bytes.endIndex {
            guard isWhitespace(bytes[index]) else { return nil }
            while index < bytes.endIndex, isWhitespace(bytes[index]) { index += 1 }
            guard index < bytes.endIndex else { return nil }
            guard let element = bytes[index] == UInt8(ascii: "(") ? comment() : product() else { return nil }
            elements.append(element)
        }
        return elements
    }

    /// The elements as RFC 9110 has a sender write them: a single space between, and in a comment
    /// a backslash before each parenthesis and backslash only.
    static func serialized(_ elements: [ProductOrComment]) -> String {
        elements.map { element in
            switch element {
            case let .product(product):
                return product.version.map { "\(product.name)/\($0)" } ?? product.name
            case let .comment(text):
                return "(" + text.unicodeScalars.map { "()\\".unicodeScalars.contains($0) ? "\\\($0)" : "\($0)" }.joined() + ")"
            }
        }.joined(separator: " ")
    }

    /// Whether the reference has a userinfo: an `@` in the authority that follows an optional
    /// scheme and `//`, up to the next `/`, `?` or `#` (RFC 3986 Appendix B).
    static func hasUserinfo(_ reference: String) -> Bool {
        let schemeEnd = reference.prefix { !"/?#".contains($0) }.firstIndex(of: ":").map { reference.index(after: $0) } ?? reference.startIndex
        let afterScheme = reference[schemeEnd...]
        guard afterScheme.hasPrefix("//") else { return false }
        return afterScheme.dropFirst(2).prefix { !"/?#".contains($0) }.contains("@")
    }

    /// Whether the text is a domain-literal without CFWS, `"[" *([FWS] dtext) [FWS] "]"` (RFC 5322
    /// §3.4.1), with dtext = %d33-90 / %d94-126 / obs-dtext, obs-dtext's quoted-pair = "\" (VCHAR /
    /// WSP) (§4.4, §3.2.1) and FWS = 1*WSP in a field value, walked a byte at a time. obs-dtext's
    /// obs-NO-WS-CTL is left out, as RFC 9110 §5.5 allows no such control character in a field
    /// value.
    static func isDomainLiteral(_ literal: String) -> Bool {
        let bytes = Array(literal.utf8)
        guard bytes.first == UInt8(ascii: "[") else { return false }
        var index = 1
        while index < bytes.count {
            let byte = bytes[index]
            if byte == UInt8(ascii: "]") {
                return index == bytes.count - 1
            } else if byte == UInt8(ascii: "\\") {
                guard index + 1 < bytes.count, (0x21 ... 0x7E).contains(bytes[index + 1]) || isWhitespace(bytes[index + 1]) else { return false }
                index += 2
            } else if (33 ... 90).contains(byte) || (94 ... 126).contains(byte) || isWhitespace(byte) {
                index += 1
            } else {
                return false
            }
        }
        return false
    }

    /// Whether the text is `1*atext *("." 1*atext)` (RFC 5322 §3.2.3).
    static func isDotAtomText(_ text: String) -> Bool {
        let atext = Set("!#$%&'*+-/=?^_`{|}~".unicodeScalars)
        return text.split(separator: ".", omittingEmptySubsequences: false).allSatisfy { atom in
            !atom.isEmpty && atom.unicodeScalars.allSatisfy { ($0.isASCII && $0.properties.isAlphabetic) || ("0" ... "9").contains($0) || atext.contains($0) }
        }
    }
}
