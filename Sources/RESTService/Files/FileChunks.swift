import Foundation
import OpenAPIRuntime

// Read with FileHandle, which every platform the package supports has, rather than
// `FileHandle.AsyncBytes` (Apple platforms only, and a byte at a time) or SwiftNIO's
// NonBlockingFileIO, which the core doesn't depend on. Each read blocks its thread for one chunk
// of a local file, as long as a page fault might, so it runs on the reading task's thread rather
// than a thread pool of the package's own.
//
// The tests read real files in a temporary directory of their own rather than through a @Mockable
// file system, as PartialDownload's do, for the same reasons. That leaves two fileReadUnknown
// paths untested: a read that fails with an I/O error partway through an upload, which a real disk
// can't be made to do on demand, and a file the process may not read, which a test can't make on
// CI's Linux container, where it runs as root and every file is readable. A @Mockable file system
// is the seam to add if they need pinning.
/// A file's first `byteCount` bytes, read a chunk at a time from the file's start each time it is
/// iterated.
struct FileChunks: AsyncSequence, Sendable {
    typealias Element = HTTPBody.ByteChunk

    /// The largest chunk read at once, so at most this much of the file is in memory per read.
    static let chunkSize = 64 * 1024

    /// The file read.
    let fileURL: URL
    /// How many bytes are read: the file's size when the body was made.
    let byteCount: Int64

    func makeAsyncIterator() -> Iterator {
        Iterator(fileURL: fileURL, remaining: byteCount)
    }

    /// Opens the file at the first read, and reads it a chunk at a time until `byteCount` bytes
    /// have been read.
    struct Iterator: AsyncIteratorProtocol {
        fileprivate let fileURL: URL
        fileprivate var remaining: Int64
        // The handle closes itself when the iterator is released, so a body abandoned partway
        // leaves no file open.
        fileprivate var handle: FileHandle?

        mutating func next() async throws -> Element? {
            guard remaining > 0 else {
                try? handle?.close()
                handle = nil
                return nil
            }
            let handle = try self.handle ?? fileURL.openedForReading()
            self.handle = handle
            let data: Data?
            // This blocks whatever task reads the body: the transport's, which over AsyncHTTPClient
            // is on the cooperative pool. That is accepted because each read is bounded, at most
            // 64 KiB of a local file, so it holds a pool thread about as long as copying the chunk
            // does. Moving it off the pool would need a thread of the package's own and a hop per
            // chunk; neither Afluent nor Foundation on every platform has a non-blocking file read.
            do {
                data = try handle.read(upToCount: Int(Swift.min(Int64(FileChunks.chunkSize), remaining)))
            } catch {
                throw FileTransferError.fileReadUnknown
            }
            // The file ended before the size it had when the body was made, so the body would
            // be shorter than the Content-Length it was sent with.
            guard let data, !data.isEmpty else { throw FileTransferError.fileReadUnknown }
            remaining -= Int64(data.count)
            return ArraySlice(data)
        }
    }
}

extension HTTPBody {
    // `.multiple`, as each iteration opens the file again from its start, so a retry, or a
    // transport that has to send the body again, sends it whole. Package access, as
    // RESTServiceURLSession's background session checks a file it uploads with it, so both
    // throw the same errors for the same file.
    /// A body of the file at `fileURL`, as long as the file is now, read a chunk at a time each
    /// time the body is iterated.
    ///
    /// - Throws: ``FileTransferError/fileReadNoSuchFile`` when there is no file at `fileURL`, or
    ///   it isn't a file URL, and ``FileTransferError/fileReadUnknown`` when it isn't a regular
    ///   file or can't be read.
    package static func readingFile(_ fileURL: URL) throws(FileTransferError) -> HTTPBody {
        guard fileURL.isFileURL else { throw .fileReadNoSuchFile }
        // The attributes of the file a link leads to, as reading the link would read that file.
        let resolved = fileURL.resolvingSymlinksInPath()
        let attributes: [FileAttributeKey: Any]
        do {
            attributes = try FileManager.default.attributesOfItem(atPath: resolved.path)
        } catch {
            throw FileManager.default.fileExists(atPath: resolved.path) ? .fileReadUnknown : .fileReadNoSuchFile
        }
        guard attributes[.type] as? FileAttributeType == .typeRegular,
            let size = (attributes[.size] as? NSNumber)?.int64Value,
            FileManager.default.isReadableFile(atPath: resolved.path)
        else {
            throw .fileReadUnknown
        }
        return HTTPBody(FileChunks(fileURL: resolved, byteCount: size), length: .known(size), iterationBehavior: .multiple)
    }
}

extension URL {
    fileprivate func openedForReading() throws(FileTransferError) -> FileHandle {
        do {
            return try FileHandle(forReadingFrom: self)
        } catch {
            throw FileManager.default.fileExists(atPath: path) ? .fileReadUnknown : .fileReadNoSuchFile
        }
    }
}
