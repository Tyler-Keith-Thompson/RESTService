// WebLinks and Location against a model. Each input is one of three kinds of field value: pieces
// of the grammar strung together (`<`, `>`, `;`, `=`, quotes, backslashes, commas, whitespace,
// `rel`, `anchor`, `title*` and other names in both cases, references with and without a scheme,
// a host, IPv6 literals fixed and strung from pieces, dot segments and percent-encoding, controls
// and non-ASCII characters), a list built from a model and spelled in any of the ways RFC 8288 §3 and RFC 9110 §5.6.1.2 have
// a recipient accept (any case in a name, a value as a token or a quoted-string with extra
// quoted-pairs, OWS around `;`, `=` and each comma, empty elements anywhere, a second `rel`,
// `anchor` or `title`), or such a spelling with one to three bytes inserted, replaced or removed,
// mostly bytes the grammar gives meaning to.
//
// For any value: `WebLinks` parses it exactly when a naive reference says it is valid, and then
// to the links, in order, that the reference reads. The reference is a regular expression
// transliterated from RFC 8288 §3's `#link-value` in RFC 9110 §5.6.1.2's recipient list form,
// with the rules the ABNF leaves to prose: `rel` present, its value relation types separated by
// spaces, each a registered name in any case or a URI; the first `rel` and `anchor` read, and a
// later `media`, `title`, `title*` or `type` dropped. A reference is checked as RFC 3986
// Appendix B splits it, each component against its ABNF, and resolved by a transliteration of
// §5.2, except that a reference with a scheme or an authority keeps its path as written, which
// the library documents; one giving an http or https URL a userinfo is an error (RFC 9110
// §4.2.4), as is an http or https URL with an empty host (§4.2.1, §4.2.2), and a userinfo with
// two colons is refused as Foundation refuses it. A parsed value
// serializes and parses back to itself, and serializes the same way again; a copy taken before
// that is still equal. `url(for:)` is the first target with that relation type and no anchor.
// Every pair of relation types read is equal exactly when their lowercase names are, and equal
// ones hash alike. `Location` parses each reference read exactly when the reference says it is
// one, to the same URL. Nothing may trap.

import Foundation
import FuzzSupport
import RESTService

@main
enum FuzzLink {
    static func main() {
        runFuzzer(fuzz)
    }

    static let pieces = [
        "<", ">", ";", "=", "\"", "\\", ",", ", ", " ", "\t", "rel", "REL", "anchor", "title", "title*", "type", "media", "hreflang", "x", "x*",
        "next", "Last", "next last", "a_b", "1a", "http://e.com/r", "</a>", "<>", "<//h/p>", "<https://e.com/x,y>", "<?q>", "<#f>",
        "<../a>", "<a:b>", "<:x>", "<//[::1]/>", "<%41>", "<%4>", "UTF-8''%C3%A4", "é", "\u{01}", "\u{7F}", "",
    ]
    static let referencePieces = [
        "a", "b", "/", ".", "..", "?", "#", ":", "@", "%41", "%zz", ",", ";", "=", "!", "~", "//h", "//h:8", "//u@h", "//[::1]", "//[v1.x]",
        "//[1::2:3]", "https:", "x:", "1:", "[", " ", "é",
    ]
    // Pieces of an IP-literal's IPv6address (RFC 3986 §3.2.2): h16s of one to five digits,
    // colons, IPv4addresses with octets at and past 255 and with a leading zero, and characters
    // the grammar doesn't allow there.
    static let ipv6Pieces = [
        "0", "1", "f", "DB8", "ffff", "0000", "12345", ":", ":", ":", "::", "::", ".", "1.2.3.4", "255.255.255.255", "256.0.0.1", "01.2.3.4", "1.2.3", "g", "%", "v1.",
    ]
    static let relationNames = ["next", "Next", "LAST", "prev", "first", "a.b-c", "https://e.com/rel", "urn:x", "a_b", "1a", "", "next  last"]
    static let attributeNames = ["title", "Title", "title*", "type", "media", "hreflang", "x-ext", "x-ext*", "X-EXT*", "rev", "rel", "anchor"]
    static let attributeValues = ["a", "", "text/html", "en-US", "a--b", "i-klingon", "a/b+c", "-a/b", "a b", "a,b;c", "q\"u\\o", "UTF-8''%C3%A4", "UTF-8'de'%zz", "é", "/x", "#f"]
    static let bases = ["https://e.com/a/b?q", "http://h", "https://u@e.com:8/a/", "https://e.com/a#f"]
    // Space, tab, `,`, `;`, `=`, `<`, `>`, `"`, `\`, `/`, `:`, `#`, `%`, a letter, NUL, DEL and a
    // UTF-8 lead byte.
    static let grammarBytes: [UInt8] = [0x20, 0x09, 0x2C, 0x3B, 0x3D, 0x3C, 0x3E, 0x22, 0x5C, 0x2F, 0x3A, 0x23, 0x25, 0x61, 0x00, 0x7F, 0xC3]

