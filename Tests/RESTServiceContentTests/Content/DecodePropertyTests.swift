// Property tests of decode(type:decoder:): any response, built from a status, a Content-Type made
// of pieces of the media type grammar (or none) and a body that decodes, doesn't, or is empty,
// gives what a naive reference says: noContent for a 1xx, 204, 205 or 304 or an empty body, then
// malformedContentType for a field MediaType can't parse, then unsupportedMediaType for a media
// type that isn't application/json or a +json subtype in any case (application/octet-stream when
// there is none), then the value JSONDecoder decodes, or decodingFailed when it can't.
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
import URLMacro

@Suite("decode(type:decoder:): properties", .timeLimit(.minutes(1)))
struct DecodePropertyTests {
    struct Account: Decodable, Equatable, Sendable {
        let id: Int
    }

    static let statuses = [100, 103, 200, 201, 203, 204, 205, 206, 300, 304, 399]
    static let pieces = [
        "application", "APPLICATION", "text", "/", "json", "JSON", "Json", "+json", "vnd.api+json", "problem+JSON", "plain", "octet-stream",
        "json+xml", ";", " ", "\t", "charset=utf-8", "=", "\"", ",", "",
    ]
    static let bodies: [(json: String, decoded: Account?)] = [
        (#"{"id":1}"#, Account(id: 1)), (#" {"id" : 42 , "x":null} "#, Account(id: 42)), (#"{"id":"1"}"#, nil), ("[]", nil), ("{", nil), ("", nil),
    ]

    /// What the naive reference expects the operator to give.
    enum Outcome: Equatable {
        case value(Account)
        case noContent
        case malformedContentType
        case unsupportedMediaType(type: String, subtype: String)
        case decodingFailed
    }

    @Test("Any status, Content-Type and body decode as the naive reference says", .tags(.randomized))
    func decodesAsReference() async {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 1000, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            let code = Self.statuses[generator.integer(in: 0 ..< Self.statuses.count)]
            let hasContentType = generator.bernoulli(0.5)
            let fieldValue = (0 ..< generator.integer(in: 0 ... 6)).map { _ in Self.pieces[generator.integer(in: 0 ..< Self.pieces.count)] }.joined()
            let body = Self.bodies[generator.integer(in: 0 ..< Self.bodies.count)]
            let fields: HTTPFields = hasContentType ? [.contentType: fieldValue] : [:]
            let response = HTTPResponse(status: HTTPResponse.Status(code: code), headerFields: fields)
            let data = Data(body.json.utf8)
            let expected = Self.reference(code: code, contentType: hasContentType ? fieldValue : nil, body: body)
            let sut = DeferredTask { RESTServiceResponse(data: data, response: response, url: #URL("https://api.example.com/resource")) }

            let actual: Outcome
            do {
                actual = .value(try await sut.decode(type: Account.self, decoder: JSONDecoder()).execute())
            } catch ContentDecodingError.noContent {
                actual = .noContent
            } catch ContentDecodingError.malformedContentType {
                actual = .malformedContentType
            } catch ContentDecodingError.unsupportedMediaType(let mediaType) {
                actual = .unsupportedMediaType(type: mediaType.type, subtype: mediaType.subtype)
            } catch ContentDecodingError.decodingFailed(let error) {
                #expect(error is DecodingError)
                actual = .decodingFailed
            }

            #expect(actual == expected, "\(code) \(hasContentType ? fieldValue.debugDescription : "no Content-Type") \(body.json.debugDescription)")
        }
    }

    /// The outcome worked out by hand: content first, then its media type (MediaType's parser has
    /// a reference of its own in MediaTypePropertyTests and FuzzMediaType), then the body.
    static func reference(code: Int, contentType: String?, body: (json: String, decoded: Account?)) -> Outcome {
        if (100 ... 199).contains(code) || [204, 205, 304].contains(code) || body.json.isEmpty { return .noContent }
        guard let contentType else { return .unsupportedMediaType(type: "application", subtype: "octet-stream") }
        guard let mediaType = try? MediaType(contentType) else { return .malformedContentType }
        let type = mediaType.type.lowercased()
        let subtype = mediaType.subtype.lowercased()
        let isJSON = (type == "application" && subtype == "json") || (subtype.hasSuffix("+json") && subtype != "+json")
        guard isJSON else { return .unsupportedMediaType(type: mediaType.type, subtype: mediaType.subtype) }
        return body.decoded.map(Outcome.value) ?? .decodingFailed
    }
}
