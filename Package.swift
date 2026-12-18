// swift-tools-version: 6.0
import PackageDescription

// Dependencies point downward only:
//   CaptureDeck (app) -> EditorUI -> EditorEngine -> CoreModels
//   CaptureDeck (app) -> CaptureEngine, Platform, DesignSystem -> CoreModels
// Interface code is mostly SwiftUI view building, which compiles far smaller when optimised for size. Code that does heavy work on
// pixels (capture, the image editor's engine) keeps the speed optimisation; Studio's frame drawing is done by the GPU either way.
let small: [SwiftSetting] = [.unsafeFlags(["-Osize"], .when(configuration: .release))]

let package = Package(
    name: "CaptureDeck",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "CaptureDeck", targets: ["CaptureDeck"]),
    ],
    targets: [
        // Pure value types and protocols shared by every module. No UI, no frameworks beyond CoreGraphics.
        .target(name: "CoreModels", swiftSettings: small),
        // UI tokens and theming.
        .target(name: "DesignSystem", swiftSettings: small),
        // Getting pixels: ScreenGrabber, capture modes. Never imports SwiftUI.
        .target(name: "CaptureEngine", dependencies: ["CoreModels"]),
        // Screen recording: capture, microphone, movie writing and export. No UI.
        .target(name: "RecordingEngine"),
        // Recording controls, click and key highlights, and the review window.
        .target(name: "RecordingUI", dependencies: ["RecordingEngine", "DesignSystem"], swiftSettings: small),
        // System services: permissions, clipboard, global hotkeys.
        .target(name: "Platform", dependencies: ["CoreModels"], swiftSettings: small),
        // Uploading to S3-compatible storage and Google Drive. Foundation, CryptoKit and AuthenticationServices only. Does nothing until used.
        .target(name: "Cloud", dependencies: ["Platform", "CoreModels"], swiftSettings: small),
        // Settings registry and typed store: the only code that touches UserDefaults. Features read values through it.
        .target(name: "Settings", dependencies: ["CoreModels"], swiftSettings: small),
        // Saved captures on disk: one folder per capture, pruning by count, age and size. Foundation and ImageIO only. No UI.
        .target(name: "History", swiftSettings: small),
        // Checking GitHub for a newer release, proving the download is genuine, and swapping it in. Foundation only.
        .target(name: "Updates", swiftSettings: small),
        // The tabbed Settings window, generated from the registry.
        .target(name: "SettingsUI", dependencies: ["Settings", "CoreModels", "DesignSystem", "Platform"], swiftSettings: small),
        // The Studio video editor's engine: edit timeline maths, building the edited video, export. No UI.
        .target(name: "StudioEngine", dependencies: ["RecordingEngine", "CoreModels", "EditorEngine"], swiftSettings: small),
        // The Studio window: stage, timeline and inspector.
        .target(name: "StudioUI", dependencies: ["StudioEngine", "RecordingEngine", "DesignSystem", "Platform", "EditorEngine", "CoreModels"], swiftSettings: small),
        // Editor document model, image operations, commands (undo/redo). No UI.
        .target(name: "EditorEngine", dependencies: ["CoreModels"]),
        // Editor windows, tabs, canvas, menus (AppKit).
        .target(name: "EditorUI", dependencies: ["EditorEngine", "CoreModels", "DesignSystem", "Platform", "Settings", "Cloud"], swiftSettings: small),
        // App shell and composition root.
        .executableTarget(
            name: "CaptureDeck",
            dependencies: ["CoreModels", "CaptureEngine", "Platform", "DesignSystem", "EditorUI", "Settings", "SettingsUI", "RecordingEngine", "RecordingUI", "Updates", "History", "Cloud", "StudioUI", "StudioEngine"], swiftSettings: small
        ),
        .testTarget(name: "UpdatesTests", dependencies: ["Updates"]),
        // End-to-end checks that run the real code against stand-in servers and synthetic media. Not part of the app.
        .testTarget(name: "E2ETests", dependencies: ["Cloud", "Platform", "CoreModels", "CaptureEngine", "EditorEngine", "RecordingEngine", "RecordingUI", "StudioEngine", "StudioUI", "History"]),
        .testTarget(name: "StudioEngineTests", dependencies: ["StudioEngine", "RecordingEngine"]),
        .testTarget(name: "StudioUITests", dependencies: ["StudioUI", "StudioEngine", "RecordingEngine"]),
        .testTarget(name: "CloudTests", dependencies: ["Cloud", "Platform", "CoreModels"]),
        .testTarget(name: "HistoryTests", dependencies: ["History"]),
        .testTarget(name: "CaptureDeckAppTests", dependencies: ["CaptureDeck", "History", "EditorUI", "EditorEngine", "CoreModels", "Settings", "SettingsUI"]),
        .testTarget(name: "CoreModelsTests", dependencies: ["CoreModels"]),
        .testTarget(name: "DesignSystemTests", dependencies: ["DesignSystem"]),
        .testTarget(name: "CaptureEngineTests", dependencies: ["CaptureEngine", "CoreModels"]),
        .testTarget(name: "SettingsTests", dependencies: ["Settings", "CoreModels"]),
        .testTarget(name: "EditorUITests", dependencies: ["EditorUI", "EditorEngine", "CoreModels", "History", "Platform"]),
        .testTarget(name: "EditorEngineTests", dependencies: ["EditorEngine", "CoreModels"]),
        .testTarget(name: "PlatformTests", dependencies: ["Platform", "CoreModels"]),
        .testTarget(name: "RecordingEngineTests", dependencies: ["RecordingEngine"]),
        .testTarget(name: "RecordingUITests", dependencies: ["RecordingUI", "RecordingEngine"]),
    ]
)
