// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ReviewMDLint",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [
        .library(name: "ReviewMDLint", targets: ["ReviewMDLint"]),
        .library(name: "ReviewMDLintSamples", targets: ["ReviewMDLintSamples"])
    ],
    targets: [
        .target(name: "ReviewMDLint"),
        .target(name: "ReviewMDLintSamples", dependencies: ["ReviewMDLint"]),
        .testTarget(name: "ReviewMDLintTests", dependencies: ["ReviewMDLint", "ReviewMDLintSamples"])
    ]
)
