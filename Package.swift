// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MagicMemoryStickCreator",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "MagicMemoryStickCreator", targets: ["MagicMemoryStickCreator"]),
        .executable(name: "mmsc", targets: ["mmsc"]),
    ],
    targets: [
        .target(name: "CKirk", cSettings: [.unsafeFlags(["-w"])]),
        .target(
            name: "CPSPDecrypt",
            dependencies: ["CKirk"],
            exclude: ["LICENSE.TXT", "UPSTREAM"],
            cSettings: [.headerSearchPath("."), .unsafeFlags(["-w"])],
            cxxSettings: [.headerSearchPath("."), .unsafeFlags(["-w"])],
            linkerSettings: [.linkedLibrary("z")]
        ),
        .target(name: "JigKickCore", dependencies: ["CKirk", "CPSPDecrypt"]),
        .executableTarget(name: "MagicMemoryStickCreator", dependencies: ["JigKickCore"]),
        .executableTarget(name: "mmsc", dependencies: ["JigKickCore"]),
        .testTarget(name: "JigKickCoreTests", dependencies: ["JigKickCore"]),
    ],
    swiftLanguageModes: [.v5],
    cxxLanguageStandard: .cxx17
)
