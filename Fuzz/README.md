# Fuzzing

Coverage-guided fuzz targets for [libFuzzer](https://llvm.org/docs/LibFuzzer.html), one per
module, in their own package so the library never links the fuzzer runtime.

| Target | Checks against |
|---|---|
| `FuzzRESTService` | A quarter of the inputs model one request with any method, body, modifier and configuration. Nothing is sent before `execute()`. A URL without a scheme resolves against the base URL as RFC 3986 does, and throws `invalidRequest` with no base or no host. The modifier's error reaches the caller. Chains of header settings and removals, starting from the default fields (none for another origin than the base URL's), are checked against a model after every step and as sent. The stub's status, fields and body come back for 1xx to 3xx, and inside `HTTPClientError` or `HTTPServerError`, with the request as sent, for 4xx and 5xx (no body for a HEAD). A quarter run `respondToRateLimiting` over runs of 429s, 503s and other answers, with any `Retry-After`, method, retry count, fallback limit and maximum wait, against a naive walk of the requests sent and the sleeps before each, checked before every request and at the end. A quarter run `retryTransportFailures` over runs of transport failures (never sent, maybe applied, or not retried), 408s, other statuses and non-HTTP answers, with any method, opt-in, retry count and backoff limit, against the same kind of walk, ending in the answer it stops at, with the request as sent. The last quarter read `Pages` over chains of up to five pages, answered 200 or 500, whose `Link` fields link nowhere, to any page (so chains loop) by absolute or relative references, with `next` in any case, beside a `prev` link or with an anchor, or are malformed, with a consumer that breaks after any number of pages, against a naive walk: nothing is sent before iterating, each page is built only after the pages before it were sent, and the URLs requested, the pages given and the end (finished, stopped, `HTTPServerError`, `MalformedWebLink` or `PageCycle`) are the walk's |
| `FuzzRetryAfter` | A model of `Retry-After` values: digits parse as `UInt64` reads them, capped at 2^31, a parsed value serializes and parses back to itself, and an HTTP-date built in any of its three forms from fields that may be out of range parses exactly when a naive reference (days counted from 0000-01-01, RFC 850's year found by walking back from 50 years after receipt) says it is valid, to the instant the reference counts, and no delay is negative or past 2^31 seconds |
| `FuzzMediaType` | A naive reference for `Content-Type` values, a regular expression transliterated from RFC 9110's ABNF plus RFC 6838's rule against a parameter given twice: any string of grammar pieces, a value built from a model in any spelling RFC 9110 allows, or such a spelling with one byte changed, parses exactly when the reference matches, to the type, subtype and parameters it reads; a parsed value serializes and parses back to the same parts; a built value equals its model; and equality and the hash agree with the reference's (case-insensitive type, subtype, names and charset, order ignored) |
| `FuzzEntityTag` | A naive reference for `ETag`, `If-Match` and `If-None-Match` values, regular expressions transliterated from RFC 9110's ABNF (§8.8.3, and §5.6.1.2's recipient list form): any string of grammar pieces, a list built from a model with any optional whitespace and empty elements, or such a list with one byte changed, parses exactly when the reference matches, to the tags it reads in order; a parsed value serializes and parses back to itself; a built list equals its model; and every pair of tags compares as §8.8.3.2's strong and weak comparisons say, on bytes, with equality and the hash agreeing |
| `FuzzCacheControl` | A naive reference for `Cache-Control` values, a regular expression transliterated from RFC 9111 §5.2's `#cache-directive` in RFC 9110 §5.6.1.2's recipient list form, and a table of the directives RFC 9111 defines and the arguments each allows: any string of grammar pieces, a list built from a model with any case, argument form, quoted-pairs, optional whitespace and empty elements, or such a list with one byte changed, parses exactly when the reference matches, to the directives it reads in order (delta-seconds clamped to 2^31, an argument a directive doesn't allow kept as an extension); a parsed value serializes as the reference writes it and parses back to itself; a built list equals its model; equality and the hash agree with the reference's; and an extension builds exactly when its name is a token, its argument quotable and the pair names no defined directive |
| `FuzzLink` | A naive reference for `Link` values, a regular expression transliterated from RFC 8288 §3's `#link-value` in RFC 9110 §5.6.1.2's recipient list form, plus the rules its prose adds (`rel` present, its relation types registered names in any case or URIs, the first `rel` and `anchor` read, a later `media`, `title`, `title*` or `type` dropped), with each reference checked component by component against RFC 3986's ABNF as Appendix B splits it and resolved by a transliteration of §5.2 (a reference with a scheme or an authority keeping its path as written, as the library documents; a userinfo in an http or https reference an error, RFC 9110 §4.2.4): any string of grammar pieces, a list built from a model with any case, quoting, quoted-pairs, optional whitespace, empty elements and repeated parameters, or such a list with one byte changed, parses exactly when the reference says, to the links it reads in order, targets and anchors resolved; a parsed value serializes and parses back to itself; `url(for:)` is the first target with the relation type and no anchor; relation types compare and hash as their lowercase names; and `Location` reads each reference to the same URL |
| `FuzzAuthentication` | A naive reference for `WWW-Authenticate`, `Proxy-Authenticate`, `Authorization` and `Proxy-Authorization` values that splits a value at the commas outside quoted-strings, reads each element with a regular expression transliterated from RFC 9110 §11's ABNF (a parameter, or a challenge's start: a scheme alone, a token68 or its first parameter, and whether a space opens its parameter list), and puts the elements together in order, so it never backtracks over §11.6.1's comma ambiguity: any string of grammar pieces, a list built from a model with any case, either value form, quoted-pairs, BWS, optional whitespace and empty elements, or such a list with one byte changed, parses exactly when the reference says, to the challenges or credentials it reads, a parameter given twice in one an error; a parsed value serializes and parses back to itself; a built list equals its model; equality and the hash agree with the reference's (scheme and names case-insensitive, values exact, in order); Basic credentials build exactly when RFC 7617 §2 allows the user-id and password and decode back to them; and credentials print the same whatever their token68 or parameters |
| `FuzzProblemDetails` | A model of RFC 9457 problem details objects: a JSON text built from members with standard and extension names, names given twice, values of the type §3.1 gives each or of another JSON type, nested arrays and objects, strings in any mix of escapes and numbers in any form RFC 8259 §6 allows, with any whitespace, reads as a naive reference says (each name's first member; a member of the wrong type ignored; `type` `about:blank` unless a string resolving by a table worked out from RFC 3986 §5.2; `status` a whole number from 100 through 599), its extension members decode through `extensions(as:)` to the model's, and a top-level value that isn't an object throws; such a text with one to three bytes changed reads, if at all, within those ranges and the same way twice, with equal hashes; and a `Content-Type` built from media type pieces has the body read exactly when it is `application/problem+json` in any case, with any parameters |
| `FuzzContent` | A model of `decode(type:decoder:)`: a response with any 1xx to 3xx status, a `Content-Type` absent or built from pieces of the media type grammar, and a body that is a JSON account built from a model (members in any order, missing, of the wrong type or beside extra ones, with any whitespace and escapes), such a body with a byte changed, any bytes or none, read with `JSONDecoder` or a counting `text/plain` decoder, gives the reference's outcome: `noContent` for 1xx, 204, 205, 304 or zero-length content, then `malformedContentType`, then `unsupportedMediaType` with the media type (`application/octet-stream` when absent) unless the decoder's rule accepts it, then the model's value or `decodingFailed` carrying the decoder's error; the counting decoder is handed a body exactly when every earlier check passes |

Each target reads its input as a sequence of small choices (`FuzzInput`): an operation and its
arguments. Every byte string decodes, and a mutation of one byte changes one choice, so libFuzzer
explores operation sequences rather than parse errors.

## Running

| Command | Does |
|---|---|
| `just fuzz` | Every target for 60 s, all at once, splitting the cores between them |
| `just fuzz Fuzz<Module> -t 600 -j 16` | One target for 10 minutes on 16 workers |
| `just fuzz-regress` | Replays every corpus once (seconds); run after changing a fuzzed module |
| `just fuzz-repro <target> <crash file>` | Replays a crash and writes a minimized copy beside it |

A run is bounded by wall time. New inputs that add coverage are merged into `Fuzz/Corpus/<target>/`
(local, not committed), so the next run resumes from there. Crashes are written to
`Fuzz/Crashes/<target>/`; each one becomes a test in the module's suite, and then the file is
deleted.

## Toolchain

Xcode's toolchain does not include the libFuzzer runtime (`libclang_rt.fuzzer_osx.a`); the
swift.org toolchains do. The scripts build with `swiftly run swift build +6.4.3` (override with
`<PROJECT>_FUZZ_SWIFT`, the project's name in capitals), so install it once with
`swiftly install 6.4.3`. The build may print `unknown argument: '-target-arch-variant'` while
reading a newer SDK's interfaces, then falls back and succeeds; the scripts hide it.

Targets are built in release mode with AddressSanitizer: preconditions stay on, and unsafe buffer
code is checked for out-of-bounds access.

SwiftPM links each executable against its own `main`, which conflicts with libFuzzer's, so each
target has an `@main` that calls `runFuzzer`, which starts libFuzzer through
`LLVMFuzzerRunDriver`.

## Adding a target

Add a directory `Sources/Fuzz<Module>/` with an `@main` enum calling `runFuzzer`, a line in
`Package.swift` naming the modules it imports (their SwiftPM products), and a row in the table
above. Check against a model simple enough to be obviously right, check after every operation,
keep values small so collisions and ties are common, and include a snapshot copy to catch
copy-on-write bugs.
