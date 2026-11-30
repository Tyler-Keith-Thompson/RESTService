// Property tests of CacheControl: any list of directives, defined and extension, serializes and
// parses back to itself, parsing a value spelled from a naive model, with any case, either
// argument form and any optional whitespace, gives the directives the model says, and a list of
// tokens with empty elements reads as splitting it on commas would.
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

@Suite("CacheControl: properties")
struct CacheControlPropertyTests {
    /// Characters a token may hold, letters in both cases.
    static let tokenCharacters: [Character] = Array("!#$%&'*+-.^_`|~0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ")
    /// Characters an argument may hold: token characters, delimiters, the two a quoted-string
    /// escapes, a space, a tab and obs-text.
    static let argumentCharacters: [Character] = Array("aZ09-.+_\"\\ \t;=,/()<>?@[]{}:éß日")
    /// Delta-seconds around the bounds that matter: zero, one, and either side of 2^31.
    static let seconds: [UInt64] = [0, 1, 59, 2_147_483_647, 2_147_483_648]

    @Test("Any list of directives serializes and parses back to the same directives, and serializes the same way again", .tags(.randomized))
    func roundTrip() async {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            // Indices into `characters`, as many as a draw from `length` picks.
            func indices(into characters: [Character], length: ClosedRange<Int>) -> [Int] {
                (0 ..< generator.integer(in: length)).map { _ in generator.integer(in: 0 ..< characters.count) }
            }
            let elements = (0 ..< generator.integer(in: 0 ... 8)).map { _ in
                (
                    generator.integer(in: 0 ... 14),
                    generator.integer(in: 0 ... 99),
                    indices(into: Self.tokenCharacters, length: 1 ... 6),
                    indices(into: Self.argumentCharacters, length: 0 ... 6),
                    generator.bernoulli(0.5)
                )
            }
            let directives = try elements.map { kind, index, token, argument, hasArgument in
                try Self.directive(kind: kind, index: index, token: token, argument: argument, hasArgument: hasArgument)
            }
            let expected = CacheControl(directives)

            let actual = try CacheControl(expected.fieldValue)

            #expect(actual == expected)
            #expect(actual.fieldValue == expected.fieldValue)
        }
    }

    @Test("A directive spelled in any case, with its argument in either form and whitespace around it, parses to the directive", .tags(.randomized))
    func anySpelling() async {
        let names = ["max-age", "max-stale", "min-fresh", "s-maxage"]
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            let name = names[generator.integer(in: 0 ..< names.count)]
            let seconds = Self.seconds[generator.integer(in: 0 ..< Self.seconds.count)]
            let flips = (0 ..< 16).map { _ in generator.bernoulli(0.5) }
            let quoted = generator.bernoulli(0.5)
            let whitespace = generator.integer(in: 0 ... 3)
            let spelledName = String(name.enumerated().map { index, character in
                flips[index % flips.count] ? Character(character.uppercased()) : character
            })
            let padding = ["", " ", "\t", " ,\t, "][whitespace]
            let fieldValue = "\(padding)\(spelledName)=\(quoted ? "\"\(seconds)\"" : "\(seconds)")\(padding)"
            let expected: CacheControl.Directive = switch name {
            case "max-age": .maxAge(seconds)
            case "max-stale": .maxStale(seconds)
            case "min-fresh": .minFresh(seconds)
            default: .sMaxAge(seconds)
            }

            let actual = try CacheControl(fieldValue)

            #expect(actual.directives == [expected])
        }
    }

    @Test("A list of tokens with any empty elements and whitespace reads as splitting on commas, trimming whitespace and dropping empties would", .tags(.randomized))
    func emptyElementsMatchSplitting() async {
        let tokenCharacters: [Character] = Array("abcxyz0129-.")
        let padding: [String] = ["", " ", "\t", " \t ", ",", " , ", ",,"]
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            let elements = (0 ..< generator.integer(in: 0 ... 8)).map { _ in
                (
                    generator.integer(in: 0 ..< padding.count),
                    generator.bernoulli(0.5),
                    (0 ..< generator.integer(in: 1 ... 4)).map { _ in generator.integer(in: 0 ..< tokenCharacters.count) },
                    generator.integer(in: 0 ..< padding.count)
                )
            }
            // Each element is whitespace or commas, a token or nothing, then whitespace or commas.
            let fieldValue = elements.map { before, hasToken, token, after in
                let name = hasToken ? "x-" + String(token.map { tokenCharacters[$0] }) : ""
                return padding[before] + name + padding[after]
            }
            .joined(separator: ",")
            let expectedNames = fieldValue
                .split(separator: ",", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \t")) }
                .filter { !$0.isEmpty }
            let expected: [CacheControl.Directive] = try expectedNames.map { .extension(try CacheControl.Extension(name: $0)) }

            let actual = try CacheControl(fieldValue)

            #expect(actual.directives == expected)
        }
    }

    /// The directive `kind` picks, built from the other choices.
    static func directive(kind: Int, index: Int, token: [Int], argument: [Int], hasArgument: Bool) throws -> CacheControl.Directive {
        let seconds = Self.seconds[index % Self.seconds.count]
        let tokenText = String(token.map { Self.tokenCharacters[$0] })
        // Every token is a field name.
        let fieldNames = (0 ..< index % 3).compactMap { HTTPField.Name("\(tokenText)\($0)") }
        switch kind {
        case 0: return .maxAge(seconds)
        case 1: return .maxStale(hasArgument ? seconds : nil)
        case 2: return .minFresh(seconds)
        case 3: return .noCache(fieldNames: fieldNames)
        case 4: return .noStore
        case 5: return .noTransform
        case 6: return .onlyIfCached
        case 7: return .mustRevalidate
        case 8: return .mustUnderstand
        case 9: return .private(fieldNames: fieldNames)
        case 10: return .proxyRevalidate
        case 11: return .public
        case 12: return .sMaxAge(seconds)
        default:
            // A prefix no defined directive has, so the extension never names one.
            let name = "x-\(tokenText)"
            let argumentText = hasArgument ? String(argument.map { Self.argumentCharacters[$0] }) : nil
            return try .extension(CacheControl.Extension(name: name, argument: argumentText))
        }
    }
}
