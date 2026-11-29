extension UInt64 {
    // RFC 9111 §1.2.2's 2^31 rather than `UInt64.max`: `ContinuousClock.sleep(for:)` traps ("Not
    // enough bits to represent the passed value") on a Duration whose seconds don't fit an
    // `Int64`, and deadline arithmetic near that bound has limits of its own, so a server's huge
    // value would crash a sleep. 2^31 seconds is far inside both.
    /// The greatest delta-seconds a recipient reads, 2^31 (RFC 9111 §1.2.2).
    static let maximumDeltaSeconds: UInt64 = 1 << 31

    /// Reads delta-seconds, `1*DIGIT` (RFC 9111 §1.2.2), clamped to 2^31 as §1.2.2 has a recipient
    /// read a value too large to represent, or gives `nil` when `bytes` is empty or holds anything
    /// but ASCII digits.
    ///
    /// - Complexity: O(*n*), where *n* is the number of bytes.
    init?(deltaSeconds bytes: some Collection<UInt8>) {
        guard !bytes.isEmpty else { return nil }
        var value: UInt64 = 0
        for byte in bytes {
            guard (0x30 ... 0x39).contains(byte) else { return nil }
            // Clamped after each digit, so the value stays far below where multiplying overflows.
            // Every digit is still checked after it saturates, so `99…9x` stays malformed.
            value = Swift.min(value * 10 + UInt64(byte - 0x30), .maximumDeltaSeconds)
        }
        self = value
    }
}
