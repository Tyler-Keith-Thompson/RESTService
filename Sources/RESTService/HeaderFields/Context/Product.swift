/// A product identifier (RFC 9110 §10.1.5): the name of a piece of software and, optionally, its
/// version, as `User-Agent` and `Server` fields list them.
///
/// RFC 9110 §10.1.5 defines it:
///
/// > `product         = token ["/" product-version]`
/// > `product-version = token`
///
/// and says what a sender puts in it:
///
/// > A sender SHOULD NOT generate information in product-version that is not a version
/// > identifier (i.e., successive versions of the same product name ought to differ only in the
/// > product-version portion of the product identifier).
///
/// `CERN-LineMode/2.15` is the product `CERN-LineMode` at version `2.15`:
///
/// ```swift
/// let product = try Product(name: "CERN-LineMode", version: "2.15")
/// ```
///
/// Equality compares the name and the version exactly, as RFC 9110 gives neither a
/// case-insensitive comparison.
public struct Product: Hashable, Sendable {
    /// The product's name, a token, such as `CERN-LineMode`.
    public let name: String
    /// The product's version, a token, such as `2.15`, or `nil` when the identifier has none.
    public let version: String?

    /// The product `name` at `version`.
    ///
    /// - Parameters:
    ///   - name: A token (RFC 9110 §5.6.2): one or more letters, digits and the fifteen symbols
    ///     §5.6.2 lists, such as `-`, `.` and `_`.
    ///   - version: A token, or `nil` for a product sent without a version.
    /// - Throws: ``MalformedContextField`` when `name`, or `version` when there is one, is not a
    ///   token, such as an empty string or one holding a space or a `/`.
    /// - Complexity: O(*n*), where *n* is the length of `name` and `version` in UTF-8.
    public init(name: String, version: String? = nil) throws(MalformedContextField) {
        // product = token ["/" product-version], product-version = token (RFC 9110 §10.1.5).
        guard name.utf8.isToken, version?.utf8.isToken ?? true else { throw MalformedContextField() }
        self.init(uncheckedName: name, version: version)
    }

    /// A product whose name and version the caller has already checked.
    init(uncheckedName name: String, version: String?) {
        self.name = name
        self.version = version
    }
}

extension Product {
    /// The product as it is sent: the name, then `/` and the version when it has one.
    var fieldValue: String {
        version.map { "\(name)/\($0)" } ?? name
    }
}
