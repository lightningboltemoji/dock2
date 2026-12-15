// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "dock2",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "dock2", targets: ["dock2"]),
    ],
    targets: [
        .target(name: "Dock2TOML", path: "Sources/Dock2TOML"),
        .target(name: "Dock2Core", dependencies: ["Dock2TOML"], path: "Sources/Dock2Core"),
        .systemLibrary(name: "Dock2NetFS", path: "Sources/Dock2NetFS"),
        .target(name: "Dock2System", dependencies: ["Dock2TOML", "Dock2Core", "Dock2NetFS"], path: "Sources/Dock2System"),
        .binaryTarget(name: "DockWasm", path: "Frameworks/DockWasm.xcframework"),
        .target(name: "Dock2Plugins", dependencies: ["Dock2TOML", "Dock2Core", "Dock2System", "DockWasm"], path: "Sources/Dock2Plugins",
                linkerSettings: [.linkedLibrary("iconv")]),
        .binaryTarget(name: "DockCalc", path: "Frameworks/DockCalc.xcframework"),
        .target(name: "Dock2Calc", dependencies: ["DockCalc"], path: "Sources/Dock2Calc"),
        .target(name: "Dock2Shell", dependencies: ["Dock2Core", "Dock2System", "Dock2Plugins", "Dock2Calc"], path: "Sources/Dock2Shell"),
        .executableTarget(name: "dock2", dependencies: ["Dock2TOML", "Dock2Core", "Dock2System", "Dock2Shell"], path: "Sources/dock2"),
        .testTarget(name: "Dock2TOMLTests", dependencies: ["Dock2TOML"], path: "Tests/Dock2TOMLTests"),
        .testTarget(name: "Dock2CalcTests", dependencies: ["Dock2Calc"], path: "Tests/Dock2CalcTests"),
        .testTarget(name: "Dock2CoreTests", dependencies: ["Dock2TOML", "Dock2Core"], path: "Tests/Dock2CoreTests"),
        // Fixtures: the icon tests' catalogs' sources, which `make fixtures` compiles into .build/fixtures.
        .testTarget(name: "Dock2SystemTests", dependencies: ["Dock2TOML", "Dock2Core", "Dock2System"], path: "Tests/Dock2SystemTests",
                    exclude: ["Fixtures"]),
        .testTarget(name: "Dock2PluginsTests", dependencies: ["Dock2TOML", "Dock2Core", "Dock2System", "Dock2Plugins"], path: "Tests/Dock2PluginsTests"),
    ]
)
