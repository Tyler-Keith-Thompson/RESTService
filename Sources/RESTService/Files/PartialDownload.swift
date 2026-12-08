#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Android)
import Android
#elseif canImport(WASILibc)
import WASILibc
#elseif os(Windows)
import WinSDK
#endif
import Foundation

// The body goes to a file of its own in the destination's directory, and is moved onto the
// destination only once it has all arrived, so the destination holds either what it held before or
// the whole body, never part of one. The same directory keeps the move on one file system, where
// rename(2) (MoveFileExW on Windows) replaces the destination in one step; FileManager's `moveItem` refuses a destination
// that exists, and removing it first would leave a moment with neither file.
//
// A class for its handle, which a closure the client runs writes through, and for its deinit, which
// removes a file no one moved or discarded. @unchecked because FileHandle isn't Sendable on Apple
// platforms: the download writes from one task at a time, its consumer's, and moves or discards
// the file only after the consumer has returned, so `isMoved` is never read and written at once.
//
// The tests write to real files in a temporary directory of their own rather than through a
// @Mockable file system: it is local, fast and deterministic, and a sociable test then checks what
// a caller would find on disk. That leaves these FileTransferError paths untested, as a real disk
// can't be made to fail on demand: a write failing partway (a full disk), `synchronize()` or
// `close()` failing before the move, and the directory's fsync failing after it. If they need
// pinning, a @Mockable file system (create, write, sync, close, rename) is the seam to add, with
// this type writing through it.
/// A download's body as it is written: a file beside the destination, moved onto it once the body
/// has all arrived, or removed.
final class PartialDownload: @unchecked Sendable {
    /// Where the body goes once it has all arrived.
    let destination: URL
    /// The file the body is written to as it arrives.
    private let fileURL: URL
    private let handle: FileHandle
    /// Whether the file has been moved onto the destination, so there is nothing left to remove.
    private var isMoved = false

    /// An empty file beside `destination`, to write its body to.
    ///
    /// - Throws: ``FileTransferError/fileWriteUnknown`` when `destination` isn't a file URL, or
    ///   the file can't be made in its directory.
    init(writingTo destination: URL) throws(FileTransferError) {
        guard destination.isFileURL else { throw .fileWriteUnknown }
        let fileURL = destination.deletingLastPathComponent()
            .appendingPathComponent(".\(destination.lastPathComponent).\(UUID().uuidString).download")
        guard FileManager.default.createFile(atPath: fileURL.path, contents: nil),
            let handle = try? FileHandle(forWritingTo: fileURL)
        else {
            try? FileManager.default.removeItem(at: fileURL)
            throw .fileWriteUnknown
        }
        self.destination = destination
        self.fileURL = fileURL
        self.handle = handle
    }

    /// Appends `bytes` to the file.
    ///
    /// - Throws: ``FileTransferError/fileWriteUnknown`` when the write fails.
    func write(_ bytes: ArraySlice<UInt8>) throws(FileTransferError) {
        do {
            try handle.write(contentsOf: bytes)
        } catch {
            throw .fileWriteUnknown
        }
    }

    /// Closes the file and moves it onto the destination, replacing whatever is there.
    ///
    /// - Throws: ``FileTransferError/fileWriteUnknown`` when the file can't be closed or moved,
    ///   and removes it.
    func complete() throws(FileTransferError) {
        do {
            try handle.synchronize()
            try handle.close()
        } catch {
            discard()
            throw .fileWriteUnknown
        }
        guard fileURL.move(replacing: destination) else {
            discard()
            throw .fileWriteUnknown
        }
        isMoved = true
        // rename(2) changes the directory, not the file, so the directory is synced too, or a
        // crash soon after could leave the old file, or none, under the destination's name. Not
        // thrown when it fails: the body is already at the destination, whole, so throwing would
        // report a download that happened as failed, with no way to put the old file back. A
        // file system that can't sync a directory (EINVAL on some) has nothing more to give.
        destination.deletingLastPathComponent().synchronizeDirectory()
    }

    /// Closes and removes the file, leaving the destination as it was; does nothing once the file
    /// has been moved.
    func discard() {
        guard !isMoved else { return }
        try? handle.close()
        try? FileManager.default.removeItem(at: fileURL)
    }

    // A backstop for a download cancelled after the file was made but before the request started,
    // where no event of the chain runs: the file goes when the work lets go of it.
    deinit {
        discard()
    }
}

extension URL {
    /// Moves the file onto `destination` in one step, replacing whatever is there; `false` when it
    /// can't.
    fileprivate func move(replacing destination: URL) -> Bool {
        withUnsafeFileSystemRepresentation { from in
            destination.withUnsafeFileSystemRepresentation { to in
                guard let from, let to else { return false }
                #if os(Windows)
                // The C runtime's rename refuses a destination that exists on Windows, so the move
                // is MoveFileExW's: MOVEFILE_REPLACE_EXISTING replaces the destination, as
                // rename(2) does, and MOVEFILE_WRITE_THROUGH returns only once the move is on
                // disk, which stands in for the directory's fsync below. The file system
                // representation is UTF-8 there, and the wide API wants UTF-16.
                return String(cString: from).withCString(encodedAs: UTF16.self) { from in
                    String(cString: to).withCString(encodedAs: UTF16.self) { to in
                        MoveFileExW(from, to, DWORD(MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH))
                    }
                }.boolValue
                #else
                return rename(from, to) == 0
                #endif
            }
        }
    }

    // open(2) with O_RDONLY, as a directory can't be opened for writing, then fsync(2) and close(2).
    // Package access, as RESTServiceURLSession's background session moves its downloads the same
    // way.
    package func synchronizeDirectory() {
        #if os(Windows)
        // Windows has no documented way to sync a directory's entries, as fsync(2) on a
        // directory does. The move itself was written through instead (MOVEFILE_WRITE_THROUGH).
        #else
        withUnsafeFileSystemRepresentation { path in
            guard let path else { return }
            let descriptor = open(path, O_RDONLY)
            guard descriptor >= 0 else { return }
            _ = fsync(descriptor)
            _ = close(descriptor)
        }
        #endif
    }
}
