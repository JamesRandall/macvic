// swift-tools-version: 6.2
import PackageDescription

// The core is Rust: scripts/build-core.sh makes build/lib/libvic.a first
// (scripts/build-app.sh does everything).
let package = Package(
    name: "MacVic",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "macvic-mcp", targets: ["macvic-mcp"]),
        .executable(name: "MacVic", targets: ["MacVic"]),
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.6.0"),
    ],
    targets: [
        .systemLibrary(name: "CVic", path: "ffi/include"),
        .target(name: "VicKit", dependencies: ["CVic"], path: "Apps/VicKit",
                linkerSettings: [.unsafeFlags(["-L\(Context.packageDirectory)/build/lib"])]),
        .target(name: "VicAgent", dependencies: ["VicKit"], path: "Tools/VicAgent"),
        .executableTarget(name: "macvic-mcp", dependencies: ["VicAgent"], path: "Tools/macvic-mcp"),
        .executableTarget(
            name: "MacVic",
            dependencies: ["VicKit", "VicAgent", .product(name: "Sparkle", package: "Sparkle")],
            path: "Apps/MacVic",
            exclude: ["Info.plist", "Resources"],
            // Sparkle.framework is embedded in Contents/Frameworks.
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        ),
        .testTarget(name: "VicAgentTests", dependencies: ["VicAgent"], path: "Tests/VicAgentTests"),
    ],
    swiftLanguageModes: [.v5]
)
