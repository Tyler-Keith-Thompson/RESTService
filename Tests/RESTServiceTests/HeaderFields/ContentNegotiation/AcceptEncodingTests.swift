import HTTPTypes
import RESTService
import Testing

@Suite("AcceptEncoding")
struct AcceptEncodingTests {
    // MARK: Parsing

    @Test("RFC 9110 §12.5.3's examples parse to their codings and weights, in order", arguments: [
        ("compress, gzip", [AcceptEncoding.Coding.contentCoding(.compress), .contentCoding(.gzip)], [1000, 1000]),
        ("*", [AcceptEncoding.Coding.any], [1000]),
        ("compress;q=0.5, gzip;q=1.0", [AcceptEncoding.Coding.contentCoding(.compress), .contentCoding(.gzip)], [500, 1000]),
        ("gzip;q=1.0, identity; q=0.5, *;q=0", [AcceptEncoding.Coding.contentCoding(.gzip), .identity, .any], [1000, 500, 0]),
    ])
    func rfcExamples(fieldValue: String, codings: [AcceptEncoding.Coding], thousandths: [Int]) throws {
        let expectedCodings: [AcceptEncoding.Coding] = codings
        let expectedThousandths: [Int] = thousandths

        let actual = try AcceptEncoding(fieldValue)

        #expect(actual.preferences.map(\.coding) == expectedCodings)
        #expect(actual.preferences.map(\.quality.thousandths) == expectedThousandths)
    }

    @Test("An empty value, RFC 9110 §12.5.3's `Accept-Encoding:` example, is no preferences: no content coding wanted", arguments: [
        "", " ", "\t", ",", " , ,\t",
    ])
    func emptyValue(fieldValue: String) throws {
        let expected: [AcceptEncoding.Preference] = []

        let actual = try AcceptEncoding(fieldValue)

        #expect(actual.preferences == expected)
    }

    @Test("A present empty field reads as no preferences, and an absent one as nil")
    func emptyAndAbsentFields() throws {
        let empty: HTTPFields = [.acceptEncoding: ""]
        let absent: HTTPFields = [.accept: "*/*"]
        let expected: [AcceptEncoding.Preference] = []

        let actualEmpty = try empty.value(AcceptEncoding.self)
        let actualAbsent = try absent.value(AcceptEncoding.self)

        #expect(actualEmpty?.preferences == expected)
        #expect(actualAbsent == nil)
    }

    @Test("One coding parses to one preference")
    func oneElement() throws {
        let expected = try [AcceptEncoding.Preference(coding: .contentCoding(ContentCoding("br")), quality: QualityValue(thousandths: 1000))]

        let actual = try AcceptEncoding("br")

        #expect(actual.preferences == expected)
    }

    @Test("`identity` in any case is the identity coding (RFC 9110 §12.5.3, RFC 5234 §2.3)", arguments: ["identity", "IDENTITY", "Identity", "iDeNtItY"])
    func identityInAnyCase(fieldValue: String) throws {
        let expected: [AcceptEncoding.Coding] = [.identity]

        let actual = try AcceptEncoding(fieldValue)

        #expect(actual.preferences.map(\.coding) == expected)
    }

    @Test("`*` is any coding, and `*;q=0` refuses every coding the field doesn't list (RFC 9110 §12.5.3)")
    func wildcard() throws {
        let expected = try [
            AcceptEncoding.Preference(coding: .contentCoding(.gzip), quality: QualityValue(thousandths: 1000)),
            AcceptEncoding.Preference(coding: .any, quality: QualityValue(thousandths: 0)),
        ]

        let actual = try AcceptEncoding("gzip, *;q=0")

        #expect(actual.preferences == expected)
    }

    @Test("`identity;q=0` refuses an unencoded response (RFC 9110 §12.5.3)")
    func identityRefused() throws {
        let expected = try [
            AcceptEncoding.Preference(coding: .identity, quality: QualityValue(thousandths: 0)),
            AcceptEncoding.Preference(coding: .any, quality: QualityValue(thousandths: 1000)),
        ]

        let actual = try AcceptEncoding("IDENTITY;q=0, *")

        #expect(actual.preferences == expected)
    }

