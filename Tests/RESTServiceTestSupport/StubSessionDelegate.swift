#if canImport(Darwin)
import Foundation

/// The delegate of every stubbed session on Apple platforms, which passes each call on to the
/// delegate the test gave the session and tells the session's stub how each redirect was decided.
///
/// A task delegate that decides redirects itself, without asking the session's delegate, keeps
/// the decision from the stub, so a redirect it refuses never gets an answer.
/// The client's `RedirectDelegate` asks the session's delegate.
final class StubSessionDelegate: NSObject, URLSessionTaskDelegate {
    /// The delegate the test gave the session, if any.
    private let delegate: (any URLSessionDelegate)?
    /// The identity of the session's stub protocol class.
    private let protocolClass: ObjectIdentifier

    /// A delegate for the session whose stub protocol class is `protocolClass`, passing calls on
    /// to `delegate`.
    init(passingTo delegate: (any URLSessionDelegate)?, protocolClass: ObjectIdentifier) {
        self.delegate = delegate
        self.protocolClass = protocolClass
    }

    // Every other delegate method goes to the test's delegate through Objective-C forwarding:
    // URLSession checks `responds(to:)` before each optional call, so this delegate answers for
    // every method the test's delegate implements.
    override func responds(to selector: Selector!) -> Bool {
        super.responds(to: selector) || delegate?.responds(to: selector) == true
    }

    override func forwardingTarget(for selector: Selector!) -> Any? {
        delegate?.responds(to: selector) == true ? delegate : nil
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        let protocolClass = protocolClass
        let taskIdentifier = task.taskIdentifier
        // The stub delivers a refused redirect before the session hears the refusal: after that,
        // the session ignores the stub's answer.
        let decide: @Sendable (URLRequest?) -> Void = { decision in
            StubRegistry.decide(onRedirectOf: taskIdentifier, session: protocolClass, refused: decision == nil)
            completionHandler(decision)
        }
        // Apple's method is optional; a delegate without it lets the redirect be followed, as
        // URLSession does with no delegate.
        guard let taskDelegate = delegate as? URLSessionTaskDelegate else {
            return decide(request)
        }
        taskDelegate.urlSession?(session, task: task, willPerformHTTPRedirection: response, newRequest: request, completionHandler: decide)
            ?? decide(request)
    }
}
#endif
