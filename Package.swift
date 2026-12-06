// swift-tools-version: 6.1
import PackageDescription
let package = Package(
    name: "afm-cli", platforms: [.macOS("26.0")],
    dependencies: [.package(path: "Vendor/swift-json-schema")],
    targets: [
        .executableTarget(name: "afm-cli", dependencies: [.product(name: "JSONSchema", package: "swift-json-schema")], path: "afm-cli"),
        .testTarget(name: "AFMTests", dependencies: ["afm-cli"], path: "afm-cli-unit-tests")
    ], swiftLanguageModes: [.v5]
)
