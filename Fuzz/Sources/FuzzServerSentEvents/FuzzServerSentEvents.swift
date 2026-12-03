// ServerSentEventSequence and LastEventID against a model. Most inputs build one event stream:
// an optional byte order mark or two, then lines strung from pieces of the text/event-stream
// format (the four field names and others, comments, blank lines, values with spaces, colons,
// digits, signs, Int64.max, NULL, a byte order mark, two-byte and invalid UTF-8), each ended by
// LF, CR or CRLF, maybe a last line cut off, with up to three bytes inserted, replaced or removed
// (mostly CR, LF, colon, space or a UTF-8 lead byte). The stream is cut into chunks at any points,
// empty chunks included, and read through the sequence, resumed after an ID or not.
//
// The events, the iterator's last event ID and its reconnection time must be what a naive
// transcription of WHATWG HTML §9.2.6 reads from the whole stream at once: decoded to scalars, one
// leading U+FEFF dropped, split at CRLF, LF or CR, each line processed in turn, the last event ID
// buffer starting at the resumed ID. Reading the same body again gives the same. The rest of the
// inputs check LastEventID on strings of pieces: it parses exactly when the reference says the ID
// is non-empty with no control character and no space or tab at either end, to that ID, and its
// field value parses back to it. Nothing may trap.

import Dispatch
import Foundation
import FuzzSupport
import HTTPTypes
import RESTService
import Synchronization

@main
enum FuzzServerSentEvents {
    static func main() {
        runFuzzer(fuzz)
    }

    static let names: [[UInt8]] = ["data", "data", "event", "id", "retry", "Data", "foo", "", " data"].map { Array($0.utf8) }
    static let valuePieces: [[UInt8]] = ["a", " ", ":", "0", "7", "15", "-1", "+5", "9223372036854775807", "\u{0}", "\u{FEFF}", "é"].map { Array($0.utf8) } + [[0xFF], [0xC3]]
    static let lineEndings: [[UInt8]] = [[0x0A], [0x0D], [0x0D, 0x0A]]
    // LF, CR, colon, space, a letter, NUL, a UTF-8 lead byte, and the first byte of a BOM.
    static let grammarBytes: [UInt8] = [0x0A, 0x0D, 0x3A, 0x20, 0x61, 0x00, 0xC3, 0xEF]
    static let idPieces: [String] = ["a", "7", " ", "\t", ":", "é", "\u{0}", "\u{1}", "\u{7F}", "\n", "\r", "\u{FEFF}"]

    static func fuzz(_ input: inout FuzzInput) {
        guard input.int(below: 4) != 0 else {
            checkLastEventID(&input)
            return
        }
        var stream: [UInt8] = []
        for _ in 0 ..< input.int(below: 3) {
            stream += [0xEF, 0xBB, 0xBF]
        }
        for _ in 0 ..< input.int(in: 0 ... 12) {
            switch input.int(below: 10) {
            case 0 ..< 3:
                break
            case 3:
                stream += Array(":".utf8) + valuePieces[input.int(below: valuePieces.count)]
            default:
                stream += names[input.int(below: names.count)]
                if input.int(below: 8) != 0 {
                    stream += Array(":".utf8)
                    for _ in 0 ..< input.int(below: 4) {
                        stream += valuePieces[input.int(below: valuePieces.count)]
                    }
                }
            }
            stream += lineEndings[input.int(below: lineEndings.count)]
        }
        if input.int(below: 2) == 0 {
            stream += Array("data: cut".utf8)
        }
        for _ in 0 ..< input.int(below: 4) {
            let position = input.int(below: stream.count + 1)
            let byte = input.int(below: 4) == 0 ? UInt8(input.byte()) : grammarBytes[input.int(below: grammarBytes.count)]
            switch input.int(below: 3) {
            case 0: stream.insert(byte, at: position)
            case 1 where position < stream.count: stream[position] = byte
            default: if position < stream.count { stream.remove(at: position) }
            }
        }
        let cuts = (0 ..< input.int(below: 6)).map { _ in stream.isEmpty ? 0 : input.byte() % (stream.count + 1) }.sorted()
        let chunks = zip([0] + cuts, cuts + [stream.count]).map { Array(stream[$0 ..< $1]) }
        let resumedAfter = input.int(below: 3) == 0 ? "41" : ""

        let expected = Reference(stream, resumingAfter: resumedAfter)
        let actual = read(chunks, resumingAfter: resumedAfter)
        let again = read(chunks, resumingAfter: resumedAfter)

        check(actual.events == expected.events, "\(stream) in \(chunks.count) chunks read as \(actual.events), the reference read \(expected.events)")
        check(actual.lastEventID == expected.lastEventID, "\(stream): last event ID \(actual.lastEventID.debugDescription), the reference's \(expected.lastEventID.debugDescription)")
        check(actual.reconnectionTime == expected.reconnectionTime, "\(stream): reconnection time \(String(describing: actual.reconnectionTime)), the reference's \(String(describing: expected.reconnectionTime))")
        check(again == actual, "\(stream) read again as \(again), not \(actual)")
    }