    static func fuzz(_ input: inout FuzzInput) {
        let baseText = bases[input.int(below: bases.count)]
        // The bases are literals that parse, so the force unwrap can't fire.
        let base = URL(string: baseText)!
        switch input.int(below: 3) {
        case 0:
            let fieldValue = (0 ..< input.int(in: 0 ... 14)).map { _ in pieces[input.int(below: pieces.count)] }.joined()
            checkAnyValue(fieldValue, base: base, baseText: baseText)
        case 1:
            let fieldValue = spelled(&input)
            checkAnyValue(fieldValue, base: base, baseText: baseText)
        default:
            var bytes = Array(spelled(&input).utf8)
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
            checkAnyValue(String(decoding: bytes, as: UTF8.self), base: base, baseText: baseText)
        }
    }

    /// Checks every property of `fieldValue` against the reference.
    static func checkAnyValue(_ fieldValue: String, base: URL, baseText: String) {
        // The same value as bytes through HTTPFields, as UTF-8 and with each character from
        // U+0080 through U+00FF as one byte, so it isn't UTF-8 (RFC 9110 §5.5).
        checkFieldBytes(WebLinks.self, Array(fieldValue.utf8), context: base)
        checkFieldBytes(WebLinks.self, isoLatin1Spelling(fieldValue), context: base)
        let actual = try? WebLinks(fieldValue, context: base)
        let expected = Reference.links(fieldValue, base: baseText)
        check(actual.map { $0.links.map(Reference.Link.init) } == expected, "WebLinks(\(fieldValue.debugDescription)) against \(baseText) is \(String(describing: actual.map { $0.links.map(Reference.Link.init) })), the reference read \(String(describing: expected))")
        guard let actual else { return }

        let snapshot = actual
        let reparsed = try? WebLinks(actual.fieldValue, context: base)
        check(reparsed == actual && reparsed?.fieldValue == actual.fieldValue, "\(fieldValue.debugDescription) serialized as \(actual.fieldValue.debugDescription), which parsed as \(String(describing: reparsed))")
        check(snapshot == actual, "a copy of \(fieldValue.debugDescription)'s links changed")

        for link in actual.links {
            // RFC 8288 §3.4.2: a name's lookup is its name* decoded when that decodes, else its
            // plain value. The decoding is the code under test, so the model checks the outcome's
            // shape: no name* gives the plain value; one gives either the plain value or text that
            // was decoded from it.
            for attribute in link.targetAttributes where !attribute.name.hasSuffix("*") {
                let name = attribute.name.lowercased()
                let plain = link.targetAttributes.first { $0.name.lowercased() == name }?.value
                let starred = link.targetAttributes.first { $0.name.lowercased() == name + "*" }?.value
                let lookup = link[targetAttribute: attribute.name.uppercased()]
                if let starred {
                    check(lookup == plain || (lookup != nil && starred.contains("'")), "\(fieldValue.debugDescription): [targetAttribute: \(name)] is \(String(describing: lookup)), with \(name)*=\(starred) and \(name)=\(String(describing: plain))")
                } else {
                    check(lookup == plain, "\(fieldValue.debugDescription): [targetAttribute: \(name)] is \(String(describing: lookup)), not \(String(describing: plain))")
                }
                check(link[targetAttribute: name + "*"] == starred, "\(fieldValue.debugDescription): [targetAttribute: \(name)*] is not the value as written")
            }
            // RFC 8288 §3.4.1: type is RFC 6838 §4.2's type-name "/" subtype-name, and each hreflang
            // a Language-Tag, checked here through LanguageTag(subtags:), which doesn't use the parser.
            let typeValue = link.targetAttributes.first { $0.name.lowercased() == "type" }?.value
            let expectedType = typeValue.flatMap { (value: String) -> MediaType? in
                guard value.wholeMatch(of: Reference.restrictedMediaTypePattern) != nil else { return nil }
                let parts = value.split(separator: "/")
                return try? MediaType(type: String(parts[0]), subtype: String(parts[1]))
            }
            check(link.type == expectedType, "\(fieldValue.debugDescription): type is \(String(describing: link.type)), not \(String(describing: expectedType))")
            let expectedLanguages = link.targetAttributes.filter { $0.name.lowercased() == "hreflang" }.compactMap { try? LanguageTag(subtags: $0.value.split(separator: "-", omittingEmptySubsequences: false).map(String.init)) }
            check(link.hreflangs == expectedLanguages, "\(fieldValue.debugDescription): hreflangs are \(link.hreflangs), not \(expectedLanguages)")
            for relationType in link.relationTypes {
                let expectedURL = actual.links.first { $0.anchor == nil && $0.relationTypes.contains { $0.name.lowercased() == relationType.name.lowercased() } }?.target
                check(actual.url(for: relationType) == expectedURL, "\(fieldValue.debugDescription): url(for: \(relationType.name)) is \(String(describing: actual.url(for: relationType)))")
                for other in actual.links.flatMap(\.relationTypes) {
                    let expectedEqual = relationType.name.lowercased() == other.name.lowercased()
                    check((relationType == other) == expectedEqual, "\(relationType.name) == \(other.name) is \(relationType == other)")
                    if expectedEqual {
                        check(relationType.hashValue == other.hashValue, "\(relationType.name) and \(other.name) are equal but hash differently")
                    }
                }
            }
        }
        for reference in actual.links.map(\.targetReference) + actual.links.compactMap(\.anchorReference) {
            let location = try? Location(reference, context: base)
            let expectedURL = Reference.resolve(reference, base: baseText)
            check(location?.url.absoluteString == expectedURL, "Location(\(reference.debugDescription)) against \(baseText) is \(String(describing: location)), the reference read \(String(describing: expectedURL))")
        }
    }

