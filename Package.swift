// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "KeyPlay",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.11.1")
    ],
    targets: [
        .executableTarget(
            name: "KeyPlay",
            dependencies: [.product(name: "Sparkle", package: "Sparkle")],
            path: "KeyPlay Source",
            exclude: ["Info.plist"],
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        ),
        .testTarget(name: "KeyPlayTests", dependencies: ["KeyPlay"], path: "Tests")
    ]
)
