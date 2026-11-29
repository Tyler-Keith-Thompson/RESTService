internal import Parsing

/// Reads delta-seconds, `1*DIGIT` (RFC 9111 §1.2.2), clamped to 2^31 as §1.2.2 has a recipient
/// read a value too large to represent.
struct DeltaSeconds: Parser {
    var body: some Parser<Substring.UTF8View, UInt64> {
        // swift-parsing's `UInt64.parser()` throws on a value past `UInt64.max`, where §1.2.2 has a
        // recipient clamp, so the digits are folded here instead. Clamped after each digit, so the
        // value stays far below where multiplying overflows.
        Prefix(1...) { (byte: UInt8) in (0x30 ... 0x39).contains(byte) }
            .map { digits in
                digits.reduce(0) { value, digit in Swift.min(value * 10 + UInt64(digit - 0x30), .maximumDeltaSeconds) }
            }
    }
}

extension UInt64 {
    // RFC 9111 §1.2.2's 2^31 rather than `UInt64.max`: `ContinuousClock.sleep(for:)` traps ("Not
    // enough bits to represent the passed value") on a Duration whose seconds don't fit an
    // `Int64`, and deadline arithmetic near that bound has limits of its own, so a server's huge
    // value would crash a sleep. 2^31 seconds is far inside both.
    /// The greatest delta-seconds a recipient reads, 2^31 (RFC 9111 §1.2.2).
    static let maximumDeltaSeconds: UInt64 = 1 << 31
}