    @Test("A token that only starts with `*` or holds `identity` is a content coding, its name as written (RFC 9110 §8.4.1)", arguments: [
        "*x", "**", "identityx", "x-identity", "X-GZip", "zstd",
    ])
    func otherTokensAreContentCodings(fieldValue: String) throws {
        let expected: AcceptEncoding.Coding = try .contentCoding(ContentCoding(fieldValue))
        let expectedName: String = fieldValue

        let actual = try AcceptEncoding(fieldValue).preferences.first?.coding
        let actualName: String? = if case let .contentCoding(coding) = actual { coding.name } else { nil }

        #expect(actual == expected)
        #expect(actualName == expectedName)
    }

    @Test("Optional whitespace around commas and empty elements are skipped (RFC 9110 §5.6.1.2)", arguments: [
        "gzip,br;q=0.5", " gzip , br;q=0.5 ", ",gzip,,br;q=0.5,", "\tgzip\t,\t,\tbr ; q=0.5",
    ])
    func listWhitespaceAndEmptyElements(fieldValue: String) throws {
        let expected = try [
            AcceptEncoding.Preference(coding: .contentCoding(.gzip), quality: QualityValue(thousandths: 1000)),
            AcceptEncoding.Preference(coding: .contentCoding(ContentCoding("br")), quality: QualityValue(thousandths: 500)),
        ]

        let actual = try AcceptEncoding(fieldValue)

        #expect(actual.preferences == expected)
    }

    @Test("A field on two lines reads as one list")
    func repeatedField() throws {
        var fields = HTTPFields()
        fields.append(HTTPField(name: .acceptEncoding, value: "gzip"))
        fields.append(HTTPField(name: .acceptEncoding, value: "br;q=0.1"))
        let expected = try [
            AcceptEncoding.Preference(coding: .contentCoding(.gzip), quality: QualityValue(thousandths: 1000)),
            AcceptEncoding.Preference(coding: .contentCoding(ContentCoding("br")), quality: QualityValue(thousandths: 100)),
        ]

        let actual = try fields.value(AcceptEncoding.self)

        #expect(actual?.preferences == expected)
    }

    // MARK: Equality

    @Test("Codings compare case-insensitively (RFC 9110 §8.4.1), weights exactly, and order matters")
    func equality() throws {
        let sut = try AcceptEncoding("gzip;q=0.5, identity")
        let recased = try AcceptEncoding("GZip;Q=0.500, IDENTITY;q=1")
        let reweighted = try AcceptEncoding("gzip;q=0.6, identity")
        let reordered = try AcceptEncoding("identity, gzip;q=0.5")

        #expect(sut == recased)
        #expect(sut.hashValue == recased.hashValue)
        #expect(sut != reweighted)
        #expect(sut != reordered)
    }

    @Test("A preference for x-gzip is one for gzip (RFC 9110 §8.4.1.3), and x-compress for compress (§8.4.1.1), in any case, with equal hashes", arguments: [
        ("x-gzip", "gzip"), ("X-GZIP", "gzip"), ("x-gzip", "GZip"), ("x-compress", "compress"), ("X-Compress", "COMPRESS"), ("x-gzip", "X-GZIP"),
    ])
    func aliases(alias: String, name: String) throws {
        let quality = try QualityValue(thousandths: 500)
        let sut = try AcceptEncoding.Preference(coding: .contentCoding(ContentCoding(alias)), quality: quality)
        let expected = try AcceptEncoding.Preference(coding: .contentCoding(ContentCoding(name)), quality: quality)

        let actual = try AcceptEncoding("\(alias);q=0.5").preferences

        #expect(sut == expected)
        #expect(sut.hashValue == expected.hashValue)
        #expect(actual == [expected])
        #expect(actual.map(\.hashValue) == [expected.hashValue])
    }

