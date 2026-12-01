// Property tests against a naive reference: whatever a file's size and however a transport splits a
// response, a file uploads and a body downloads byte for byte, and the progress each reports only
// grows, carries the body's length exactly when it is known, and ends at the body's size.
// propertyCheck draws only each case's seed, with the generator's raw next(); the case's values
// come from a SwiftPRNG generator with that seed through its platform-stable draws, so a failure's
// reported input is a seed that reproduces it on every platform and Swift release, with `seeds`
// set to `Gen<UInt64>.always(<seed>)`.

import Afluent
import DependencyInjection
import Foundation
import Generators
import HTTPTypes
import Logging
import Mockable
import PropertyBased
import RESTService
import Sampling
import Testing
import URLMacro

@Suite("RESTService: file transfer properties", .timeLimit(.minutes(1)))
struct RESTServiceFileTransferPropertyTests {
    @Test("A body split into any chunks downloads byte for byte, with progress that grows to its size", .tags(.randomized))
    func downloadRoundTrips() async throws {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        await withTestContainer {
            let url = #URL("https://example.com/export")
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }

            await propertyCheck(count: 40, input: seeds) { seed in
                var generator = Xoshiro256StarStar(seed: seed)
                let contents = Data((0 ..< generator.integer(in: 0 ... 200_000)).map { _ in UInt8(generator.integer(in: 0 ... 255)) })
                // Cut points anywhere in the body, so chunks may be empty, one byte or the whole.
                let cuts = (0 ..< generator.integer(in: 0 ... 6)).map { _ in generator.integer(in: 0 ... contents.count) }.sorted()
                let bounds = [0] + cuts + [contents.count]
                let chunks = zip(bounds, bounds.dropFirst()).map { ArraySlice(contents[$0 ..< $1]) }
                let announcesLength = generator.bernoulli(0.5)
                let expectedTotal: Int64? = announcesLength ? Int64(contents.count) : nil
                let destination = directory.appendingPathComponent("\(seed).bin")
                let transport = MockRESTServiceTransport()
                given(transport)
                    .stream(.any, body: .any)
                    .willProduce { _, _ in
                        RESTServiceStreamedResponse(
                            response: HTTPResponse(status: .ok),
                            body: HTTPBody(AsyncStream { feed in
                                for chunk in chunks {
                                    feed.yield(chunk)
                                }
                                feed.finish()
                            }, length: announcesLength ? .known(Int64(contents.count)) : .unknown),
                            url: url
                        )
                    }
                let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

                var progress: [TransferProgress] = []
                var output: RESTServiceDownloadResponse?
                do {
                    for try await event in sut.download(url, to: destination).transferEvents() {
                        switch event {
                        case .uploadProgress: Issue.record("A download sent a body")
                        case .downloadProgress(let value): progress.append(value)
                        case .completed(let value): output = value
                        }
                    }
                } catch {
                    Issue.record("The download threw \(error)")
                }

                let counts = progress.map(\.completedUnitCount)
                #expect(output?.fileURL == destination)
                #expect(FileManager.default.contents(atPath: destination.path) == contents)
                #expect(zip(counts, counts.dropFirst()).allSatisfy { $0 < $1 })
                #expect(progress.allSatisfy { $0.totalUnitCount == expectedTotal })
                #expect(counts.last == (contents.isEmpty ? nil : Int64(contents.count)))
                try? FileManager.default.removeItem(at: destination)
            }
        }
    }

    @Test("A file of any size uploads byte for byte, with progress that grows to its size", .tags(.randomized))
    func uploadRoundTrips() async throws {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        await withTestContainer {
            let url = #URL("https://example.com/uploads")
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }

            await propertyCheck(count: 40, input: seeds) { seed in
                var generator = Xoshiro256StarStar(seed: seed)
                let contents = Data((0 ..< generator.integer(in: 0 ... 300_000)).map { _ in UInt8(generator.integer(in: 0 ... 255)) })
                let file = directory.appendingPathComponent("\(seed).bin")
                do {
                    try contents.write(to: file)
                } catch {
                    Issue.record("The file couldn't be written: \(error)")
                    return
                }
                let transport = MockRESTServiceTransport()
                // The transport answers with the request body it was handed, so the output's data
                // is what it read.
                given(transport)
                    .stream(.any, body: .any)
                    .willProduce { _, body in RESTServiceStreamedResponse(response: HTTPResponse(status: .created), body: body ?? HTTPBody(), url: url) }
                let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

                var progress: [TransferProgress] = []
                var output: RESTServiceResponse?
                do {
                    for try await event in sut.upload(url, fromFile: file).transferEvents() {
                        switch event {
                        case .uploadProgress(let value): progress.append(value)
                        case .downloadProgress: break
                        case .completed(let value): output = value
                        }
                    }
                } catch {
                    Issue.record("The upload threw \(error)")
                }

                let counts = progress.map(\.completedUnitCount)
                #expect(output?.data == contents)
                #expect(zip(counts, counts.dropFirst()).allSatisfy { $0 < $1 })
                #expect(progress.allSatisfy { $0.totalUnitCount == Int64(contents.count) })
                #expect(counts.last == (contents.isEmpty ? nil : Int64(contents.count)))
                try? FileManager.default.removeItem(at: file)
            }
        }
    }
}
