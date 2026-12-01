// Property tests of the body length a Content-Length announces: any non-negative Int64, spelled in
// decimal and repeated across field lines and comma-separated lists, announces itself.
// propertyCheck draws only each case's seed, with the generator's raw next(); the case's values
// come from a SwiftPRNG generator with that seed through its platform-stable draws, so a failure's
// reported input is a seed that reproduces it on every platform and Swift release, with `seeds`
// set to `Gen<UInt64>.always(<seed>)`.

import Generators
import HTTPTypes
import PropertyBased
import RESTService
import RESTServiceTestSupport
import Sampling
import Testing

@Suite("HTTPResponse: properties of the body length a Content-Length announces")
struct HTTPResponseBodyLengthPropertyTests {
    @Test("Any non-negative Int64 in decimal, repeated 1 to 3 times across field lines and comma-separated lists, announces itself", .tags(.randomized))
    func repeatedValueAnnouncesItself() async {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            // Half the values are small, so the edges near 0 come up often. `Int` is 64 bits on
            // every host that runs this target, so `Int.max` is `Int64.max`.
            let length = Int64(generator.bernoulli(0.5) ? generator.integer(in: 0 ... 1_000) : generator.integer(in: 0 ... Int.max))
            let separators = [",", ", ", " ,", "\t,\t", ", ,"]
            var lines = [String(length)]
            for _ in 1 ..< generator.integer(in: 1 ... 3) {
                let spelling = String(repeating: "0", count: generator.integer(in: 0 ... 2)) + String(length)
                if generator.bernoulli(0.5) {
                    lines.append(spelling)
                } else {
                    lines[lines.count - 1] += separators[generator.integer(in: 0 ..< separators.count)] + spelling
                }
            }
            let expected: HTTPBody.Length = .known(length)
            let sut = HTTPResponse(status: .ok, headerFields: HTTPFields(lines.map { HTTPField(name: .contentLength, value: $0) }))

            let actual = sut.announcedBodyLength(answering: .get, decodingContent: false)

            #expect(actual == expected)
        }
    }
}
