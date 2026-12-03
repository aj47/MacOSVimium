// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "MacOSVimium",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "macosvimium", targets: ["MacOSVimium"]),
        .library(name: "MacOSVimiumCore", targets: ["MacOSVimiumCore"]),
    ],
    targets: [
        .target(name: "MacOSVimiumCore"),
        .executableTarget(name: "MacOSVimium", dependencies: ["MacOSVimiumCore"]),
        .testTarget(name: "MacOSVimiumCoreTests", dependencies: ["MacOSVimiumCore"]),
    ]
)
