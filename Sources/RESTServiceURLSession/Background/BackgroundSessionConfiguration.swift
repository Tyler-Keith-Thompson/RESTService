#if canImport(Darwin)
import Foundation
import RESTService

// A value of its own rather than the URLSessionConfiguration itself as the factory's parameter: the
// factory keeps one session per parameter, and two URLSessionConfiguration objects made for the same
// identifier don't compare equal, so a second resolution would make a second session for the
// identifier, which Apple leaves undefined. Equal identifiers make equal values here, so every
// resolution for an identifier in a container reaches that container's one session. Taking the identifier alone was rejected,
// as an app sets the rest of the configuration (`isDiscretionary`, `sessionSendsLaunchEvents`) too.
/// The configuration a background session is made from, identified by its identifier.
///
/// ```swift
/// let configuration = URLSessionConfiguration.background(withIdentifier: "com.example.transfers")
/// configuration.sessionSendsLaunchEvents = true
/// let session = Container.RESTServiceBackgroundSession(try BackgroundSessionConfiguration(configuration))
/// ```
///
/// Each upload and download the session starts carries ``userAgent``, `User-Agent: RESTService` by
/// default, as the client's requests do.
///
/// Two values with the same identifier are equal, whatever else they or their configurations set,
/// their ``userAgent`` included, as a process may have only one session for an identifier. So the first value resolved for an
/// identifier in a container makes its session, and later ones resolved in the same container
/// reach that session. Resolve the session in one container, such as `Container.default`.
public struct BackgroundSessionConfiguration: Hashable, Sendable {
    /// The identifier the system knows the session's transfers by, across launches.
    public let identifier: String
    /// The configuration the session is made from.
    public let sessionConfiguration: URLSessionConfiguration
    // A `let`, as the configuration's other properties are, rather than RESTServiceConfiguration's
    // `var`: the value is the factory's key, and the first one resolved for an identifier makes the
    // session, so a User-Agent changed afterwards would reach no session.
    /// The `User-Agent` each transfer's request starts with, or `nil` for none.
    ///
    /// RFC 9110 §10.1.5 says "A user agent SHOULD send a User-Agent header field in each request
    /// unless specifically configured not to do so." So every upload and download starts with this
    /// value, whatever its origin and method.
    ///
    /// The request modifier receives it in the `HTTPRequest`, so a `User-Agent` it sets replaces
    /// this one, and one it removes isn't sent.
    ///
    /// With `nil`, the session adds no `User-Agent`, so a request carries one only if the request
    /// modifier sets it. The system adds its own to a request without one, and an app can't stop
    /// it, so `nil` sends the session's `User-Agent`: the one in ``sessionConfiguration``'s
    /// `httpAdditionalHeaders`, or else the system's. A `User-Agent` on the request, this one
    /// included, replaces the session's.
    public let userAgent: UserAgent?

    /// The configuration of a background session made from `sessionConfiguration`, whose transfers
    /// carry `userAgent`.
    ///
    /// - Parameters:
    ///   - sessionConfiguration: A configuration from
    ///     `URLSessionConfiguration.background(withIdentifier:)`.
    ///   - userAgent: The `User-Agent` each transfer's request starts with;
    ///     ``/RESTService/UserAgent/restService`` by default, or `nil` for none.
    /// - Throws: ``NotBackgroundConfiguration`` when `sessionConfiguration` has no identifier, as
    ///   one that isn't a background configuration has none.
    public init(
        _ sessionConfiguration: URLSessionConfiguration,
        userAgent: UserAgent? = .restService
    ) throws(NotBackgroundConfiguration) {
        guard let identifier = sessionConfiguration.identifier else { throw NotBackgroundConfiguration() }
        self.identifier = identifier
        self.sessionConfiguration = sessionConfiguration
        self.userAgent = userAgent
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.identifier == rhs.identifier
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(identifier)
    }
}
#endif
