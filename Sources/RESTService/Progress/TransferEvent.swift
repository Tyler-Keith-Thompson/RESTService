// One enum of what can be true while work runs, rather than optional progress beside an optional
// output. The progress cases take Alamofire's names, `uploadProgress` and `downloadProgress`, so
// the request's body and the response's are told apart as Alamofire and URLSession
// (`countOfBytesSent`, `countOfBytesReceived`) tell them apart.
/// What a unit of work reports while it runs, read from
/// ``Afluent/AsynchronousUnitOfWork/transferEvents()``: how much of each body has been
/// transferred, then its output.
public enum TransferEvent<Output: Sendable>: Sendable {
    /// How much of the request's body the transport has read to send.
    case uploadProgress(TransferProgress)
    /// How much of the response's body has been read.
    case downloadProgress(TransferProgress)
    /// The work finished with this output.
    case completed(Output)
}

extension TransferEvent: Equatable where Output: Equatable {}

extension TransferEvent: Hashable where Output: Hashable {}
