// swift-tools-version: 6.2
import PackageDescription

// The core is Rust: scripts/build-core.sh makes build/lib/libvic.a first
// (scripts/build-app.sh does everything on a Mac, and
// scripts/install-linux.sh on Linux).
//
// It builds on macOS (SwiftUI, AppKit and Metal) and on Linux (GTK 4 and
// libadwaita, with OpenGL, SDL and GStreamer). The manifest is evaluated on
// the machine that builds, so `#if os(Linux)` picks which. docs/linux.md says
// how the code divides.

#if os(Linux)
/// The parts of the app that only the Mac has.
let macOnly = ["Info.plist", "Resources", "Audio", "Rendering", "UI",
               "Debugger/DebuggerWindow.swift", "Debugger/GraphicsView.swift",
               "Library/GameLibraryView.swift",
               "Services/Input.swift", "Services/Platform.swift", "Services/SelfTest.swift", "Services/Updates.swift", "Services/VideoRecorder.swift"]
let kitDependencies: [Target.Dependency] = ["CVic", "CCairo", "CZlib"]
let app = Target.executableTarget(
    name: "MacVic", dependencies: ["VicKit", "VicAgent", "CGtk", "CSDL3", "CGStreamer"],
    path: "Apps/MacVic", exclude: macOnly)
/// The system's libraries, through pkg-config (scripts/linux-deps.sh installs them).
let system: [Target] = [
    .systemLibrary(name: "CGtk", path: "Apps/System/CGtk", pkgConfig: "libadwaita-1 gtk4 epoxy"),
    .systemLibrary(name: "CSDL3", path: "Apps/System/CSDL3", pkgConfig: "sdl3"),
    .systemLibrary(name: "CGStreamer", path: "Apps/System/CGStreamer", pkgConfig: "gstreamer-1.0 gstreamer-app-1.0"),
    .systemLibrary(name: "CCairo", path: "Apps/System/CCairo", pkgConfig: "cairo-pdf"),
    .systemLibrary(name: "CZlib", path: "Apps/System/CZlib", pkgConfig: "zlib"),
]
#else
let kitDependencies: [Target.Dependency] = ["CVic"]
let app = Target.executableTarget(
    name: "MacVic",
    dependencies: ["VicKit", "VicAgent", .product(name: "Sparkle", package: "Sparkle")],
    path: "Apps/MacVic",
    exclude: ["Info.plist", "Resources", "Linux"],
    // Sparkle.framework is embedded in Contents/Frameworks.
    linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
)
let system: [Target] = []
#endif

let package = Package(
    name: "MacVic",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "macvic-mcp", targets: ["macvic-mcp"]),
        .executable(name: "MacVic", targets: ["MacVic"]),
    ],
    dependencies: [
        // (Resolved on Linux too, so that Package.resolved is the same on both, but not built there.)
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.6.0"),
    ],
    targets: [
        .systemLibrary(name: "CVic", path: "ffi/include"),
        .target(name: "VicKit", dependencies: kitDependencies, path: "Apps/VicKit",
                linkerSettings: [.unsafeFlags(["-L\(Context.packageDirectory)/build/lib"])]),
        .target(name: "VicAgent", dependencies: ["VicKit"], path: "Tools/VicAgent"),
        .executableTarget(name: "macvic-mcp", dependencies: ["VicAgent"], path: "Tools/macvic-mcp"),
        app,
        .testTarget(name: "VicAgentTests", dependencies: ["VicAgent"], path: "Tests/VicAgentTests"),
    ] + system,
    swiftLanguageModes: [.v5]
)
