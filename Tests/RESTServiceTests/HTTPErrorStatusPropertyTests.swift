// Property test against a naive reference: a status in 100 through 599 is thrown exactly when it
// is 400 or more, as the error of its class by the code's first digit, carrying that status.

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

@Suite("RESTService: error statuses, properties", .timeLimit(.minutes(1)))
struct HTTPErrorStatusPropertyTests {
    @Test("A status is thrown exactly when it is 400 through 599, as its class's error", .tags(.randomized))
    func thrownByClass() async throws {
        try await withTestContainer {
            let url = try #require(URL(string: "https://example.com/users"))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }

            await propertyCheck(count: 200, input: Gen.int(in: 100 ... 599)) { code in
                let expectedClass = code < 400 ? "response" : code < 500 ? "client" : "server"
                let expectedStatus = HTTPResponse.Status(code: code)
                let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(status: expectedStatus)))
                let sut = Container.RESTService(RESTServiceConfiguration(session: session))

                let actualClass: String
                let actualStatus: HTTPResponse.Status?
                do {
                    actualStatus = try await sut.get(url).execute().response.status
                    actualClass = "response"
                } catch let error as HTTPClientError {
                    (actualClass, actualStatus) = ("client", error.status)
                } catch let error as HTTPServerError {
                    (actualClass, actualStatus) = ("server", error.status)
                } catch {
                    (actualClass, actualStatus) = ("\(error)", nil)
                }

                #expect(actualClass == expectedClass)
                #expect(actualStatus == expectedStatus)
            }
        }
    }
}
