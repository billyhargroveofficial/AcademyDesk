// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AcademyDesk",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .library(name: "AcademyDeskCore", targets: ["AcademyDeskCore"]),
        .executable(name: "AcademyDesk", targets: ["AcademyDesk"])
    ],
    targets: [
        .target(
            name: "AcademyDeskCore",
            linkerSettings: [
                .linkedLibrary("sqlite3"),
                .linkedFramework("Security"),
                .linkedFramework("CoreGraphics")
            ]
        ),
        .executableTarget(
            name: "AcademyDesk",
            dependencies: ["AcademyDeskCore"],
            resources: [
                .copy("Resources/Academy")
            ],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("WebKit"),
                .linkedFramework("IOKit"),
                .linkedFramework("Security"),
                .linkedLibrary("sqlite3")
            ]
        ),
        .testTarget(
            name: "AcademyDeskTests",
            dependencies: ["AcademyDeskCore", "AcademyDesk"]
        )
    ]
)
