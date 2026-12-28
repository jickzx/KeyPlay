// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "KeyPlay",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "KeyPlay", path: "KeyPlay Source", exclude: ["Info.plist"]),
        .testTarget(name: "KeyPlayTests", dependencies: ["KeyPlay"], path: "Tests")
    ]
)
