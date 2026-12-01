// upload(_:method:fromFile:) over the production client and a mocked transport that answers with
// the request body it was handed, so the output's data is what the transport read from the file.
// Each test makes its files in a directory of its own.

import Afluent
import DependencyInjection
import Foundation
import HTTPTypes
import Logging
import Mockable
import RESTService
import Synchronization
import Testing
import URLMacro

@Suite("RESTService: uploads from files", .timeLimit(.minutes(1)))
struct RESTServiceUploadTests {
    @Test("A file is sent byte for byte as a body of its size, and the output is the response with its body")
    func uploadsFileWhole() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/uploads")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let file = directory.appendingPathComponent("recording.bin")
            let contents = Data((0 ..< 150_000).map { UInt8(truncatingIfNeeded: $0) })
            try contents.write(to: file)
            let expected = RESTServiceResponse(data: contents, response: HTTPResponse(status: .created), url: url)
            let expectedLengths: [HTTPBody.Length] = [.known(150_000)]
            let expectedMethods: [HTTPRequest.Method] = [.put]
            let sent = Mutex<(lengths: [HTTPBody.Length], methods: [HTTPRequest.Method])>(([], []))
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willProduce { request, body in
                    sent.withLock { sent in
                        sent.lengths.append(body?.length ?? .unknown)
                        sent.methods.append(request.method)
                    }
                    return RESTServiceStreamedResponse(response: HTTPResponse(status: .created), body: body ?? HTTPBody(), url: url)
                }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

            let actual = try await sut.upload(url, method: .put, fromFile: file).execute()

