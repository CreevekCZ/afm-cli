// swift-tools-version: 6.1
import PackageDescription
let package = Package(
    name: "swift-json-schema", platforms: [.macOS(.v13)],
    products: [.library(name: "JSONSchema", targets: ["JSONSchema"])],
    dependencies: [.package(url: "https://github.com/apple/swift-collections.git", exact: "1.1.0")],
    targets: [
        .target(name: "OrderedJSON", dependencies: [.product(name: "OrderedCollections", package: "swift-collections")]),
        .target(name: "JSONSchema", dependencies: ["OrderedJSON", .product(name: "OrderedCollections", package: "swift-collections")], resources: [.process("Resources")]),
        .testTarget(name: "JSONSchemaTests", dependencies: ["JSONSchema"], resources: [.copy("JSON-Schema-Test-Suite")])
    ], swiftLanguageModes: [.v6]
)
