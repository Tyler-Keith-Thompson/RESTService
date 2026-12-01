// Property test against a naive reference: a status in 100 through 599 is thrown exactly when it
// is 400 or more, as the error of its class by the code's first digit, carrying that status.
// propertyCheck draws only each case's seed, with the generator's raw next(); the case's values
// come from a SwiftPRNG generator with that seed through its platform-stable draws, so a failure's
// reported input is a seed that reproduces it on every platform and Swift release, with `seeds`
// set to `Gen<UInt64>.always(<seed>)`.

import Afluent
import DependencyInjection
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Generators
import HTTPTypes
import Logging
import PropertyBased
import RESTService
import RESTServiceTestSupport
import Sampling
import Testing
import URLMacro

@Suite("RESTService: error statuses, properties", .timeLimit(.minutes(1)))
struct HTTPErrorStatusPropertyTests {
    @Test("A status is thrown exactly when it is 400 through 599, as its class's error", .tags(.randomized))
    func thrownByClass() async throws {
        await withTestContainer {
            let url = #URL("https://example.com/users")
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }

            let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

            await propertyCheck(count: 200, input: seeds) { seed in
                var generator = Xoshiro256StarStar(seed: seed)
                let code = generator.integer(in: 100 ... 599)
                let expectedClass = code < 400 ? "response" : code < 500 ? "client" : "server"
                let expectedStatus = HTTPResponse.Status(code: code)
                let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(status: expectedStatus)))
                Container.RESTServiceURLSessionTransport.useProduction()
                let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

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
