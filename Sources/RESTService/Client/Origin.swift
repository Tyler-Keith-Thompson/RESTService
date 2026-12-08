import Foundation

// `package` rather than internal: the URLSession transport's redirect delegate compares origins
// the same way the client does, and one definition keeps the two from drifting.
/// A URL's origin as RFC 6454 §4 computes it: its scheme and host, lowercased, and its port, where
/// a missing port is the scheme's default (80 for http, 443 for https).
///
/// So `https://api.example.com:443` and `HTTPS://API.example.com` have the origin of
/// `https://api.example.com`, while another scheme, host or port is another origin.
package struct Origin: Hashable, Sendable {
    /// The URL's scheme, lowercased; `nil` for none.
    package var scheme: String?
    /// The URL's host, lowercased; `nil` for none.
    package var host: String?
    /// The URL's port, or its scheme's default when it names none; `nil` for neither.
    package var port: Int?

    /// The origin of `url`.
    package init(_ url: URL) {
        scheme = url.scheme?.lowercased()
        host = url.host?.lowercased()
        let defaultPort: Int? = switch scheme {
        case "http": 80
        case "https": 443
        default: nil
        }
        port = url.port ?? defaultPort
    }
}
