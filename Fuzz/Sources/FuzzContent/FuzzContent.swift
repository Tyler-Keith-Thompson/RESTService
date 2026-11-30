// decode(type:decoder:) against a model. Each input builds one response: a status (1xx, 2xx,
// 3xx, including the ones RFC 9110 gives no content), a Content-Type that is absent, built from
// pieces of the media type grammar (JSON's names in any case, +json suffixes, other types,
// parameters, separators and repeats), and a body that is a JSON object built from a model of an
// account (members in any order, extra members, the wrong type, whitespace and escapes), such a
// body with a byte changed, any bytes, or nothing. It is read with JSONDecoder, or with a decoder
// of text/plain that counts the bodies it is handed.
//
// The outcome must be the reference's: noContent for a 1xx, 204, 205 or 304 or zero-length
// content; then malformedContentType when MediaType can't parse the field (MediaType has a
// reference of its own in FuzzMediaType); then unsupportedMediaType, carrying the parsed media
// type or application/octet-stream when there is none, unless the decoder's own rule (JSON:
// application/json or a +json subtype, in any case; the counting decoder: text/plain) accepts it;
// then the value JSONDecoder decodes from the body, which for a built body is the model's, or
// decodingFailed carrying a DecodingError (the counting decoder's own error). The counting
// decoder must be handed a body exactly when every check before decoding passes. Nothing may trap.

import Afluent
import Dispatch
import Foundation
import FuzzSupport
import HTTPTypes
import RESTService
import RESTServiceContent
import Synchronization
import URLMacro

@main
enum FuzzContent {
    static func main() {
        runFuzzer(fuzz)
    }

    struct Account: Decodable, Equatable, Sendable {
        let id: Int
        let name: String
    }

    /// A decoder of `text/plain` that counts the bodies it is handed and decodes none.
    final class CountingDecoder: ContentDecoder, Sendable {
        struct Refused: Error {}

        let handed = Mutex(0)

        func canDecode(_ mediaType: MediaType) -> Bool {
            mediaType.type.lowercased() == "text" && mediaType.subtype.lowercased() == "plain"
        }

