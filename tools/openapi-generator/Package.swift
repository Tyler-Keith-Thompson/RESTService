// swift-tools-version: 6.4
import PackageDescription

// The swift-openapi-generator release `just openapi` runs, pinned here (Package.resolved) so the
// checked-in client in Tests/RESTServiceOpenAPITests/Generated changes only when this does. A
// package of its own, which neither Bazel nor the library's Package.swift reads, so no adopter
// resolves the generator or its dependencies (OpenAPIKit, Yams, swift-argument-parser).
let package = Package(
    name: "OpenAPIGenerator",
    platforms: [.macOS(.v15)],
    dependencies: [
        .package(url: "https://github.com/apple/swift-openapi-generator", exact: "1.14.4"),
    ]
)
