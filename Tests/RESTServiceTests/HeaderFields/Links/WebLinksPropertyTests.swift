// Property tests of WebLinks: a list built from a naive model and spelled in any of the ways RFC
// 8288 §3 and RFC 9110 §5.6.1.2 allow (any case of names, either form of a value, whitespace
// around `;` and `=`, empty list elements) parses to the model, and any value that parses
// serializes and parses back to itself.
// propertyCheck draws only each case's seed, with the generator's raw next(); the case's values
// come from a SwiftPRNG generator with that seed through its platform-stable draws, so a failure's
// reported input is a seed that reproduces it on every platform and Swift release, with `seeds`
// set to `Gen<UInt64>.always(<seed>)`.

import Foundation
import Generators
import PropertyBased
import RESTService
import RESTServiceTestSupport
import Sampling
import Testing
import URLMacro

@Suite("WebLinks: properties")
struct WebLinksPropertyTests {
    /// Pieces of a target reference, commas and semicolons included, that join to a relative
    /// reference however they are strung together. No piece ends in `/`, so only `//h` starts an
    /// authority, and it names a host: an empty one is an error (RFC 9110 §4.2.2).
    static let referencePieces = ["a", "/a", "..", "?p=1", ",", ";", "=", "%2C", "//h", "~"]
    /// Relation types, registered and extension, in assorted case.
    static let relationTypes = ["next", "Last", "PREV", "first", "a.b-c", "https://e.com/rel", "urn:x:y"]
    /// Target attribute names, defined and extension.
    static let attributeNames = ["title", "type", "hreflang", "media", "x-ext", "rev", "title*"]
    /// Attribute values: tokens, empty, and ones that need quoting.
    static let attributeValues = ["a", "", "text/html", "a b", "x,y;z", #"q"u\o"#, "UTF-8''%C3%A4"]
    /// Optional whitespace.
    static let whitespace = ["", " ", "\t", " \t "]

    @Test("A list built from a model and spelled in any allowed way parses to the model", .tags(.randomized))
    func parsesToModel() async {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            let links = (0 ..< generator.integer(in: 0 ... 4)).map { _ in
                (
                    (0 ..< generator.integer(in: 0 ... 4)).map { _ in generator.integer(in: 0 ..< Self.referencePieces.count) },
                    (0 ..< generator.integer(in: 1 ... 3)).map { _ in generator.integer(in: 0 ..< Self.relationTypes.count) },
                    (0 ..< generator.integer(in: 0 ... 4)).map { _ in generator.integer(in: 0 ... 6) },
                    (0 ..< 12).map { _ in generator.integer(in: 0 ... 255) }
                )
            }
            let separators = (0 ..< 8).map { _ in generator.integer(in: 0 ... 255) }
            let base = #URL("https://example.com/dir/page?x=1")
            var fieldValue = Self.whitespace[separators[0] % 4]
            var expectedReferences: [String] = []
            var expectedRelationTypes: [[String]] = []
            var expectedAttributes: [[String]] = []
            for (index, (pieces, types, attributes, choices)) in links.enumerated() {
                if index > 0 || separators[1] % 2 == 0 { fieldValue += "," + Self.whitespace[choices[0] % 4] }
                if choices[1] % 3 == 0 { fieldValue += ", " }
                let reference = pieces.map { Self.referencePieces[$0] }.joined()
                let relationNames = types.map { Self.relationTypes[$0] }
                let relValue = relationNames.joined(separator: " ")
                let quoteRel = relationNames.count > 1 || relValue.contains(":") || choices[2] % 2 == 0
                let relName = ["rel", "REL", "Rel"][choices[3] % 3]
                var text = "<\(reference)>"
                func separator(_ choice: Int) -> String {
                    Self.whitespace[choice % 4] + ";" + Self.whitespace[(choice / 4) % 4]
                }
                func equals(_ choice: Int) -> String {
                    Self.whitespace[choice % 4] + "=" + Self.whitespace[(choice / 4) % 4]
                }
                text += separator(choices[4]) + relName + equals(choices[5]) + (quoteRel ? "\"\(relValue)\"" : relValue)
                var keptAttributes: [String] = []
                for (position, attribute) in attributes.enumerated() {
                    let name = Self.attributeNames[attribute]
                    let value = Self.attributeValues[(attribute + position + choices[6]) % Self.attributeValues.count]
                    let isToken = !value.isEmpty && value.allSatisfy { "!#$%&'*+-.^_`|~".contains($0) || $0.isLetter || $0.isNumber }
                    let spelled = isToken && choices[7] % 2 == 0 ? value : "\"" + value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
                    text += separator(choices[8] + position) + name + equals(choices[9] + position) + spelled
                    let isRepeatedSingleton = ["title", "type", "media", "title*"].contains(name) && keptAttributes.contains { $0.hasPrefix(name + "=") }
                    if !isRepeatedSingleton { keptAttributes.append(name + "=" + value) }
                }
                if choices[10] % 4 == 0 { text += separator(choices[11]) + "rel=ignored" }
                fieldValue += Self.whitespace[choices[11] % 4] + text
                expectedReferences.append(reference)
                expectedRelationTypes.append(relationNames.map { $0.lowercased() })
                expectedAttributes.append(keptAttributes)
            }
            fieldValue += Self.whitespace[separators[2] % 4] + (separators[3] % 2 == 0 ? "," : "")

            let actual = try WebLinks(fieldValue, context: base)

            #expect(actual.links.map(\.targetReference) == expectedReferences)
            #expect(actual.links.map { $0.relationTypes.map { $0.name.lowercased() } } == expectedRelationTypes)
            #expect(actual.links.map { $0.targetAttributes.map { "\($0.name)=\($0.value)" } } == expectedAttributes)
            for link in actual.links {
                let expectedTarget = try Location(link.targetReference, context: base).url
                #expect(link.target == expectedTarget)
            }
        }
    }

    @Test("Any value that parses serializes and parses back to itself, and serializes the same way again", .tags(.randomized))
    func roundTrip() async {
        let pieces = ["<", ">", "</a>", "<https://e.com/x,y>", ";", " ", ",", "rel", "REL", "=", "next", "\"next last\"", "anchor", "\"#x\"",
                      "title", "\"a, b\"", "title*", "UTF-8''%C3%A4", "type", "text", "x", "\"", "\\"]

        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 1000, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            let indices = (0 ..< generator.integer(in: 0 ... 24)).map { _ in generator.integer(in: 0 ..< pieces.count) }
            let base = #URL("https://example.com/dir/")
            let fieldValue = indices.map { pieces[$0] }.joined()
            guard let expected = try? WebLinks(fieldValue, context: base) else { return }

            let actual = try WebLinks(expected.fieldValue, context: base)

            #expect(actual == expected)
            #expect(actual.fieldValue == expected.fieldValue)
        }
    }
}
