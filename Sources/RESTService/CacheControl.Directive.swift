import HTTPTypes

extension CacheControl {
    /// A cache directive (RFC 9111 §5.2): one of the request directives of §5.2.1, one of the
    /// response directives of §5.2.2, or an extension.
    ///
    /// Request and response directives share the type, as `max-age`, `no-cache`, `no-store` and
    /// `no-transform` are defined for both. Each case says which messages its directive belongs
    /// in; the type doesn't stop one being sent in the other, as a directive's presence in a
    /// request says nothing about the response (§5.2).
    ///
    /// A directive whose name RFC 9111 doesn't define is an ``extension(_:)``, kept so it is sent
    /// on unchanged: a cache must ignore a directive it doesn't recognize (§5.2.3), and a proxy
    /// must pass every directive through (§5.2). So is one RFC 9111 defines but with an argument
    /// its definition doesn't allow, such as `max-age=soon`, `max-age` with no argument, or
    /// `no-store=1` (§5.2: "no argument is defined (nor allowed) unless stated otherwise"). Reading
    /// such a directive as its case would make up an argument, and failing the whole field would
    /// lose the directives beside it, such as a `no-store`. RFC 9111 §4.2.1 encourages a cache to
    /// treat a response whose `max-age` is invalid as stale, which it can do by finding an
    /// extension with that name.
    ///
    /// Delta-seconds (§1.2.2) is a number of seconds. A parsed one is at most 2147483648
    /// (2^31), and a larger one built here is sent as it is, which a recipient reads as 2^31.
    ///
    /// Equality follows RFC 9111: names compare case-insensitively (§5.2), as parsing reads any
    /// case of a defined name as its case, and so do field names (§5.2.2.4, §5.2.2.7), which keep
    /// their order.
    public enum Directive: Hashable, Sendable {
        /// `max-age`, in a request (§5.2.1.1) or a response (§5.2.2.1): in a request, the client
        /// prefers a response no older than this many seconds; in a response, it is stale once
        /// older than this.
        case maxAge(UInt64)
        /// `max-stale`, a request directive (§5.2.1.2): the client accepts a stale response,
        /// stale by no more than this many seconds, or by any amount when `nil`.
        case maxStale(UInt64? = nil)
        /// `min-fresh`, a request directive (§5.2.1.3): the client wants a response that stays
        /// fresh for at least this many more seconds.
        case minFresh(UInt64)
        /// `no-cache`, in a request (§5.2.1.4) or a response (§5.2.2.4). In a request, and
        /// unqualified (no field names) in a response, a stored response must be validated with
        /// the origin before it is used. Qualified with field names, which only a response
        /// takes, a stored response may be used without those fields.
        ///
        /// No field names, the default, is the unqualified form. A parsed `no-cache=""`, an empty
        /// list, is the unqualified form too: the qualified form lists one or more field names,
        /// and the unqualified one is the more restrictive reading (§4.2.1).
        case noCache(fieldNames: [HTTPField.Name] = [])
        /// `no-store`, in a request (§5.2.1.5) or a response (§5.2.2.5): a cache must not store
        /// any part of the request or its response.
        case noStore
        /// `no-transform`, in a request (§5.2.1.6) or a response (§5.2.2.6): an intermediary must
        /// not transform the content (RFC 9110 §7.7).
        case noTransform
        /// `only-if-cached`, a request directive (§5.2.1.7): the client wants only a stored
        /// response, or a 504 Gateway Timeout.
        case onlyIfCached
        /// `must-revalidate`, a response directive (§5.2.2.2): once stale, a cache must not reuse
        /// the response without validating it with the origin.
        case mustRevalidate
        /// `must-understand`, a response directive (§5.2.2.3): only a cache that understands the
        /// requirements of the response's status code may store it. A response with it should
        /// also carry ``noStore``.
        case mustUnderstand
        /// `private`, a response directive (§5.2.2.7). Unqualified (no field names, the default),
        /// a shared cache must not store the response, while a private cache may. Qualified, a
        /// shared cache must not store only the listed fields.
        ///
        /// A parsed `private=""`, an empty list, is the unqualified form, as with ``noCache(fieldNames:)``.
        case `private`(fieldNames: [HTTPField.Name] = [])
        /// `proxy-revalidate`, a response directive (§5.2.2.8): ``mustRevalidate`` for shared
        /// caches only.
        case proxyRevalidate
        /// `public`, a response directive (§5.2.2.9): a cache may store the response even if it
        /// would otherwise be prohibited.
        case `public`
        /// `s-maxage`, a response directive (§5.2.2.10): for a shared cache, this many seconds
        /// overrides ``maxAge(_:)`` and `Expires`, and a stale response must be revalidated.
        case sMaxAge(UInt64)
        /// A directive RFC 9111 doesn't define (§5.2.3), or one it defines with an argument its
        /// definition doesn't allow.
        case `extension`(Extension)
    }
}

extension CacheControl.Directive {
    /// A directive's argument as it was received: its text, without quotes when it was a
    /// quoted-string, and which form it came in.
    struct Argument {
        let value: String
        let isQuoted: Bool
    }