    /// A list of up to four links spelled as the input picks: references from pieces, relation
    /// types and attributes from short lists, with whitespace, case, quoting and empty elements.
    static func spelled(_ input: inout FuzzInput) -> String {
        func whitespace() -> String { ["", "", " ", "\t", " \t "][input.int(below: 5)] }
        func emptyElements() -> String { (0 ..< input.int(below: 3)).map { _ in whitespace() + "," }.joined() }
        // A piece past the list's end is an authority holding an IP-literal strung from pieces, so
        // the reference's IPv6address check meets every shape of one.
        func ipLiteral() -> String { "//[" + (0 ..< input.int(in: 0 ... 10)).map { _ in ipv6Pieces[input.int(below: ipv6Pieces.count)] }.joined() + "]" }
        func reference() -> String {
            (0 ..< input.int(in: 0 ... 4)).map { _ in
                let index = input.int(below: referencePieces.count + 2)
                return index < referencePieces.count ? referencePieces[index] : ipLiteral()
            }.joined()
        }
        func value(_ text: String) -> String {
            let isToken = !text.isEmpty && text.utf8.allSatisfy(\.isTokenCharacter)
            guard !isToken || input.int(below: 2) == 0 else { return text }
            // Any byte may be a quoted-pair; `"` and `\` must be.
            return "\"" + text.map { character in
                character == "\"" || character == "\\" || input.int(below: 4) == 0 ? "\\\(character)" : "\(character)"
            }.joined() + "\""
        }
        func name(_ text: String) -> String {
            String(text.map { input.int(below: 3) == 0 ? Character($0.uppercased()) : $0 })
        }
        func parameter(_ parameterName: String, _ parameterValue: String) -> String {
            whitespace() + ";" + whitespace() + name(parameterName) + whitespace() + "=" + whitespace() + value(parameterValue)
        }
        var text = whitespace() + emptyElements()
        for index in 0 ..< input.int(in: 0 ... 4) {
            if index > 0 { text += whitespace() + "," + emptyElements() }
            text += whitespace() + "<" + reference() + ">"
            var parameters: [String] = []
            if input.int(below: 8) != 0 {
                let relation = (0 ..< input.int(in: 1 ... 3)).map { _ in relationNames[input.int(below: relationNames.count)] }.joined(separator: " ")
                parameters.append(parameter("rel", relation))
            }
            if input.int(below: 4) == 0 { parameters.append(parameter("anchor", reference())) }
            for _ in 0 ..< input.int(in: 0 ... 3) {
                parameters.append(parameter(attributeNames[input.int(below: attributeNames.count)], attributeValues[input.int(below: attributeValues.count)]))
            }
            if input.int(below: 6) == 0 { parameters.append(whitespace() + ";" + whitespace() + name("crossorigin")) }
            // Shuffled by the input, so `rel` comes anywhere, and a second one sometimes.
            for _ in 0 ..< parameters.count where parameters.count > 1 {
                parameters.swapAt(input.int(below: parameters.count), input.int(below: parameters.count))
            }
            text += parameters.joined()
        }
        return text + emptyElements() + whitespace()
    }
}

