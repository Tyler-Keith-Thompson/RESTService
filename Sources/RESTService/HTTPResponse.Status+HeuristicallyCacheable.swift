import HTTPTypes

extension HTTPResponse.Status {
    /// Whether a cache may reuse a response with this status with heuristic expiration, when the
    /// response gives no explicit freshness information.
    ///
    /// These are the statuses RFC 9110 §15.1 calls heuristically cacheable (200, 203, 204, 206,
    /// 300, 301, 308, 404, 405, 410, 414 and 501), plus 451, which RFC 7725 §3 calls "cacheable by
    /// default", the earlier name for the same thing (RFC 9111 §4.2.2).
    ///
    /// The status alone doesn't decide reuse. RFC 9110 §15.1 applies it "unless otherwise
    /// indicated by the method definition or explicit cache controls": a response to a method
    /// whose responses aren't cacheable, such as most POST, PUT and DELETE responses
    /// (RFC 9110 §9.3), or one carrying `Cache-Control: no-store`, isn't reused. A cache stores a
    /// 206 Partial Content or a 304 Not Modified only if it understands that status (RFC 9111 §3),
    /// as both stand for part of, or an update to, a stored response rather than one of their own.
    /// A response with any other status is reused only when its header fields allow it
    /// (RFC 9111 §3, §4.2.2).
    ///
    /// - Complexity: O(1).
    public var isHeuristicallyCacheable: Bool {
        switch code {
        case 200, 203, 204, 206, 300, 301, 308, 404, 405, 410, 414, 451, 501: true
        default: false
        }
    }
}
