// swift-tools-version:5.9
import Foundation
import PackageDescription

// Smorza Pro, a private package, is built in when SMORZA_PRO_PATH names its checkout, as scripts/build.sh does when
// it finds one. Without it this is the free app, all of it in this repository.
let proPath = Context.environment["SMORZA_PRO_PATH"].flatMap { $0.isEmpty ? nil : $0 }
// SwiftPM names a package at a path after its folder.
let proPackage = proPath.map { URL(fileURLWithPath: $0).lastPathComponent.lowercased() }

let package = Package(
    name: "Smorza",
    platforms: [.macOS("14.4")],
    dependencies: [
        // The protocols an extension implements, in a package of their own so the extension can depend on them.
        .package(path: "SmorzaKit"),
        // Updates. The binary framework is copied into the app by scripts/bundle.sh.
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.10.0"),
        // Global shortcuts the user can change, with the recorder for the settings window.
        .package(url: "https://github.com/sindresorhus/KeyboardShortcuts", from: "2.0.0"),
    ] + (proPath.map { [.package(path: $0)] } ?? []),
    targets: [
        .target(
            name: "MixerCore",
            dependencies: [.product(name: "SmorzaKit", package: "SmorzaKit")],
            path: "Sources/MixerCore"
        ),
        .executableTarget(
            name: "Smorza",
            dependencies: [
                "MixerCore",
                .product(name: "SmorzaKit", package: "SmorzaKit"),
                .product(name: "Sparkle", package: "Sparkle"),
                .product(name: "KeyboardShortcuts", package: "KeyboardShortcuts"),
            ] + (proPackage.map { [.product(name: "SmorzaPro", package: $0)] } ?? []),
            path: "Sources/Smorza",
            swiftSettings: [
                // App Intents: the compiler writes the values Shortcuts needs, and scripts/bundle.sh turns them
                // into the app's Metadata.appintents, as Xcode would. The protocol list is Apple's, from the
                // toolchain (usr/share/swift/SwiftConstantValues/AppIntents.json).
                .unsafeFlags(
                    [
                        "-emit-const-values-path", "\(Context.packageDirectory)/.build/Smorza.swiftconstvalues",
                        "-Xfrontend", "-const-gather-protocols-file",
                        "-Xfrontend", "\(Context.packageDirectory)/scripts/app-intents-protocols.json",
                    ],
                    .when(configuration: .release)
                )
            ] + (proPath == nil ? [] : [.define("SMORZA_PRO")]),
            linkerSettings: [
                .linkedFramework("AudioToolbox"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("ServiceManagement"),
                // The app carries Sparkle.framework in Contents/Frameworks.
                .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"]),
            ]
        ),
        // Command Line Tools ship neither XCTest nor Swift Testing, so the checks are a plain executable.
        .executableTarget(
            name: "MixerCoreChecks",
            dependencies: ["MixerCore"],
            path: "Checks/MixerCoreChecks"
        ),
    ]
)
