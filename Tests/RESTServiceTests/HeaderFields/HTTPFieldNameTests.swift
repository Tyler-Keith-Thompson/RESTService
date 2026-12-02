// RFC 9110 §5.1 gives a field name the grammar `field-name = token`, and §5.6.2 makes a token
// `1*tchar`. The client leaves that rule to swift-http-types: a request's fields are an
// `HTTPFields`, whose every field has an `HTTPField.Name`, and `HTTPField.Name(_:)` is nil for a
// name that isn't a token. So a name outside the grammar can't be added to a request at all; these
// tests pin that, should a later swift-http-types loosen it.
// propertyCheck draws only each case's seed, with the generator's raw next(); the case's values
// come from a SwiftPRNG generator with that seed through its platform-stable draws, so a failure's
// reported input is a seed that reproduces it on every platform and Swift release, with `seeds`
// set to `Gen<UInt64>.always(<seed>)`.

import Generators
import HTTPTypes
import PropertyBased
import RESTServiceTestSupport
import Sampling
import Testing

@Suite("HTTPField.Name: field-name = token (RFC 9110 §5.1)")
struct HTTPFieldNameTests {
    @Test("A field name that isn't a token has no HTTPField.Name, so no request can carry it (RFC 9110 §5.1)", arguments: [
        "",
        "X Space",
        "X\tTab",
        "X:Colon",
        "X\r\nInjected: yes",
        "X\u{0}Null",
        "X\u{7F}Delete",
        "(Comment)",
        "\"Quoted\"",
        "A/B",
        "A@B",
        "A,B",
        "A;B",
        "A=B",
        "A?B",
        "A[B]",
        "A{B}",
        "A<B>",
        "A\\B",
        "Ünïcode",
    ])
    func nonTokenHasNoName(text: String) {
        let actual = HTTPField.Name(text)

        #expect(actual == nil)
    }

    @Test("A name of every tchar, and a name of one, is a field name that keeps its spelling (RFC 9110 §5.6.2)", arguments: [
        "!#$%&'*+-.^_`|~0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ",
        "a",
        "X-Contract",
    ])
    func tokenIsName(text: String) throws {
        let expected = text

        let actual = try #require(HTTPField.Name(text))

        #expect(actual.rawName == expected)
    }

    @Test("Any string is a field name exactly when it is one or more tchars, as a naive reading of the grammar has it", .tags(.randomized))
    func nameIsTokenProperty() async {
        // Every tchar, then a sample of what a token can't hold: delimiters, whitespace, control
        // characters, DEL and non-ASCII.
        let tchars: Set<Character> = Set("!#$%&'*+-.^_`|~0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ")
        let alphabet: [Character] = Array("!#$%&'*+-.^_`|~09azAZ") + Array("\"(),/:;<=>?@[\\]{} \t\r\n\u{0}\u{1}\u{7F}éß日")
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            let text = String((0 ..< generator.integer(in: 0 ... 8)).map { _ in alphabet[generator.integer(in: 0 ..< alphabet.count)] })
            let expected = !text.isEmpty && text.allSatisfy(tchars.contains)

            let actual = HTTPField.Name(text) != nil

            #expect(actual == expected, "\(text.debugDescription)")
        }
    }
}
