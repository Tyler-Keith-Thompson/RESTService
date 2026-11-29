// The README's examples, verbatim, so the README cannot drift from the code.

import RESTService
import Testing

@Suite("README examples")
struct READMEExamplesTests {
    // The Usage example is the import above, so this file compiling is the check. The test exists
    // because a test target that runs no tests fails.
    @Test("Usage: import RESTService compiles")
    func usage() {}
}
