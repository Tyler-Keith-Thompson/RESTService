#if canImport(Darwin)
import Foundation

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
/// Two values with the same identifier are equal, whatever else their configurations set, as a
/// process may have only one session for an identifier. So the first value resolved for an
/// identifier in a container makes its session, and later ones resolved in the same container
/// reach that session. Resolve the session in one container, such as `Container.default`.
public struct BackgroundSessionConfiguration: Hashable, Sendable {
    /// The identifier the system knows the session's transfers by, across launches.
    public let identifier: String
    /// The configuration the session is made from.
    public let sessionConfiguration: URLSessionConfiguration

    /// The configuration of a background session made from `sessionConfiguration`.
    ///
    /// - Parameter sessionConfiguration: A configuration from
    ///   `URLSessionConfiguration.background(withIdentifier:)`.
    /// - Throws: ``NotBackgroundConfiguration`` when `sessionConfiguration` has no identifier, as
    ///   one that isn't a background configuration has none.
    public init(_ sessionConfiguration: URLSessionConfiguration) throws(NotBackgroundConfiguration) {
        guard let identifier = sessionConfiguration.identifier else { throw NotBackgroundConfiguration() }
        self.identifier = identifier
        self.sessionConfiguration = sessionConfiguration
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.identifier == rhs.identifier
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(identifier)
    }
}
#endif
