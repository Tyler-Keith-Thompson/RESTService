// Property tests of ProblemDetails: an object built from any set of members, each absent, of the
// type RFC 9457 §3.1 gives it or of another JSON type, in any order and spacing and beside
// extension members, reads as a naive reference says: a member of the wrong type ignored, `type`
// about:blank unless it is a URI-reference, references resolved by a table worked out by hand
// from RFC 3986 §5.2, and `status` kept only as a whole number from 100 through 599.
// propertyCheck draws only each case's seed, with the generator's raw next(); the case's values
// come from a SwiftPRNG generator with that seed through its platform-stable draws, so a failure's
// reported input is a seed that reproduces it on every platform and Swift release, with `seeds`
// set to `Gen<UInt64>.always(<seed>)`.

import Foundation
import Generators
import HTTPTypes
import PropertyBased
import RESTService
import RESTServiceTestSupport
import Sampling
import Testing

@Suite("ProblemDetails: properties")
struct ProblemDetailsPropertyTests {
    /// The URL every reference below resolves against.
    static let base = "https://api.example.org/foo/bar/123"
    /// Strings a `type` or `instance` may hold, each with the URL it resolves to against
    /// ``base`` (RFC 3986 §5.2), or `nil` when it is not a URI-reference RFC 9457 lets stand.
    static let references: [(json: String, resolved: String?)] = [
        (#""https://example.com/probs/out-of-credit""#, "https://example.com/probs/out-of-credit"),
        (#""/types/123""#, "https://api.example.org/types/123"),
        (#""example-problem""#, "https://api.example.org/foo/bar/example-problem"),
        (#""about:blank""#, "about:blank"),
        (#""tag:example@example.org,2021-09-17:OutOfLuck""#, "tag:example@example.org,2021-09-17:OutOfLuck"),
        (#""?page=2""#, "https://api.example.org/foo/bar/123?page=2"),
        (#""""#, "https://api.example.org/foo/bar/123"),
        (#""https:\/\/example.com\/escaped""#, "https://example.com/escaped"),
        (#""a b""#, nil),
        (#""https://bank.example@evil.example/""#, nil),
    ]
    /// Strings a `title` or `detail` may hold, each with the text it decodes to.
    static let strings: [(json: String, decoded: String)] = [
        (#""""#, ""), (#""Not Found""#, "Not Found"), (#""Café 😀""#, "Café 😀"), (#""a\"b\\c\n""#, "a\"b\\c\n"),
    ]
    /// Numbers a `status` may hold, each with the code it reads as, or `nil` when it is ignored.
    static let numbers: [(json: String, code: Int?)] = [
        ("100", 100), ("404", 404), ("599", 599), ("4.04e2", 404), ("503.0", 503), ("99", nil), ("600", nil), ("-1", nil), ("404.5", nil), ("1e400", nil),
    ]
    /// JSON values of the other types: none of them is a string, and none a number.
    static let otherValues = ["true", "false", "null", "[]", "[1,\"a\"]", "{}", #"{"type":"x"}"#]
    static let spaces = ["", " ", "\n", "\t", "\r\n  "]
    static let names = ["type", "title", "status", "detail", "instance"]

    @Test("Any set of members, of the right type or not, reads as the naive reference says", .tags(.randomized))
    func membersReadAsReference() async {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 1000, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            // Per standard member: 0 absent, then a value of its type, then one of another type.
            let choice = (0 ..< 5).map { _ in generator.integer(in: 0 ... 40) }
            let order = (0 ..< 7).map { _ in generator.integer(in: 0 ... 1000) }
            let space = (0 ..< 16).map { _ in generator.integer(in: 0 ..< Self.spaces.count) }
            let balance = generator.integer(in: 0 ... 40)
            var members: [(name: String, json: String)] = []
            var expected = Reference()
            for (index, name) in Self.names.enumerated() {
                guard let (json, read) = Self.member(name, choice[index]) else { continue }
                members.append((name, json))
                read(&expected)
            }
            members.append(("balance", "\(balance)"))
            members.append(("accounts", #"["/account/\#(balance)"]"#))
            // Members in an order the input picks; RFC 8259 §4 gives order no meaning.
            let ordered = members.enumerated().sorted { (order[$0.offset], $0.offset) < (order[$1.offset], $1.offset) }.map(\.element)
            func gap(_ index: Int) -> String { Self.spaces[space[index % space.count]] }
            let text = gap(0) + "{" + ordered.enumerated().map { index, member in
                gap(index + 1) + "\"\(member.name)\"" + gap(index + 2) + ":" + gap(index + 3) + member.json + gap(index + 4)
            }.joined(separator: ",") + "}" + gap(15)
            let url = try #require(URL(string: Self.base))
            let response = HTTPResponse(status: .badRequest, headerFields: [.contentType: "application/problem+json"])

            let actual = try #require(try ProblemDetails(data: Data(text.utf8), response: response, context: url))

            #expect(actual.type.absoluteString == expected.type, "\(text)")
            #expect(actual.title == expected.title, "\(text)")
            #expect(actual.status?.code == expected.status, "\(text)")
            #expect(actual.detail == expected.detail, "\(text)")
            #expect(actual.instance?.absoluteString == expected.instance, "\(text)")
        }
    }

    @Test("Any Content-Type reads the body exactly when it is application/problem+json, in any case and with any parameters", .tags(.randomized))
    func mediaTypeDecides() async {
        let types = ["application", "APPLICATION", "Application", "text", "applications"]
        let subtypes = ["problem+json", "PROBLEM+JSON", "Problem+Json", "json", "problem+xml", "problem", "x-problem+json"]
        let parameters = ["", "; charset=utf-8", ";charset=UTF-8", "; a=b ;c=\"d\"", " ", ";"]

        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 300, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            let type = generator.integer(in: 0 ..< types.count)
            let subtype = generator.integer(in: 0 ..< subtypes.count)
            let parameter = generator.integer(in: 0 ..< parameters.count)
            let contentType = types[type] + "/" + subtypes[subtype] + parameters[parameter]
            let expected = types[type].lowercased() == "application" && subtypes[subtype].lowercased() == "problem+json"
            let url = try #require(URL(string: Self.base))
            let response = HTTPResponse(status: .badRequest, headerFields: [.contentType: contentType])

            let actual = try ProblemDetails(data: Data(#"{"title":"t"}"#.utf8), response: response, context: url)

            #expect((actual != nil) == expected, "\(contentType)")
        }
    }

    /// What the reference reads: each member as RFC 9457 §3.1 says, `type` defaulting to
    /// about:blank.
    struct Reference {
        var type = "about:blank"
        var title: String?
        var status: Int?
        var detail: String?
        var instance: String?
    }

    /// The JSON value `choice` picks for the member `name`, and what it does to the reference, or
    /// `nil` when the member is absent.
    static func member(_ name: String, _ choice: Int) -> (json: String, read: (inout Reference) -> Void)? {
        guard choice > 0 else { return nil }
        let index = choice - 1
        let isURI = name == "type" || name == "instance"
        let ofItsType = name == "status" ? numbers.count : isURI ? references.count : strings.count
        guard index < ofItsType else {
            // Another type: a string for `status`, a number for the rest, or a value of a third type.
            let others = otherValues + (name == "status" ? [#""404""#] : ["404", "1.5"])
            return (others[(index - ofItsType) % others.count], { _ in })
        }
        switch name {
        case "status": return (numbers[index].json, { $0.status = numbers[index].code })
        case "type": return (references[index].json, { $0.type = references[index].resolved ?? "about:blank" })
        case "instance": return (references[index].json, { $0.instance = references[index].resolved })
        case "title": return (strings[index].json, { $0.title = strings[index].decoded })
        default: return (strings[index].json, { $0.detail = strings[index].decoded })
        }
    }
}
