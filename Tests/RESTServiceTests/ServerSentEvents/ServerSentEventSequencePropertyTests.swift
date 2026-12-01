// Property test against a naive reference: any stream built from pieces of the text/event-stream
// format (fields known and unknown, comments, values with spaces, colons, NULL, digits up to
// Int64.max and past it, signs, byte order marks whole or cut short, invalid UTF-8, every line
// ending), cut into chunks anywhere, reads as a plain transcription of WHATWG HTML §9.2.6 reads the whole stream at once:
// decoded to a string (a byte order mark cut short becoming U+FFFD, which starts the first line),
// one leading U+FEFF dropped, split into lines, each line processed in order, with the last event ID
// starting at the ID a third of them resume after. The events, the last event ID and the
// reconnection time must be the reference's.
// propertyCheck draws only each case's seed, with the generator's raw next(); the case's values
// come from a SwiftPRNG generator with that seed through its platform-stable draws, so a failure's
// reported input is a seed that reproduces it on every platform and Swift release, with `seeds`
// set to `Gen<UInt64>.always(<seed>)`.

import Foundation
import Generators
import HTTPTypes
import PropertyBased
import RESTService
import RESTServiceTestSupport
import Sampling
import Testing
import URLMacro

@Suite("ServerSentEventSequence: properties", .timeLimit(.minutes(1)))
struct ServerSentEventSequencePropertyTests {
    /// Field names: the four the spec defines, more than once so they're common, and others.
    static let names: [[UInt8]] = ["data", "data", "data", "event", "id", "retry", "Data", "ID", "foo", "", " data", "dat"].map { Array($0.utf8) }
    /// Pieces of values: text, spaces, colons, digits and signs, Int64.max (one more digit after
    /// it overflows), NULL, a BOM, a two-byte character, a byte that is no UTF-8, and the first
    /// byte of a two-byte character alone.
    static let valuePieces: [[UInt8]] = ["a", "message", " ", ":", "0", "7", "15", "-1", "+5", "1.5", "9223372036854775807", "\u{0}", "\u{FEFF}", "é"].map { Array($0.utf8) } + [[0xFF], [0xC3]]
    /// A byte order mark, which a stream may start with whole or cut short.
    static let byteOrderMark: [UInt8] = [0xEF, 0xBB, 0xBF]
    /// Line endings.
    static let lineEndings: [[UInt8]] = [[0x0A], [0x0D], [0x0D, 0x0A]]

    @Test("Any stream, in any chunks, reads as a naive transcription of WHATWG HTML §9.2.6 reads it whole", .tags(.randomized))
    func matchesReference() async throws {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })
        let url = #URL("https://example.com/events")

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            var stream: [UInt8] = []
            // Up to two leading byte order marks, each whole or only its first one or two bytes.
            for _ in 0 ..< generator.integer(in: 0 ... 2) {
                stream += Self.byteOrderMark.prefix(generator.integer(in: 1 ... 3))
            }
            for _ in 0 ..< generator.integer(in: 0 ... 24) {
                switch generator.integer(in: 0 ..< 10) {
                case 0 ..< 3:
                    // A blank line.
                    break
                case 3:
                    // A comment.
                    stream += Array(":".utf8) + Self.valuePieces[generator.integer(in: 0 ..< Self.valuePieces.count)]
                default:
                    stream += Self.names[generator.integer(in: 0 ..< Self.names.count)]
                    if generator.bernoulli(0.85) {
                        stream += Array(":".utf8)
                        for _ in 0 ..< generator.integer(in: 0 ... 3) {
                            stream += Self.valuePieces[generator.integer(in: 0 ..< Self.valuePieces.count)]
                        }
                    }
                }
                stream += Self.lineEndings[generator.integer(in: 0 ..< Self.lineEndings.count)]
            }
            // Half the streams end partway through a line.
            if generator.bernoulli(0.5) {
                stream += Array("data: cut".utf8)
            }
            var cuts = (0 ..< generator.integer(in: 0 ... 8)).map { _ in generator.integer(in: 0 ... stream.count) }
            cuts.sort()
            let chunks = zip([0] + cuts, cuts + [stream.count]).map { Array(stream[$0 ..< $1]) }
            // A third of the streams resume after an ID.
            let resumedAfter = generator.bernoulli(1.0 / 3.0) ? "41" : ""
            let expected = naiveReading(of: stream, resumingAfter: resumedAfter)
            let body = HTTPBody(AsyncStream { feed in
                for chunk in chunks {
                    feed.yield(ArraySlice(chunk))
                }
                feed.finish()
            }, length: .unknown)
            let streamed = RESTServiceStreamedResponse(response: HTTPResponse(status: .ok, headerFields: [.contentType: "text/event-stream"]), body: body, url: url)
            let sut = try streamed.serverSentEvents(lastEventID: try? LastEventID(resumedAfter))

            var iterator = sut.makeAsyncIterator()
            var actualEvents: [Event] = []
            while let event = try await iterator.next() {
                actualEvents.append(event)
            }

            #expect(actualEvents == expected.events)
            #expect(iterator.lastEventID == expected.lastEventID)
            #expect(iterator.reconnectionTime == expected.reconnectionTime)
        }
    }

    @Test("Any ID parses exactly when it is non-empty with no control character and no space or tab at either end, and sends as itself", .tags(.randomized))
    func lastEventIDMatchesReference() async throws {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })
        let pieces: [String] = ["a", "7", " ", "\t", "-", ":", "é", "日", "\u{0}", "\u{1}", "\u{1F}", "\u{7F}", "\n", "\r", "\u{FEFF}"]

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            let id = (0 ..< generator.integer(in: 0 ... 6)).map { _ in pieces[generator.integer(in: 0 ..< pieces.count)] }.joined()
            let bytes = Array(id.utf8)
            let isSpaceOrTab = { (byte: UInt8) in byte == 0x20 || byte == 0x09 }
            let expectedValid = !bytes.isEmpty
                && bytes.allSatisfy { $0 == 0x09 || ($0 >= 0x20 && $0 != 0x7F) }
                && !isSpaceOrTab(bytes[0])
                && !isSpaceOrTab(bytes[bytes.count - 1])

            let actual = try? LastEventID(id)

            #expect((actual != nil) == expectedValid)
            if let actual {
                let reparsed = try LastEventID(actual.fieldValue)
                #expect(actual.id == id)
                #expect(reparsed == actual)
            }
        }
    }
}

