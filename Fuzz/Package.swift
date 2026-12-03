// swift-tools-version: 6.4
import PackageDescription

// libFuzzer targets, in their own package so the library never depends on the fuzzer runtime.
// Xcode's toolchain does not ship libFuzzer; `just fuzz` builds these with a swift.org toolchain
// installed by swiftly. See Fuzz/README.md.

// SwiftPM names a package at a path by its directory, whatever the checkout is called.
let library = String(#filePath.split(separator: "/").dropLast(2).last!)

func target(_ name: String, _ modules: [String], _ others: [Target.Dependency] = []) -> Target {
    .executableTarget(
        name: name,
        dependencies: ["FuzzSupport"] + modules.map { .product(name: $0, package: library) } + others
    )
}

let package = Package(
    name: "RESTServiceFuzz",
    platforms: [.macOS(.v15)],
    // The library's own dependencies, for the vocabulary its API is spelled in; the library's
    // Package.swift decides their versions.
    dependencies: [
        .package(path: ".."),
        .package(url: "https://github.com/Tyler-Keith-Thompson/Afluent", from: "1.1.55"),
        .package(url: "https://github.com/Tyler-Keith-Thompson/DependencyInjection", from: "1.0.29"),
        .package(url: "https://github.com/apple/swift-http-types", from: "1.8.0"),
        .package(url: "https://github.com/pointfreeco/swift-clocks", from: "1.1.0"),
        .package(url: "https://github.com/apple/swift-openapi-runtime", from: "1.13.4"),
        // Not API vocabulary: the fuzzer silences the client's logs.
        .package(url: "https://github.com/apple/swift-log", from: "1.17.2"),
    ],
    targets: [
        // libFuzzer's driver, declared in a C header (it is defined by the runtime -sanitize=fuzzer links).
        .systemLibrary(name: "CLibFuzzer", path: "Sources/CLibFuzzer"),
        // RESTService and HTTPTypes: the check of a field read from bytes through HTTPFields,
        // which every field value target runs.
        .target(name: "FuzzSupport", dependencies: [
            "CLibFuzzer",
            .product(name: "RESTService", package: library),
            .product(name: "HTTPTypes", package: "swift-http-types"),
        ]),
        // One target per fuzzed module: target("Fuzz<Module>", ["<Module>"]).
        // URLMacro: `#URL` for the targets' literal URLs. RESTServiceURLSession: the requests go
        // over a session whose URLProtocol answers them.
        target("FuzzRESTService", ["RESTService", "RESTServiceURLSession", "URLMacro"], [
            .product(name: "Afluent", package: "afluent"),
            .product(name: "Clocks", package: "swift-clocks"),
            .product(name: "DependencyInjection", package: "dependencyinjection"),
            .product(name: "HTTPTypes", package: "swift-http-types"),
            .product(name: "Logging", package: "swift-log"),
        ]),
        target("FuzzRetryAfter", ["RESTService"]),
        target("FuzzAge", ["RESTService"]),
        target("FuzzRateLimit", ["RESTService"]),
        target("FuzzMediaType", ["RESTService"]),
        target("FuzzAcceptPatch", ["RESTService"]),
        target("FuzzContentNegotiation", ["RESTService"]),
        target("FuzzRepresentationMetadata", ["RESTService"]),
        target("FuzzContext", ["RESTService"]),
        target("FuzzEntityTag", ["RESTService"]),
        target("FuzzRanges", ["RESTService"]),
        target("FuzzCacheControl", ["RESTService"], [.product(name: "HTTPTypes", package: "swift-http-types")]),
        target("FuzzLink", ["RESTService"]),
        target("FuzzAuthentication", ["RESTService"]),
        target("FuzzAllow", ["RESTService"], [.product(name: "HTTPTypes", package: "swift-http-types")]),
        target("FuzzServerSentEvents", ["RESTService"], [.product(name: "HTTPTypes", package: "swift-http-types")]),
        target("FuzzProblemDetails", ["RESTService", "RESTServiceContent", "URLMacro"], [.product(name: "HTTPTypes", package: "swift-http-types")]),
        // OpenAPIRuntime: the transport's `send` takes and returns its HTTPBody.
        target("FuzzRESTServiceOpenAPI", ["RESTService", "RESTServiceOpenAPI"], [
            .product(name: "DependencyInjection", package: "dependencyinjection"),
            .product(name: "HTTPTypes", package: "swift-http-types"),
            .product(name: "HTTPTypesFoundation", package: "swift-http-types"),
            .product(name: "Logging", package: "swift-log"),
            .product(name: "OpenAPIRuntime", package: "swift-openapi-runtime"),
        ]),
        target("FuzzContent", ["RESTService", "RESTServiceContent", "URLMacro"], [
            .product(name: "Afluent", package: "afluent"),
            .product(name: "HTTPTypes", package: "swift-http-types"),
        ]),
    ]
)
