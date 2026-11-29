// Property tests of Request's modifiers against a naive reference: the header fields as a plain
// array of fields, where setting a name overwrites its first field, drops the rest and appends
// when there were none, and the body as an optional.

import Foundation
import HTTPTypes
import PropertyBased
import RESTService
import RESTServiceTestSupport
import Testing

@Suite("Request: properties", .timeLimit(.minutes(1)))
struct RequestPropertyTests {
    @Test("Any chain of addingValue and addingData gives the reference's fields and body after every step, and leaves each earlier request unchanged", .tags(.randomized))
    func modifiersMatchReference() async throws {
        // Case variants of the same names, so replacing compares names case-insensitively; values
        // of letters and digits, so a Cookie value is never split.
        let names: [HTTPField.Name] = [
            .accept, try #require(HTTPField.Name("accept")), .authorization, .cookie,
            try #require(HTTPField.Name("X-Trace")), try #require(HTTPField.Name("x-trace")),
        ]
        let url = try #require(URL(string: "https://example.com/users"))
        let expectedMethod = HTTPRequest.Method.post
        // An operation below names.count sets that name; names.count sets the body.
        let operations = Gen.int(in: 0 ... names.count).array(of: 0 ... 16)
        let initialNames = Gen.int(in: 0 ... names.count - 1).array(of: 0 ... 6)
        let values = Gen.letterOrNumber.string(of: 0 ... 8).array(of: 16)
        let bodies = Gen.uint8().array(of: 0 ... 8).map { Data($0) }.array(of: 16)
        let initialBody = Gen.uint8().array(of: 0 ... 8).map { Data($0) }.optional()

        func setting(_ value: String, for name: HTTPField.Name, in fields: [HTTPField]) -> [HTTPField] {
            guard let first = fields.firstIndex(where: { $0.name == name }) else {
                return fields + [HTTPField(name: name, value: value)]
            }
            var result = fields.indices.filter { $0 == first || fields[$0].name != name }.map { fields[$0] }
            result[first] = HTTPField(name: name, value: value)
            return result
        }

        await propertyCheck(count: 300, input: operations, initialNames, values, bodies, initialBody) { operations, initialNames, values, bodies, initialBody in
            var expectedFields = initialNames.map { HTTPField(name: names[$0], value: "initial") }
            var expectedBody = initialBody
            var sut = Request(body: initialBody, httpRequest: HTTPRequest(method: expectedMethod, url: url, headerFields: HTTPFields(expectedFields)))
            let expectedPath = sut.httpRequest.path

            for (step, operation) in operations.enumerated() {
                let before = sut
                let actual: Request
                if operation < names.count {
                    actual = sut.addingValue(values[step], forHTTPHeaderField: names[operation])
                    expectedFields = setting(values[step], for: names[operation], in: expectedFields)
                } else {
                    actual = sut.addingData(bodies[step])
                    expectedBody = bodies[step]
                }

                #expect(Array(actual.httpRequest.headerFields) == expectedFields)
                #expect(actual.body == expectedBody)
                #expect(actual.httpRequest.method == expectedMethod)
                #expect(actual.httpRequest.path == expectedPath)
                #expect(sut == before)
                sut = actual
            }
        }
    }
}
