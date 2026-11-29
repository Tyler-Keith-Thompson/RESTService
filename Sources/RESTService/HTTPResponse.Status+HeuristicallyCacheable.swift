import HTTPTypes

extension HTTPResponse.Status {
    /// Whether a cache may store a response with this status and reuse it without explicit
    /// freshness information: the statuses RFC 9110 §15.1 calls heuristically cacheable, 200, 203,
    /// 204, 206, 300, 301, 308, 404, 405, 410, 414 and 501.
    ///
    /// A response with any other status is reused from a cache only when its header fields allow
    /// it (RFC 9111 §4.2.2).
    ///
    /// - Complexity: O(1).
    public var isHeuristicallyCacheable: Bool {
        switch code {
        case 200, 203, 204, 206, 300, 301, 308, 404, 405, 410, 414, 501: true
        default: false
        }
    }
}
