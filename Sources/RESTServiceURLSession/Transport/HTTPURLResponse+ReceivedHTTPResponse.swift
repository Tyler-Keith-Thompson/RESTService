import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import HTTPTypes
import HTTPTypesFoundation

extension HTTPURLResponse {
    // HTTPTypesFoundation's `httpResponse` makes each field from the text `allHeaderFields`
    // reports, read as ISO-8859-1: each scalar up to U+00FF becomes the byte of the same number,
    // and any other becomes SP (`HTTPField(name:isoLatin1Value:)`, HTTPTypes+ISOLatin1.swift in
    // swift-http-types 1.8.0). That matches Apple's URLSession, which reports every byte of a
    // field value as the scalar of the same number, so the bytes on the wire arrive intact, obs-text
    // that isn't UTF-8 included. swift-corelibs-foundation 6.4.3 decodes each field line as UTF-8
    // instead (`String(data:encoding: .utf8)` in Message.swift's `byAppending(headerLine:)`), so
    // there the ISO-8859-1 reading narrows `caf` C3 A9, reported as `café`, to the byte E9, and
    // turns a scalar past U+00FF into SP. So on Linux each value is made from its text's UTF-8,
    // which are the bytes the server sent. A line that isn't UTF-8 fails the whole transfer there
    // before any of this runs.
    /// The response as an `HTTPResponse` whose field values hold the bytes the session received,
    /// or `nil` when its status is outside 0 through 999, which no `HTTPResponse` holds.
    var receivedHTTPResponse: HTTPResponse? {
        #if canImport(FoundationNetworking)
        guard var response = httpResponse else { return nil }
        response.headerFields = utf8HeaderFields
        return response
        #else
        httpResponse
        #endif
    }
}

#if canImport(FoundationNetworking)
extension HTTPURLResponse {
    // As HTTPTypesFoundation's `httpResponse` reads them (URLResponse+HTTPTypes.swift in
    // swift-http-types 1.8.0): only `String` names and values, one field per name with the value
    // Foundation joined, and a name that isn't a token left out. `HTTPField(name:value:)`
    // legalizes the value as `HTTPField(name:isoLatin1Value:)` does, through the same
    // `HTTPField.Value(legalize:)`, so each CR, LF, NUL and other control but HTAB becomes SP, and
    // no field line is split or injected (RFC 9110 §5.5). Sorted by name so the fields' order
    // doesn't follow the dictionary's.
    fileprivate var utf8HeaderFields: HTTPFields {
        let fields = allHeaderFields as? [String: String] ?? [:]
        return HTTPFields(
            fields.sorted { $0.key < $1.key }.compactMap { name, value in
                HTTPField.Name(name).map { HTTPField(name: $0, value: value) }
            }
        )
    }
}
#endif