    @Test("Different codings are unequal: two content codings, a content coding and identity or *, identity and *", arguments: [
        ("gzip", "compress"), ("x-gzip", "x-compress"), ("gzip", "deflate"), ("gzip", "identity"), ("gzip", "*"), ("identity", "*"), ("x-gzip", "identity"),
    ])
    func differentCodings(first: String, second: String) throws {
        let sut = try AcceptEncoding(first)

        let actual = try AcceptEncoding(second)

        #expect(sut != actual)
    }

    @Test("A content coding named identity or * equals the identity or any coding, with equal hashes")
    func reservedNamesAsContentCodings() throws {
        let identityNamed: AcceptEncoding.Coding = try .contentCoding(ContentCoding("Identity"))
        let anyNamed: AcceptEncoding.Coding = try .contentCoding(ContentCoding("*"))

        #expect(identityNamed == .identity)
        #expect(identityNamed.hashValue == AcceptEncoding.Coding.identity.hashValue)
        #expect(anyNamed == .any)
        #expect(anyNamed.hashValue == AcceptEncoding.Coding.any.hashValue)
        #expect(identityNamed != .any)
        #expect(anyNamed != .identity)
    }

    // MARK: Serializing

    @Test("The value is sent as its preferences in order, joined by a comma and a space, q left out at 1")
    func serializing() throws {
        let sut = try AcceptEncoding([
            AcceptEncoding.Preference(coding: .contentCoding(.gzip), quality: QualityValue(thousandths: 1000)),
            AcceptEncoding.Preference(coding: .identity, quality: QualityValue(thousandths: 500)),
            AcceptEncoding.Preference(coding: .any, quality: QualityValue(thousandths: 0)),
        ])
        let expected: String = "gzip, identity;q=0.5, *;q=0"

        let actual = sut.fieldValue

        #expect(actual == expected)
    }

    @Test("A content coding is sent as written, and identity in any case as `identity`")
    func serializingSpellings() throws {
        let sut = try AcceptEncoding("X-GZip, IDENTITY;q=0.5, br")
        let expected: String = "X-GZip, identity;q=0.5, br"

        let actual = sut.fieldValue

        #expect(actual == expected)
    }

    @Test("A content coding named identity in any case or * is sent as `identity` or `*` and reads back as the identity or any coding")
    func serializingReservedNames() throws {
        let sut = try AcceptEncoding([
            AcceptEncoding.Preference(coding: .contentCoding(ContentCoding("IDENTITY")), quality: QualityValue(thousandths: 1000)),
            AcceptEncoding.Preference(coding: .contentCoding(ContentCoding("*")), quality: QualityValue(thousandths: 0)),
        ])
        let expectedFieldValue: String = "identity, *;q=0"
        let expectedCodings: [AcceptEncoding.Coding] = [.identity, .any]

        let actual = try AcceptEncoding(sut.fieldValue)

        #expect(sut.fieldValue == expectedFieldValue)
        #expect(actual.preferences.map(\.coding) == expectedCodings)
        #expect(actual == sut)
    }

    @Test("No preferences are sent as an empty value, set on the fields under Accept-Encoding")
    func serializingEmpty() {
        let sut = AcceptEncoding([])
        let expected: String = ""
        var fields = HTTPFields()

        fields.setValue(sut)

        #expect(fields[.acceptEncoding] == expected)
    }

    // MARK: Errors

    @Test("An element that isn't a token, or two codings with no comma between them, throws MalformedContentNegotiation", arguments: [
        "gzip br", "gz/ip", "(gzip)", "\"gzip\"", "gzip,q=0.5", "gzip;level=1", "gzip\u{0}", "gzíp",
        "identity identity", "identity/x", "*/*", "* gzip", "\"identity\"", "IDENTITY;q=2", "*;q=", "*;q=.5",
    ])
    func malformed(fieldValue: String) {
        #expect(throws: MalformedContentNegotiation()) { try AcceptEncoding(fieldValue) }
    }
}