    /// Checks LastEventID on an ID strung from pieces against the reference.
    static func checkLastEventID(_ input: inout FuzzInput) {
        let id = (0 ..< input.int(in: 0 ... 6)).map { _ in idPieces[input.int(below: idPieces.count)] }.joined()
        let bytes = Array(id.utf8)
        let isSpaceOrTab = { (byte: UInt8) in byte == 0x20 || byte == 0x09 }
        let expected = !bytes.isEmpty
            && bytes.allSatisfy { $0 == 0x09 || ($0 >= 0x20 && $0 != 0x7F) }
            && !isSpaceOrTab(bytes[0])
            && !isSpaceOrTab(bytes[bytes.count - 1])
        let actual = try? LastEventID(id)
        // The same ID as bytes through HTTPFields, as UTF-8 and with each character from
        // U+0080 through U+00FF as one byte, so it isn't UTF-8 (RFC 9110 §5.5).
        checkFieldBytes(LastEventID.self, bytes, context: ())
        checkFieldBytes(LastEventID.self, isoLatin1Spelling(id), context: ())
        check((actual != nil) == expected, "\(id.debugDescription) parsed as \(String(describing: actual)), the reference says \(expected)")
        if let actual {
            check(actual.id == id, "\(id.debugDescription) parsed to the ID \(actual.id.debugDescription)")
            check((try? LastEventID(actual.fieldValue)) == actual, "\(actual.fieldValue.debugDescription) didn't parse back to \(actual)")
        }
    }

    /// What reading `chunks` through the sequence gives.
    struct Reading: Equatable, Sendable {
        var events: [Event] = []
        var lastEventID = ""
        var reconnectionTime: Duration?
    }

    /// Reads `chunks` as a response's body, from the fuzzer's synchronous callback.
    static func read(_ chunks: [[UInt8]], resumingAfter resumedAfter: String) -> Reading {
        let box = Box()
        let done = DispatchSemaphore(value: 0)
        Task {
            let body = HTTPBody(AsyncStream { feed in
                for chunk in chunks {
                    feed.yield(ArraySlice(chunk))
                }
                feed.finish()
            }, length: .unknown)
            let streamed = RESTServiceStreamedResponse(
                response: HTTPResponse(status: .ok, headerFields: [.contentType: "text/event-stream"]),
                body: body,
                url: URL(fileURLWithPath: "/")
            )
            var reading = Reading()
            do {
                var iterator = try streamed.serverSentEvents(lastEventID: try? LastEventID(resumedAfter)).makeAsyncIterator()
                while let event = try await iterator.next() {
                    reading.events.append(event)
                }
                reading.lastEventID = iterator.lastEventID
                reading.reconnectionTime = iterator.reconnectionTime
            } catch {
                check(false, "reading \(chunks) threw \(error)")
            }
            box.reading.withLock { $0 = reading }
            done.signal()
        }
        done.wait()
        // The task sets the reading before it signals, and the wait returns only after the signal.
        return box.reading.withLock { $0! }
    }

    /// Where the task reading the stream leaves what it read.
    final class Box: Sendable {
        let reading = Mutex<Reading?>(nil)
    }
}

/// What WHATWG HTML §9.2.6 reads from a whole stream, transcribed plainly.
struct Reference {
    var events: [Event] = []
    var lastEventID: String
    var reconnectionTime: Duration?

    init(_ stream: [UInt8], resumingAfter resumedAfter: String) {
        lastEventID = resumedAfter
        // Decoded as UTF-8, which strips one leading byte order mark.
        var scalars = Array(String(decoding: stream, as: UTF8.self).unicodeScalars)
        if scalars.first == "\u{FEFF}" {
            scalars.removeFirst()
        }
        // Lines end at CRLF, LF or CR; the text after the last end is no line.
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
        var data: [Unicode.Scalar] = []
        var type = ""
        var idBuffer = resumedAfter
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
            let name: ArraySlice<Unicode.Scalar>
            var value: ArraySlice<Unicode.Scalar>
            if let colon = line.firstIndex(of: ":") {
                name = line[..<colon]
                value = line[(colon + 1)...]
                if value.first == " " {
                    value.removeFirst()
                }
            } else {
                name = line[...]
                value = []
            }
            let valueText = String(String.UnicodeScalarView(value))
            switch String(String.UnicodeScalarView(name)) {
            case "event":
                type = valueText
            case "data":
                data += value + ["\n"]
            case "id":
                if !value.contains("\u{0}") {
                    idBuffer = valueText
                }
            case "retry":
                // A value too large for milliseconds in an Int64 is the most it holds: §9.2.6
                // sets no upper bound.
                if !value.isEmpty, value.allSatisfy({ ("0" ... "9").contains($0) }) {
                    let milliseconds = Int64(valueText) ?? .max
                    reconnectionTime = .milliseconds(milliseconds)
                    blockRetry = .milliseconds(milliseconds)
                }
            default:
                break
            }
        }
    }
}
