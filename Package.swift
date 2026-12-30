// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Folivyn",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Folivyn", targets: ["EditorApp"]),
        .library(name: "PreviewSupport", type: .static, targets: ["EditorCore", "EditorUI"])
    ],
    dependencies: [],
    targets: [
        .target(name: "EditorCore", resources: [.process("Resources")]),
        .target(name: "EditorUI", resources: [.process("Resources")]),
        .executableTarget(name: "EditorApp", dependencies: ["EditorCore", "EditorUI"]),
        // Exercise the same source and localized resources as the signed
        // extension. Only the build script packages the .appex entry point.
        .target(name: "QuickLookController", dependencies: ["EditorCore", "EditorUI"],
                path: "Extensions/QuickLook", exclude: ["Info.plist", "Preview.entitlements"],
                resources: [.process("Resources")]),
        .testTarget(name: "QuickLookControllerTests", dependencies: ["QuickLookController", "EditorCore", "EditorUI"]),
        .testTarget(name: "EditorCoreTests", dependencies: ["EditorCore"]),
        .testTarget(name: "EditorAppTests", dependencies: ["EditorApp", "EditorCore", "EditorUI"])
    ],
    swiftLanguageVersions: [.v5]
)
