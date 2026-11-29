import Foundation
import HTTPTypes

/// What a client sends: the request's method, target and header fields, and its body.
///
/// A ``RESTService/RequestModifier`` receives one and returns the one sent. Its modifiers return a
/// changed copy and leave the original as it was, so they chain:
///
/// ```swift
/// client.post(url, body: nil) {
///     $0.addingValue("application/json", forHTTPHeaderField: .contentType)
///         .addingValue("Bearer \(token)", forHTTPHeaderField: .authorization)
///         .addingData(payload)
/// }
/// ```
public struct Request: Sendable, Hashable {
    /// The request's body; `nil` when it has none.
    public var body: Data?
    /// The request's method, target and header fields.
    public var httpRequest: HTTPRequest

    /// A request with `body` and `httpRequest`.
    ///
    /// - Parameters:
    ///   - body: The request's body; `nil` for none.
    ///   - httpRequest: The request's method, target and header fields.
    public init(body: Data?, httpRequest: HTTPRequest) {
        self.body = body
        self.httpRequest = httpRequest
    }

    /// This request with `value` as its only field named `name`.
    ///
    /// Every field already named `name` is replaced, as `URLRequest.setValue(_:forHTTPHeaderField:)`
    /// does; names compare case-insensitively. The new field takes the place of the first one it
    /// replaces, or goes last when there was none, and fields with other names keep their values
    /// and order. A `Cookie` value is stored as one field per `; `-separated pair, as `HTTPFields`
    /// stores cookies; reading the name back gives `value`.
    ///
    /// - Parameters:
    ///   - value: The field's value.
    ///   - name: The field's name.
    /// - Returns: A copy of this request with the field set.
    /// - Complexity: O(*n*), where *n* is the number of header fields.
    public func addingValue(_ value: String, forHTTPHeaderField name: HTTPField.Name) -> Request {
        var request = self
        request.httpRequest.headerFields[name] = value
        return request
    }

    /// This request with `data` as its body, replacing any body it had.
    ///
    /// - Parameter data: The body to send.
    /// - Returns: A copy of this request with the body set.
    public func addingData(_ data: Data) -> Request {
        var request = self
        request.body = data
        return request
    }
}