        func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
            handed.withLock { $0 += 1 }
            throw Refused()
        }
    }

    /// What the operator gave, or what the reference says it should.
    enum Outcome: Equatable {
        case value(Account)
        case noContent
        case malformedContentType
        case unsupportedMediaType(MediaType)
        case decodingFailed
        case other(String)
    }

    static let statuses = [100, 101, 103, 200, 201, 202, 203, 204, 205, 206, 207, 300, 301, 302, 304, 307, 399, 600, 999]
    static let pieces = [
        "application", "APPLICATION", "Application", "text", "TEXT", "/", "json", "JSON", "Json", "+json", "+JSON", "vnd.github+json",
        "problem+json", "json+xml", "plain", "PLAIN", "octet-stream", "x-plist", ";", " ", "\t", "charset=utf-8", "charset=\"UTF-8\"",
        "=", "\"", ",", "*", "é", "",
    ]
    static let names = ["David", "", "é😀", "a\"b", "line\nbreak"]
    static let spaces = ["", " ", "\n", "\t", "\r\n "]
    // Bytes JSON's grammar gives meaning to, a UTF-8 lead byte and one UTF-8 never uses.
    static let grammarBytes: [UInt8] = Array("{}[]\":,0-.e an".utf8) + [0x00, 0xC3, 0xFF]

    static func fuzz(_ input: inout FuzzInput) {
        let code = statuses[input.int(below: statuses.count)]
        let contentType: String? = input.int(below: 5) == 0 ? nil : (0 ..< input.int(in: 0 ... 7)).map { _ in pieces[input.int(below: pieces.count)] }.joined()
        let (data, model) = body(&input)
        let counting = input.int(below: 4) == 0
        let response = HTTPResponse(status: HTTPResponse.Status(code: code), headerFields: contentType.map { [.contentType: $0] } ?? [:])
        let upstream = DeferredTask { RESTServiceResponse(data: data, response: response, url: #URL("https://api.example.com/accounts/1")) }
        let decoder = CountingDecoder()

        let actual = counting ? execute(upstream.decode(type: Account.self, decoder: decoder)) : execute(upstream.decode(type: Account.self, decoder: JSONDecoder()))

        let expected = reference(code: code, contentType: contentType, data: data, counting: counting)
        let described = "\(code), Content-Type \(contentType?.debugDescription ?? "absent"), body \(String(decoding: data, as: UTF8.self).debugDescription)"
        check(actual == expected, "\(described): \(actual), the reference \(expected)")
        if let model, case .value(let account) = actual {
            check(account == model, "\(described): decoded \(account), built from \(model)")
        }
        let handed = decoder.handed.withLock { $0 }
        check(handed == (counting && expected == .decodingFailed ? 1 : 0), "\(described): the counting decoder was handed \(handed) bodies")
    }

    /// The body, and the account it was built from when it is a built JSON object.
    static func body(_ input: inout FuzzInput) -> (Data, Account?) {
        switch input.int(below: 6) {
        case 0: return (Data(), nil)
        case 1: return (Data((0 ..< input.int(in: 0 ... 16)).map { _ in UInt8(input.byte()) }), nil)
        case 2:
            var bytes = Array(built(&input).text.utf8)
            let position = input.int(below: bytes.count + 1)
            let byte = grammarBytes[input.int(below: grammarBytes.count)]
            switch input.int(below: 3) {
            case 0: bytes.insert(byte, at: position)
            case 1 where position < bytes.count: bytes[position] = byte
            default: if position < bytes.count { bytes.remove(at: position) }
            }
            return (Data(bytes), nil)
        default:
            let (text, account) = built(&input)
            return (Data(text.utf8), account)
        }
    }

    /// A JSON object built from a model of an account: its members in any order, sometimes one
    /// missing or of the wrong type, beside an extra one, with any whitespace and escapes. The
    /// account is the one it decodes to, or `nil` when it shouldn't decode.
    static func built(_ input: inout FuzzInput) -> (text: String, account: Account?) {
        func space() -> String { spaces[input.int(below: spaces.count)] }
        let id = input.int(in: -2 ... 2) * 1000
        let name = names[input.int(below: names.count)]
        var members: [String] = []
        var decodes = true
        switch input.int(below: 6) {
        case 0: members.append(#""id"\#(space()):\#(space())"\#(id)""#); decodes = false
        case 1: decodes = false
        default: members.append(#""id"\#(space()):\#(space())\#(id)"#)
        }
        switch input.int(below: 6) {
        case 0: members.append(#""name":null"#); decodes = false
        case 1: decodes = false
        default: members.append(#""name"\#(space()):\#(space())\#(quoted(name, &input))"#)
        }
        if input.int(below: 3) == 0 { members.append(#""extra":[1,{"a":true}]"#) }
        if input.int(below: 2) == 0 { members.reverse() }
        let text = space() + "{" + members.map { space() + $0 + space() }.joined(separator: ",") + "}" + space()
        return (text, decodes ? Account(id: id, name: name) : nil)
    }

    /// `string` as a JSON string: `"`, `\` and controls escaped, and any other character escaped
    /// as `\u` or not, as the input picks.
    static func quoted(_ string: String, _ input: inout FuzzInput) -> String {
        var text = "\""
        for scalar in string.unicodeScalars {
            switch scalar {
            case "\"": text += "\\\""
            case "\\": text += "\\\\"
            case _ where scalar.value < 0x20 || input.int(below: 4) == 0:
                text += String(scalar).utf16.map { unit in
                    let hex = String(unit, radix: 16)
                    return "\\u" + String(repeating: "0", count: 4 - hex.count) + hex
                }.joined()
            default: text.unicodeScalars.append(scalar)
            }
        }
        return text + "\""
    }

    /// The outcome worked out by hand, in the order RFC 9110 and the operator's documentation
    /// give: content, then its media type, then decoding.
    static func reference(code: Int, contentType: String?, data: Data, counting: Bool) -> Outcome {
        if (100 ... 199).contains(code) || [204, 205, 304].contains(code) || data.isEmpty { return .noContent }
        let mediaType: MediaType
        if let contentType {
            guard let parsed = try? MediaType(contentType) else { return .malformedContentType }
            mediaType = parsed
        } else {
            mediaType = .applicationOctetStream
        }
        let type = mediaType.type.lowercased()
        let subtype = mediaType.subtype.lowercased()
        let accepted = counting
            ? type == "text" && subtype == "plain"
            : (type == "application" && subtype == "json") || (subtype.hasSuffix("+json") && subtype.count > "+json".count)
        guard accepted else { return .unsupportedMediaType(mediaType) }
        guard !counting, let account = try? JSONDecoder().decode(Account.self, from: data) else { return .decodingFailed }
        return .value(account)
    }

    /// Runs `work` to completion from the fuzzer's synchronous callback, as an outcome.
    static func execute(_ work: some AsynchronousUnitOfWork<Account>) -> Outcome {
        let outcome = Box()
        let done = DispatchSemaphore(value: 0)
        Task {
            let result: Outcome
            do {
                result = .value(try await work.execute())
            } catch ContentDecodingError.noContent {
                result = .noContent
            } catch ContentDecodingError.malformedContentType {
                result = .malformedContentType
            } catch ContentDecodingError.unsupportedMediaType(let mediaType) {
                result = .unsupportedMediaType(mediaType)
            } catch ContentDecodingError.decodingFailed(let error) where error is DecodingError || error is CountingDecoder.Refused {
                result = .decodingFailed
            } catch {
                result = .other("\(error)")
            }
            outcome.result.withLock { $0 = result }
            done.signal()
        }
        done.wait()
        // The task sets the outcome before it signals, and the wait returns only after the signal.
        return outcome.result.withLock { $0! }
    }

    /// Where the task running the work leaves its outcome.
    final class Box: Sendable {
        let result = Mutex<Outcome?>(nil)
    }
}