extension UInt8 {
    /// Whether the byte is a tchar (RFC 9110 §5.6.2), written out independently of the library.
    var isTokenCharacter: Bool {
        (0x30 ... 0x39).contains(self) || (0x41 ... 0x5A).contains(self) || (0x61 ... 0x7A).contains(self) || "!#$%&'*+-.^_`|~".utf8.contains(self)
    }
}

/// The naive reference: links read with regular expressions transliterated from the ABNF, and
/// references checked and resolved as RFC 3986 writes it.
enum Reference {
    /// A link as plain parts: references as written, relation types lowercased, attributes as
    /// `name=value` with names lowercased, and the resolved URLs as text.
    struct Link: Equatable, CustomStringConvertible {
        let targetReference: String
        let target: String
        let relationTypes: [String]
        let anchorReference: String?
        let anchor: String?
        let attributes: [String]

        init(targetReference: String, target: String, relationTypes: [String], anchorReference: String?, anchor: String?, attributes: [String]) {
            self.targetReference = targetReference
            self.target = target
            self.relationTypes = relationTypes
            self.anchorReference = anchorReference
            self.anchor = anchor
            self.attributes = attributes
        }

        init(_ link: WebLink) {
            self.init(
                targetReference: link.targetReference,
                target: link.target.absoluteString,
                relationTypes: link.relationTypes.map { $0.name.lowercased() },
                anchorReference: link.anchorReference,
                anchor: link.anchor?.absoluteString,
                attributes: link.targetAttributes.map { "\($0.name.lowercased())=\($0.value)" }
            )
        }