    /// The directive `name` with `argument` reads as: the case RFC 9111 defines for it when the
    /// argument is one its definition allows, and an extension otherwise.
    ///
    /// - Parameters:
    ///   - name: A token, in any case.
    ///   - argument: The argument, or `nil` for none.
    init(name: String, argument: Argument?) {
        self = Self.defined(name: name, argument: argument)
            ?? .extension(CacheControl.Extension(uncheckedName: name, argument: argument))
    }

    /// The defined directive `name` with `argument` reads as, or `nil` when RFC 9111 defines none
    /// by that name or its argument is not one the definition allows.
    static func defined(name: String, argument: Argument?) -> Self? {
        switch name.asciiLowercased {
        case "max-age": argument?.deltaSeconds.map(Self.maxAge)
        case "max-stale":
            if let argument {
                argument.deltaSeconds.map(Self.maxStale)
            } else {
                .maxStale(nil)
            }
        case "min-fresh": argument?.deltaSeconds.map(Self.minFresh)
        case "s-maxage": argument?.deltaSeconds.map(Self.sMaxAge)
        case "no-cache": argument.fieldNames.map { .noCache(fieldNames: $0) }
        case "private": argument.fieldNames.map { .private(fieldNames: $0) }
        case "no-store": argument == nil ? .noStore : nil
        case "no-transform": argument == nil ? .noTransform : nil
        case "only-if-cached": argument == nil ? .onlyIfCached : nil
        case "must-revalidate": argument == nil ? .mustRevalidate : nil
        case "must-understand": argument == nil ? .mustUnderstand : nil
        case "proxy-revalidate": argument == nil ? .proxyRevalidate : nil
        case "public": argument == nil ? .public : nil
        default: nil
        }
    }

    /// The directive as it is sent.
    ///
    /// A defined directive's name is in lowercase, as RFC 9111 spells it. Delta-seconds is sent in
    /// the token form, as §5.2.1.1, §5.2.1.2, §5.2.1.3, §5.2.2.1 and §5.2.2.10 require. Field names
    /// are sent in a quoted-string, separated by a comma and a space, as §5.2.2.4 and §5.2.2.7
    /// have a sender do even for one name; no field names sends the unqualified form. An extension
    /// is sent as ``CacheControl/Extension`` describes.
    var fieldValue: String {
        switch self {
        case .maxAge(let seconds): "max-age=\(seconds)"
        case .maxStale(let seconds): seconds.map { "max-stale=\($0)" } ?? "max-stale"
        case .minFresh(let seconds): "min-fresh=\(seconds)"
        case .noCache(let fieldNames): fieldNames.qualifying("no-cache")
        case .noStore: "no-store"
        case .noTransform: "no-transform"
        case .onlyIfCached: "only-if-cached"
        case .mustRevalidate: "must-revalidate"
        case .mustUnderstand: "must-understand"
        case .private(let fieldNames): fieldNames.qualifying("private")
        case .proxyRevalidate: "proxy-revalidate"
        case .public: "public"
        case .sMaxAge(let seconds): "s-maxage=\(seconds)"
        case .extension(let directive): directive.fieldValue
        }
    }
}

extension CacheControl.Directive.Argument {
    /// The argument read as delta-seconds (RFC 9111 §1.2.2), clamped to 2^31, or `nil` when it is
    /// not one.
    fileprivate var deltaSeconds: UInt64? {
        UInt64(deltaSeconds: value.utf8)
    }
}

extension CacheControl.Directive.Argument? {
    /// The field names of `no-cache` or `private`: none for no argument, the list `#field-name`
    /// (RFC 9111 §5.2.2.4, §5.2.2.7) for one, or `nil` when the argument is not that list.
    ///
    /// The list is read as RFC 9110 §5.6.1.2 has a recipient read one, with optional whitespace
    /// around each comma and empty elements skipped, inside the argument's quotes or as one token.
    fileprivate var fieldNames: [HTTPField.Name]? {
        guard let argument = self else { return [] }
        var scanner = FieldValueScanner(Array(argument.value.utf8))
        return try? scanner.fieldNames()
    }
}

extension FieldValueScanner {
    /// Reads `#field-name` (RFC 9110 §5.1, §5.6.1.2) to the end of the bytes, with OWS around it.
    fileprivate mutating func fieldNames() throws(Mismatch) -> [HTTPField.Name] {
        var fieldNames: [HTTPField.Name] = []
        while true {
            skipOptionalWhitespace()
            guard let next = peek else { break }
            if next == .comma {
                advance()
                continue
            }
            // A field-name is a token, and HTTPField.Name accepts every token.
            guard let fieldName = HTTPField.Name(try token()) else { throw Mismatch() }
            fieldNames.append(fieldName)
            skipOptionalWhitespace()
            guard !isAtEnd else { break }
            try expect(.comma)
        }
        return fieldNames
    }
}

extension [HTTPField.Name] {
    /// `directive` qualified with these field names in a quoted-string, or unqualified when there
    /// are none.
    fileprivate func qualifying(_ directive: String) -> String {
        isEmpty ? directive : "\(directive)=\(map(\.rawName).joined(separator: ", ").quotedString)"
    }
}

extension UInt8 {
    fileprivate static let comma: UInt8 = 0x2C
}