/// What WHATWG HTML §9.2.6 reads from `stream`, transcribed plainly: the whole stream decoded at
/// once, then each line processed in turn, a blank line dispatching. The last event ID buffer
/// starts at the ID the stream resumed after, as browsers start it.
private func naiveReading(of stream: [UInt8], resumingAfter resumedAfter: String) -> (events: [Event], lastEventID: String, reconnectionTime: Duration?) {
    // "Streams must be decoded using the UTF-8 decode algorithm", which "strips one leading UTF-8
    // Byte Order Mark (BOM), if any".
    var scalars = Array(String(decoding: stream, as: UTF8.self).unicodeScalars)
    if scalars.first == "\u{FEFF}" {
        scalars.removeFirst()
    }
    // Lines end at CRLF, at LF, or at CR; the text after the last end is no line. Lines are kept
    // as scalars, not Characters, so a colon followed by a combining mark is still a colon.
    var lines: [[Unicode.Scalar]] = []
    var line: [Unicode.Scalar] = []
    var index = 0
    while index < scalars.count {
        let scalar = scalars[index]
        if scalar == "\r" || scalar == "\n" {
            lines.append(line)
            line = []
            if scalar == "\r", index + 1 < scalars.count, scalars[index + 1] == "\n" {
                index += 1
            }
        } else {
            line.append(scalar)
        }
        index += 1
    }
    var events: [Event] = []
    var data: [Unicode.Scalar] = []
    var type = ""
    var idBuffer = resumedAfter
    var lastEventID = resumedAfter
    var reconnectionTime: Duration?
    var blockRetry: Duration?
    for line in lines {
        if line.isEmpty {
            lastEventID = idBuffer
            if !data.isEmpty {
                if data.last == "\n" {
                    data.removeLast()
                }
                events.append(Event(type: type.isEmpty ? "message" : type, data: String(String.UnicodeScalarView(data)), id: lastEventID.isEmpty ? nil : lastEventID, retry: blockRetry))
            }
            data = []
            type = ""
            blockRetry = nil
            continue
        }
        if line.first == ":" {
            continue
        }
        let nameScalars: ArraySlice<Unicode.Scalar>
        var valueScalars: ArraySlice<Unicode.Scalar>
        if let colon = line.firstIndex(of: ":") {
            nameScalars = line[..<colon]
            valueScalars = line[(colon + 1)...]
            if valueScalars.first == " " {
                valueScalars.removeFirst()
            }
        } else {
            nameScalars = line[...]
            valueScalars = []
        }
        let name = String(String.UnicodeScalarView(nameScalars))
        let value = String(String.UnicodeScalarView(valueScalars))
        switch name {
        case "event":
            type = value
        case "data":
            data += valueScalars + ["\n"]
        case "id":
            if !valueScalars.contains("\u{0}") {
                idBuffer = value
            }
        case "retry":
            // ASCII digits only. §9.2.6 sets no upper bound, so a value past what milliseconds in
            // an Int64 hold, the only digits Int64(_:) refuses, is the most it holds.
            if !valueScalars.isEmpty, valueScalars.allSatisfy({ ("0" ... "9").contains($0) }) {
                let milliseconds = Int64(value) ?? .max
                reconnectionTime = .milliseconds(milliseconds)
                blockRetry = .milliseconds(milliseconds)
            }
        default:
            break
        }
    }
    return (events, lastEventID, reconnectionTime)
}
