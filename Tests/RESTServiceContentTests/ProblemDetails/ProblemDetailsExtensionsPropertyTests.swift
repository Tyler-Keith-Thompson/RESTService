// Property tests of ProblemDetails.extensions(as:decoder:): an object holding RFC 9457's
// out-of-credit extension members beside any set of standard members, each absent, of the type
// RFC 9457 §3.1 gives it or of another JSON type, in any order and spacing, decodes its extension
// members into a caller's type as the model built them.
// propertyCheck draws only each case's seed, with the generator's raw next(); the case's values
// come from a SwiftPRNG generator with that seed through its platform-stable draws, so a failure's
// reported input is a seed that reproduces it on every platform and Swift release, with `seeds`
// set to `Gen<UInt64>.always(<seed>)`.

import Foundation
import Generators
import HTTPTypes
import PropertyBased
import RESTService
import RESTServiceContent
import RESTServiceTestSupport
import Sampling
import Testing

@Suite("ProblemDetails.extensions(as:decoder:): properties")
struct ProblemDetailsExtensionsPropertyTests {
    /// JSON values a standard member may hold: of the type §3.1 gives it or of another.
    static let values = [#""https://example.com/probs/out-of-credit""#, #""Not Found""#, "404", "4.04e2", "true", "null", "[]", "{}", #"{"type":"x"}"#]
    static let spaces = ["", " ", "\n", "\t", "\r\n  "]
    static let names = ["type", "title", "status", "detail", "instance"]

    /// Extension members, which every object below carries: RFC 9457's out-of-credit ones.
    struct OutOfCredit: Decodable, Equatable {
        let balance: Int?
        let accounts: [String]?
    }

    @Test("Extension members beside any set of standard members decode into a caller's type", .tags(.randomized))
    func extensionsDecode() async {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 1000, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            // Per standard member: 0 absent, then the index of its value plus one.
            let choice = (0 ..< 5).map { _ in generator.integer(in: 0 ... Self.values.count) }
            let order = (0 ..< 7).map { _ in generator.integer(in: 0 ... 1000) }
            let space = (0 ..< 16).map { _ in generator.integer(in: 0 ..< Self.spaces.count) }
            let balance = generator.integer(in: 0 ... 40)
            var members: [(name: String, json: String)] = []
            for (index, name) in Self.names.enumerated() where choice[index] > 0 {
                members.append((name, Self.values[choice[index] - 1]))
            }
            let expected = OutOfCredit(balance: balance, accounts: ["/account/\(balance)"])
            members.append(("balance", "\(balance)"))
            members.append(("accounts", #"["/account/\#(balance)"]"#))
            // Members in an order the input picks; RFC 8259 §4 gives order no meaning.
            let ordered = members.enumerated().sorted { (order[$0.offset], $0.offset) < (order[$1.offset], $1.offset) }.map(\.element)
            func gap(_ index: Int) -> String { Self.spaces[space[index % space.count]] }
            let text = gap(0) + "{" + ordered.enumerated().map { index, member in
                gap(index + 1) + "\"\(member.name)\"" + gap(index + 2) + ":" + gap(index + 3) + member.json + gap(index + 4)
            }.joined(separator: ",") + "}" + gap(15)
            let url = try #require(URL(string: "https://api.example.org/foo/bar/123"))
            let response = HTTPResponse(status: .badRequest, headerFields: [.contentType: "application/problem+json"])
            let sut = try #require(try ProblemDetails(data: Data(text.utf8), response: response, context: url))

            let actual = try sut.extensions(as: OutOfCredit.self)

            #expect(actual == expected, "\(text)")
        }
    }
}
