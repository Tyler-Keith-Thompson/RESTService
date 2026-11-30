// Property test against a naive reference: a chain of N stubbed pages, each linking to the next
// with an absolute or a relative reference and the last linking nowhere, gives N pages in order,
// one request each, and nothing more.

import Afluent
import DependencyInjection
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import HTTPTypes
import Logging
import PropertyBased
import RESTService
import RESTServiceTestSupport
import Testing

@Suite("RESTService: following pages, properties", .timeLimit(.minutes(1)))
struct PagesPropertyTests {
    @Test("N pages in a chain of next links give N outputs in order, one request each", .tags(.randomized))
    func chainGivesEveryPage() async {
        let relative = Gen.bool.array(of: 1 ... 8)
        await withTestContainer {
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }

            await propertyCheck(count: 50, input: relative) { relative in
                // Page i links to page i + 1, the last to none; `relative[i]` picks how.
                let count = relative.count
                // A literal with a number in its query always parses, so the unwrap can't fail.
                let urls = (1 ... count).map { URL(string: "https://example.com/items?page=\($0)")! }
                let stubs = (0 ..< count).map { index in
                    let link: HTTPFields = index == count - 1 ? [:] : [
                        WebLinks.fieldName: relative[index] ? "</items?page=\(index + 2)>; rel=\"next\"" : "<\(urls[index + 1].absoluteString)>; rel=\"next\"",
                    ]
                    return NetworkStub(urls[index], respond: StubbedResponse(headerFields: link, body: Data("page \(index + 1)".utf8)))
                }
                let expected = (1 ... count).map { "page \($0)" }
                let session = URLSession.stubbed(stubs)
                let client = Container.RESTService(RESTServiceConfiguration(session: session))
                let sut = Pages(startingAt: urls[0]) { client.get($0) }

                var actual: [String] = []
                do {
                    for try await page in sut {
                        actual.append(String(decoding: page.data, as: UTF8.self))
                    }
                } catch {
                    Issue.record("\(count) pages threw \(error)")
                }

                #expect(actual == expected)
                #expect(session.receivedRequests.count == count)
            }
        }
    }
}
