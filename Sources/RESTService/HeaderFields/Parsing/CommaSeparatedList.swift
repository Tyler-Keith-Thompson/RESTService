internal import Parsing

/// Reads a list of what `Element` reads, `#element` (RFC 9110 §5.6.1), as §5.6.1.2 has a
/// recipient read one: elements separated by commas with optional whitespace around each, empty
/// elements skipped, and optional whitespace around the whole list.
///
/// A list of no elements, or of empty elements only, reads as none. The list ends where the next
/// byte after an element and its whitespace is not a comma; the caller decides what may follow.
///
/// `Element` must not read anything that starts with a comma, a space or a horizontal tab, nor
/// succeed on no input; every rule a field list holds starts with a token character, `<` or `"`.
///
/// - Complexity: O(*n*) in the length of the input, plus the cost of the elements read; a run of
///   empty elements costs a byte test per byte.
struct CommaSeparatedList<Element: Parser>: Parser where Element.Input == Substring.UTF8View {
    let element: Element

    /// A list of what `element` reads.
    init(@ParserBuilder<Substring.UTF8View> element: () -> Element) {
        self.element = element()
    }

    var body: some Parser<Substring.UTF8View, [Element.Output]> {
        // #element => [ element ] *( OWS "," OWS [ element ] ) (RFC 9110 §5.6.1.2). An element
        // that fails is backtracked once and the list ends there, so no byte is read more than a
        // bounded number of times.
        Parse {
            OptionalWhitespace()
            Many(into: [Element.Output]()) { (elements: inout [Element.Output], element: Element.Output?) in
                if let element { elements.append(element) }
            } element: {
                Optionally { element }
            } separator: {
                // A run of empty elements, `OWS "," OWS` repeated with nothing between, is read
                // as one separator rather than as elements that fail: each failure builds and
                // frees a parsing error, microseconds against a byte test's nanoseconds. No
                // element starts with a comma or OWS, so the list reads the same elements. The
                // run isn't capped: at a byte test each, empty elements cost no more than other
                // bytes, so §5.6.1.2's denial-of-service concern doesn't call for a limit.
                OptionalWhitespace()
                ",".utf8
                Skip {
                    Prefix { (byte: UInt8) in
                        byte == UInt8(ascii: ",") || byte == UInt8(ascii: " ") || byte == UInt8(ascii: "\t")
                    }
                }
            }
            OptionalWhitespace()
        }
    }
}
