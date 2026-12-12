// swift-tools-version:5.9
import PackageDescription

// The seam between Smorza and an extension built into it. Its own package, so an extension's package can
// depend on it without depending on the app.
let package = Package(
    name: "SmorzaKit",
    platforms: [.macOS("14.4")],
    products: [
        .library(name: "SmorzaKit", targets: ["SmorzaKit"])
    ],
    targets: [
        .target(
            name: "SmorzaKit",
            path: "Sources/SmorzaKit"
        )
    ]
)
