// swift-tools-version:5.9
// Kyklos für macOS – baut mit den Command Line Tools von Apple, Xcode ist nicht nötig. Siehe build.sh.
import PackageDescription

let package = Package(
    name: "Kyklos",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "Kyklos",
            path: "Sources/Kyklos",
            linkerSettings: [.linkedFramework("AppKit"), .linkedFramework("Carbon"), .linkedFramework("ServiceManagement")]
        )
    ]
)
