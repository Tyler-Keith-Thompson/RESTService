// An error of its own rather than new cases of RESTServiceError, which says why a request got no
// response: a file that can't be read is the caller's, found before anything is sent, and one that
// can't be written fails after the response arrived. New cases would also break every exhaustive
// switch over RESTServiceError. The case names are Foundation's `CocoaError` codes for the same
// failures; CocoaError itself was rejected, as Foundation reports the same failure with different
// codes and payloads on Apple platforms and Linux.
/// Why a file couldn't be read for an upload or written for a download.
public enum FileTransferError: Error, Hashable, Sendable {
    /// The file to upload doesn't exist.
    case fileReadNoSuchFile
    /// The file to upload exists but couldn't be read: it isn't a regular file, it can't be
    /// opened for reading, a read failed, or it got shorter while it was being sent.
    case fileReadUnknown
    /// The downloaded body couldn't be written to its destination: the destination isn't a file
    /// URL, its directory doesn't exist or can't be written to, a write failed (the disk is
    /// full, say), or the file couldn't be moved onto the destination (a directory is there).
    case fileWriteUnknown
}
