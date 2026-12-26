// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MacBatteryGuard",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "MacBatteryGuardCore", targets: ["MacBatteryGuardCore"]),
        .executable(name: "macbatteryguardd", targets: ["MacBatteryGuardDaemon"]),
        .executable(name: "MacBatteryGuard", targets: ["MacBatteryGuardApp"])
    ],
    targets: [
        .target(
            name: "CSMC",
            publicHeadersPath: "include"
        ),
        .target(
            name: "MacBatteryGuardCore",
            dependencies: ["CSMC"],
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("Foundation"),
                .linkedFramework("SystemConfiguration")
            ]
        ),
        .executableTarget(
            name: "MacBatteryGuardDaemon",
            dependencies: ["MacBatteryGuardCore"]
        ),
        .executableTarget(
            name: "MacBatteryGuardApp",
            dependencies: ["MacBatteryGuardCore"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("Carbon"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("ServiceManagement")
            ]
        )
    ]
)