            #expect(actual == expected)
            #expect(sent.withLock { $0.lengths } == expectedLengths)
            #expect(sent.withLock { $0.methods } == expectedMethods)
        }
    }

    @Test("An upload is a POST unless the call names another method")
    func postByDefault() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/uploads")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let file = directory.appendingPathComponent("note.txt")
            try Data("note".utf8).write(to: file)
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willProduce { _, body in RESTServiceStreamedResponse(response: HTTPResponse(status: .created), body: body ?? HTTPBody(), url: url) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

            _ = try await sut.upload(url, fromFile: file).execute()

            verify(transport).stream(.matching { $0.method == .post }, body: .any).called(.once)
        }
    }

    @Test("An empty file is sent as a body known to be empty")
    func emptyFile() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/uploads")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let file = directory.appendingPathComponent("empty.bin")
            try Data().write(to: file)
            let expected = RESTServiceResponse(data: Data(), response: HTTPResponse(status: .created), url: url)
            let expectedLengths: [HTTPBody.Length] = [.known(0)]
            let lengths = Mutex<[HTTPBody.Length]>([])
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willProduce { _, body in
                    lengths.withLock { $0.append(body?.length ?? .unknown) }
                    return RESTServiceStreamedResponse(response: HTTPResponse(status: .created), body: body ?? HTTPBody(), url: url)
                }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

            let actual = try await sut.upload(url, fromFile: file).execute()

            #expect(actual == expected)
            #expect(lengths.withLock { $0 } == expectedLengths)
        }
    }

    @Test("A missing file throws fileReadNoSuchFile from the work, and nothing is sent")
    func missingFile() async throws {
        await withTestContainer {
            let url = #URL("https://example.com/uploads")
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("missing.bin")
            let expected = FileTransferError.fileReadNoSuchFile
            let transport = MockRESTServiceTransport()
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))
            let work = sut.upload(url, fromFile: file)

            func execute() async throws {
                _ = try await work.execute()
            }

            await #expect(throws: expected) { try await execute() }
            verify(transport).stream(.any, body: .any).called(.never)
        }
    }

    @Test("A URL that isn't a file URL throws fileReadNoSuchFile, and nothing is sent")
    func notAFileURL() async throws {
        await withTestContainer {
            let url = #URL("https://example.com/uploads")
            let file = #URL("https://example.com/recording.bin")
            let expected = FileTransferError.fileReadNoSuchFile
            let transport = MockRESTServiceTransport()
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

            func execute() async throws {
                _ = try await sut.upload(url, fromFile: file).execute()
            }

            await #expect(throws: expected) { try await execute() }
            verify(transport).stream(.any, body: .any).called(.never)
        }
    }

    @Test("A directory throws fileReadUnknown, and nothing is sent")
    func directoryIsNotAFile() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/uploads")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let expected = FileTransferError.fileReadUnknown
            let transport = MockRESTServiceTransport()
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

            func execute() async throws {
                _ = try await sut.upload(url, fromFile: directory).execute()
            }

            await #expect(throws: expected) { try await execute() }
            verify(transport).stream(.any, body: .any).called(.never)
        }
    }

    @Test("A file that gets shorter while it is sent throws fileReadUnknown from the read past its new end")
    func fileShrinksWhileSent() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/uploads")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let file = directory.appendingPathComponent("recording.bin")
            try Data(repeating: 7, count: 150_000).write(to: file)
            let expected = FileTransferError.fileReadUnknown
            let transport = MockRESTServiceTransport()
            // The response's body reads the request body's first chunk, cuts the file short, then
            // reads on, as a file another process truncates during an upload.
            given(transport)
                .stream(.any, body: .any)
                .willProduce { _, body in
                    RESTServiceStreamedResponse(
                        response: HTTPResponse(status: .created),
                        body: HTTPBody(AsyncThrowingStream<ArraySlice<UInt8>, any Error>(unfolding: {
                            var chunks = (body ?? HTTPBody()).makeAsyncIterator()
                            _ = try await chunks.next()
                            let handle = try FileHandle(forWritingTo: file)
                            try handle.truncate(atOffset: 10)
                            try handle.close()
                            while try await chunks.next() != nil {}
                            return nil
                        }), length: .unknown),
                        url: url
                    )
                }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

            func execute() async throws {
                _ = try await sut.upload(url, fromFile: file).execute()
            }

            await #expect(throws: expected) { try await execute() }
        }
    }

    @Test("A retry reads the file again from its start, so the retry sends it whole")
    func retryReadsFileAgain() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/uploads")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let file = directory.appendingPathComponent("recording.bin")
            let contents = Data((0 ..< 100_000).map { UInt8(truncatingIfNeeded: $0 * 7) })
            try contents.write(to: file)
            let expected = contents
            let transport = MockRESTServiceTransport()
            // The first attempt reads the whole body, then loses the connection; the second
            // answers with the body it was handed.
            given(transport)
                .stream(.any, body: .any)
                .willProduce { _, body in
                    RESTServiceStreamedResponse(
                        response: HTTPResponse(status: .ok),
                        body: HTTPBody(AsyncThrowingStream<ArraySlice<UInt8>, any Error>(unfolding: {
                            _ = try await Data(collecting: body ?? HTTPBody(), upTo: .max)
                            throw TransportFailure.connectionLost
                        }), length: .unknown),
                        url: url
                    )
                }
                .stream(.any, body: .any)
                .willProduce { _, body in RESTServiceStreamedResponse(response: HTTPResponse(status: .ok), body: body ?? HTTPBody(), url: url) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

            let actual = try await sut.upload(url, method: .put, fromFile: file).retry(1).execute()

            #expect(actual.data == expected)
            verify(transport).stream(.any, body: .any).called(.exactly(2))
        }
    }

    @Test("A 4xx throws HTTPClientError carrying the response's body, and the file is left as it was")
    func clientErrorLeavesFile() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/uploads")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let file = directory.appendingPathComponent("recording.bin")
            let contents = Data("recording".utf8)
            try contents.write(to: file)
            let expected = HTTPClientError.contentTooLarge
            let expectedData = Data("too large".utf8)
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willProduce { _, _ in RESTServiceStreamedResponse(response: HTTPResponse(status: .contentTooLarge), body: HTTPBody(Data("too large".utf8)), url: url) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

            func execute() async throws {
                _ = try await sut.upload(url, fromFile: file).execute()
            }

            let actual = await #expect(throws: HTTPClientError.self) { try await execute() }
            #expect(actual == expected)
            #expect(actual?.data == expectedData)
            #expect(FileManager.default.contents(atPath: file.path) == contents)
        }
    }
}
