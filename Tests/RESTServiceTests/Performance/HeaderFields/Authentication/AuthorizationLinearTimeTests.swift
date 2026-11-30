import HTTPTypes
import RESTService
import Testing

@Suite("Authorization parses hostile input in linear time", .timeLimit(.minutes(1)))
struct AuthorizationLinearTimeTests {
    // The token68 is letters, then padding, then an `x` no token68 may hold after padding: the
    // token68 alternative reads the whole run before giving way, and the auth-param alternative
    // reads it again as a name followed by `=`, so this is the input where both read the most.
    @Test("Basic credentials of 1 MB of token68 characters and then x fail in linear time: twice the characters take less than three times as long")
    func token68ThenStrayByte() throws {
        let length: Int = 1 << 20
        let scheme: String = "Basic "
        let letter: String = "a"
        let padding: String = "="
        let strayByte: String = "x"
        let runs: Int = 9
        let maximumRatio: Double = 3
        let value: String = scheme + String(repeating: letter, count: length / 2) + String(repeating: padding, count: length / 2) + strayByte
        let doubledValue: String = scheme + String(repeating: letter, count: length) + String(repeating: padding, count: length) + strayByte
        let fields = HTTPFields([HTTPField(name: .authorization, value: value)])
        let doubledFields = HTTPFields([HTTPField(name: .authorization, value: doubledValue)])
        // Elapsed time is what this test measures, not something it waits on, so it reads
        // ContinuousClock directly rather than a clock registered on Container.
        let clock = ContinuousClock()
        func parse(_ fields: HTTPFields) {
            _ = try? fields.value(Authorization.self)
        }
        parse(fields)
        parse(doubledFields)

        // Each round times both sizes back to back, so a burst of load from elsewhere slows both
        // sizes' runs alike rather than one size's, and the fastest of each still escapes it.
        let rounds = (0 ..< runs).map { _ in (clock.measure { parse(fields) }, clock.measure { parse(doubledFields) }) }
        let durations = rounds.map(\.0)
        let doubledDurations = rounds.map(\.1)

        let fastest = try #require(durations.min())
        let doubledFastest = try #require(doubledDurations.min())
        let actual: Double = doubledFastest / fastest
        #expect(actual < maximumRatio, "Ratio \(actual): 1 MB took \(fastest), 2 MB took \(doubledFastest)")
    }
}