        static func == (lhs: Self, rhs: Self) -> Bool {
            Array(lhs.targetReference.utf8) == Array(rhs.targetReference.utf8) && lhs.target == rhs.target && lhs.relationTypes == rhs.relationTypes
                && lhs.anchorReference.map { Array($0.utf8) } == rhs.anchorReference.map { Array($0.utf8) } && lhs.anchor == rhs.anchor
                && lhs.attributes.map { Array($0.utf8) } == rhs.attributes.map { Array($0.utf8) }
        }

        var description: String {
            "<\(targetReference)> \(target) rel=\(relationTypes) anchor=\(String(describing: anchorReference)) \(String(describing: anchor)) \(attributes)"
        }
    }

    // RFC 9110 §5.6.2 token, §5.6.3 OWS (BWS is OWS), §5.6.4 quoted-string with obs-text as any
    // scalar past ASCII; RFC 8288 §3's link-value and link-param. Possessive quantifiers, as
    // nothing after a run can start with what the run reads. The list form is the one
    // FuzzEntityTag uses: any spaces, tabs and commas before the first link and after the last,
    // and between two a run of them holding at least one comma.
    static let ows = #"[ \t]*+"#
    static let separators = #"[ \t,]*+"#
    static let token = #"[!#$%&'*+\-.^_`|~0-9A-Za-z]++"#
    static let quotedString = #""(?:[\t \x{21}\x{23}-\x{5B}\x{5D}-\x{7E}\x{80}-\x{10FFFF}]|\\[\t \x{21}-\x{7E}\x{80}-\x{10FFFF}])*+""#
    static let parameterRule = "\(ows);\(ows)(\(token))\(ows)(?:=\(ows)(\(token)|\(quotedString)))?"
    static let linkRule = "<([^>]*+)>((?:\(parameterRule))*+)"
    static let listRule = "\(separators)(?:\(linkRule)(?:\(ows),\(separators)\(linkRule))*+)?\(separators)"
    // Compiled once, as compiling them for every input slows the run a hundredfold. Regex isn't
    // Sendable; libFuzzer calls the target on one thread.
    // The patterns are literals that compile, so the force unwraps can't fire.
    nonisolated(unsafe) static let listPattern = try! Regex(listRule).matchingSemantics(.unicodeScalar)
    nonisolated(unsafe) static let linkPattern = try! Regex(linkRule).matchingSemantics(.unicodeScalar)
    nonisolated(unsafe) static let parameterPattern = try! Regex(parameterRule).matchingSemantics(.unicodeScalar)
    nonisolated(unsafe) static let restrictedMediaTypePattern = try! Regex(#"[A-Za-z0-9][A-Za-z0-9!#$&\-^_.+]{0,126}/[A-Za-z0-9][A-Za-z0-9!#$&\-^_.+]{0,126}"#)
    nonisolated(unsafe) static let quotedPairPattern = try! Regex(#"\\(.)"#).matchingSemantics(.unicodeScalar)

    /// Reads `fieldValue` as `#link-value`, or gives `nil` when it is not one.
    static func links(_ fieldValue: String, base: String) -> [Link]? {
        guard (try? listPattern.wholeMatch(in: fieldValue)) != nil else { return nil }
        var links: [Link] = []
        // In a value the whole pattern accepts, the links are the pattern's matches from the
        // left: between two only separators come, and each match reads its quoted strings whole.
        for match in fieldValue.matches(of: linkPattern) {
            let targetReference = String(match.output[1].substring ?? "")
            guard let target = resolve(targetReference, base: base) else { return nil }
            var relationTypes: [String]?
            var anchorReference: String?
            var anchor: String?
            var attributes: [String] = []
            for parameter in String(match.output[2].substring ?? "").matches(of: parameterPattern) {
                let name = String(parameter.output[1].substring ?? "").lowercased()
                var value = String(parameter.output[2].substring ?? "")
                if value.hasPrefix("\"") {
                    value = String(value.dropFirst().dropLast()).replacing(quotedPairPattern) { String($0.output[1].substring ?? "") }
                }
                switch name {
                case "rel":
                    guard relationTypes == nil else { continue }
                    let names = value.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
                    guard !names.isEmpty, !value.hasPrefix(" "), !value.hasSuffix(" "), names.allSatisfy(isRelationType) else { return nil }
                    relationTypes = names.map { $0.lowercased() }
                case "anchor":
                    guard anchorReference == nil else { continue }
                    guard let resolved = resolve(value, base: base) else { return nil }
                    anchorReference = value
                    anchor = resolved
                case "media", "title", "title*", "type":
                    guard !attributes.contains(where: { $0.hasPrefix(name + "=") }) else { continue }
                    attributes.append(name + "=" + value)
                default:
                    attributes.append(name + "=" + value)
                }
            }
            guard let relationTypes else { return nil }
            links.append(Link(targetReference: targetReference, target: target, relationTypes: relationTypes, anchorReference: anchorReference, anchor: anchor, attributes: attributes))
        }
        return links
    }

    /// Whether `name` is RFC 8288 §3.3's reg-rel-type in any case, or a URI.
    static func isRelationType(_ name: String) -> Bool {
        if (try? registeredRelationTypePattern.wholeMatch(in: name)) != nil { return true }
        return Components(name).map { $0.scheme != nil } ?? false
    }

    nonisolated(unsafe) static let registeredRelationTypePattern = try! Regex("[A-Za-z][A-Za-z0-9.\\-]*+")

    // RFC 3986 Appendix A, a component at a time.
    static let unreserved = #"A-Za-z0-9\-._~"#
    static let subDelimiters = #"!$&'()*+,;="#
    static let percentEncoded = "%[0-9A-Fa-f]{2}"
    static let pathCharacters = "(?:[\(unreserved)\(subDelimiters):@/]|\(percentEncoded))*+"
    static let queryCharacters = "(?:[\(unreserved)\(subDelimiters):@/?]|\(percentEncoded))*+"
    static let userinfo = "(?:[\(unreserved)\(subDelimiters):]|\(percentEncoded))*+"
    static let registeredName = "(?:[\(unreserved)\(subDelimiters)]|\(percentEncoded))*+"
    nonisolated(unsafe) static let schemePattern = try! Regex("[A-Za-z][A-Za-z0-9+\\-.]*+")
    nonisolated(unsafe) static let pathPattern = try! Regex(pathCharacters)
    nonisolated(unsafe) static let queryPattern = try! Regex(queryCharacters)
    nonisolated(unsafe) static let authorityPattern = try! Regex("(?:\(userinfo)@)?(\\[[^\\]]*+\\]|\(registeredName))(?::[0-9]*+)?")
    nonisolated(unsafe) static let futurePattern = try! Regex("[vV][0-9A-Fa-f]++\\.[\(unreserved)\(subDelimiters):]++")

    /// A URI-reference's components, split as RFC 3986 Appendix B does and each checked against
    /// RFC 3986's ABNF, or `nil` when the text is not a URI-reference.
    struct Components {
        var scheme: String?
        var authority: String?
        var path: String
        var query: String?
        var fragment: String?

        init(path: String) {
            self.path = path
        }

        init?(_ text: String) {
            guard text.unicodeScalars.allSatisfy(\.isASCII) else { return nil }
            var rest = Substring(text)
            if let colon = rest.firstIndex(of: ":"), !rest[..<colon].isEmpty, !rest[..<colon].contains(where: { "/?#".contains($0) }) {
                scheme = String(rest[..<colon])
                rest = rest[rest.index(after: colon)...]
            }
            if let hash = rest.firstIndex(of: "#") {
                fragment = String(rest[rest.index(after: hash)...])
                rest = rest[..<hash]
            }
            if let question = rest.firstIndex(of: "?") {
                query = String(rest[rest.index(after: question)...])
                rest = rest[..<question]
            }
            if rest.hasPrefix("//") {
                let afterSlashes = rest.dropFirst(2)
                let end = afterSlashes.firstIndex(of: "/") ?? afterSlashes.endIndex
                authority = String(afterSlashes[..<end])
                rest = afterSlashes[end...]
            }
            path = String(rest)
            if let scheme, (try? Reference.schemePattern.wholeMatch(in: scheme)) == nil { return nil }
            if let authority {
                guard let match = try? Reference.authorityPattern.wholeMatch(in: authority) else { return nil }
                // Foundation refuses a userinfo with more than one colon, which RFC 3986 §3.2.1
                // allows; the library reads references with Foundation, so the reference does
                // too. In an http or https reference any userinfo is an error anyway.
                if let at = authority.firstIndex(of: "@"), authority[..<at].count(where: { $0 == ":" }) > 1 { return nil }
                let host = String(match.output[1].substring ?? "")
                if host.hasPrefix("[") {
                    let literal = String(host.dropFirst().dropLast())
                    guard Reference.isIPv6Address(literal) || (try? Reference.futurePattern.wholeMatch(in: literal)) != nil else { return nil }
                }
            }
            guard (try? Reference.pathPattern.wholeMatch(in: path)) != nil else { return nil }
            // path-noscheme: a relative reference's first segment holds no colon (§4.2).
            if scheme == nil, authority == nil, path.prefix { $0 != "/" }.contains(":") { return nil }
            if let query, (try? Reference.queryPattern.wholeMatch(in: query)) == nil { return nil }
            if let fragment, (try? Reference.queryPattern.wholeMatch(in: fragment)) == nil { return nil }
        }
    }

    /// Whether `text` is an IPv6address (RFC 3986 §3.2.2): eight pieces of one to four
    /// hexadecimal digits separated by colons, the last two of which may be an IPv4address, with
    /// one `::` standing for one or more zero pieces.
    static func isIPv6Address(_ text: String) -> Bool {
        func pieces(_ part: Substring, allowingIPv4: Bool) -> Int? {
            guard !part.isEmpty else { return 0 }
            let groups = part.split(separator: ":", omittingEmptySubsequences: false)
            var count = 0
            for (index, group) in groups.enumerated() {
                if allowingIPv4, index == groups.count - 1, group.contains(".") {
                    let octets = group.split(separator: ".", omittingEmptySubsequences: false)
                    guard octets.count == 4, octets.allSatisfy({ octet in
                        !octet.isEmpty && octet.count <= 3 && octet.allSatisfy(\.isASCIIDigit) && (octet == "0" || octet.first != "0") && (Int(octet) ?? 256) <= 255
                    }) else { return nil }
                    count += 2
                } else {
                    guard (1 ... 4).contains(group.count), group.allSatisfy(\.isHexDigit) else { return nil }
                    count += 1
                }
            }
            return count
        }
        let halves = text.components(separatedBy: "::")
        switch halves.count {
        case 1:
            return pieces(Substring(text), allowingIPv4: true) == 8
        case 2:
            guard let left = pieces(Substring(halves[0]), allowingIPv4: false), let right = pieces(Substring(halves[1]), allowingIPv4: true) else { return false }
            return left + right <= 7
        default:
            return false
        }
    }

    /// The URL `reference` resolves to against `base` as text, by RFC 3986 §5.2.2 to §5.3, or
    /// `nil` when `reference` is not a URI-reference.
    ///
    /// RFC 3986 §5.2.2 transliterated: a reference with a scheme, or with an authority, keeps
    /// its parts but has its path's dot segments removed, the latter taking the base's scheme.
    /// One whose authority has a userinfo is `nil` when the URL is `http` or `https`, as RFC 9110
    /// §4.2.4 makes that an error, and so is an `http` or `https` URL with an empty host
    /// (§4.2.1, §4.2.2).
    /// The host of an `authority`, without its userinfo and port (RFC 3986 §3.2).
    static func host(of authority: String) -> Substring {
        let afterUserinfo = authority.lastIndex(of: "@").map { authority[authority.index(after: $0)...] } ?? authority[...]
        if afterUserinfo.hasPrefix("[") {
            return afterUserinfo.firstIndex(of: "]").map { afterUserinfo[...$0] } ?? afterUserinfo
        }
        return afterUserinfo.firstIndex(of: ":").map { afterUserinfo[..<$0] } ?? afterUserinfo
    }

    static func resolve(_ reference: String, base: String) -> String? {
        guard let r = Components(reference), let b = Components(base) else { return nil }
        let scheme = (r.scheme ?? b.scheme)?.lowercased()
        if r.authority?.contains("@") == true, scheme == "http" || scheme == "https" { return nil }
        // RFC 9110 §4.2.1, §4.2.2: an http or https URI with an empty host is rejected, whichever
        // of the reference and the base gives the authority, and so is one with none.
        if scheme == "http" || scheme == "https" {
            let authority = r.scheme != nil || r.authority != nil ? r.authority : b.authority
            guard let authority, !host(of: authority).isEmpty else { return nil }
        }
        var t = Components(path: "")
        t.scheme = b.scheme
        t.authority = b.authority
        if r.scheme != nil || r.authority != nil {
            t.scheme = r.scheme ?? b.scheme
            t.authority = r.authority
            t.path = removeDotSegments(r.path)
            t.query = r.query
        } else if r.path.isEmpty {
            t.path = b.path
            t.query = r.query ?? b.query
        } else {
            if r.path.hasPrefix("/") {
                t.path = removeDotSegments(r.path)
            } else if b.authority != nil, b.path.isEmpty {
                t.path = removeDotSegments("/" + r.path)
            } else {
                let directory = b.path.lastIndex(of: "/").map { String(b.path[...$0]) } ?? ""
                t.path = removeDotSegments(directory + r.path)
            }
            t.query = r.query
        }
        // A path starting with `//` without an authority would read as one (RFC 3986 §3.3), so
        // `/.` stays in front of it.
        if t.authority == nil, t.path.hasPrefix("//") { t.path = "/." + t.path }
        t.fragment = r.fragment
        var result = ""
        if let scheme = t.scheme { result += scheme + ":" }
        if let authority = t.authority { result += "//" + authority }
        result += t.path
        if let query = t.query { result += "?" + query }
        if let fragment = t.fragment { result += "#" + fragment }
        return result
    }

    /// RFC 3986 §5.2.4's remove_dot_segments, step by step.
    static func removeDotSegments(_ path: String) -> String {
        var input = Substring(path)
        var output = ""
        func removeLastSegment() {
            output = output.lastIndex(of: "/").map { String(output[..<$0]) } ?? ""
        }
        while !input.isEmpty {
            if input.hasPrefix("../") {
                input = input.dropFirst(3)
            } else if input.hasPrefix("./") {
                input = input.dropFirst(2)
            } else if input.hasPrefix("/./") {
                input = input.dropFirst(2)
            } else if input == "/." {
                input = "/"
            } else if input.hasPrefix("/../") {
                input = input.dropFirst(3)
                removeLastSegment()
            } else if input == "/.." {
                input = "/"
                removeLastSegment()
            } else if input == "." || input == ".." {
                input = ""
            } else {
                let searchStart = input.first == "/" ? input.index(after: input.startIndex) : input.startIndex
                let end = input[searchStart...].firstIndex(of: "/") ?? input.endIndex
                output += input[..<end]
                input = input[end...]
            }
        }
        return output
    }
}

extension Character {
    fileprivate var isASCIIDigit: Bool { isASCII && isNumber }
}
