// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "thumbspan",
    platforms: [.macOS(.v14)],
    targets: [
        // Pure logic: layouts, geometry and hit-testing, touch ordering, shift/layer state, the
        // swipe decoder and the rules around swiped words. No AppKit; this is what the tests cover.
        .target(name: "ThumbspanCore", path: "Sources/ThumbspanCore"),
        // The stand-in desktop drawn behind the keyboard in images, replayed scenes and recordings.
        .target(name: "Backdrop", path: "Sources/Backdrop"),
        // The menu-bar app: panels, drawing, touch and mouse input, haptics, key posting.
        .executableTarget(
            name: "thumbspan",
            dependencies: ["ThumbspanCore", "Backdrop"],
            path: "Sources/thumbspan",
            linkerSettings: [.linkedFramework("AppKit"), .linkedFramework("Carbon")]
        ),
        // Not part of the app: a plain full-screen desktop to record Thumbspan on, and to run
        // the scenes on for real (scripts/stage.sh).
        .executableTarget(
            name: "stage",
            dependencies: ["ThumbspanCore", "Backdrop"],
            path: "Sources/stage",
            linkerSettings: [.linkedFramework("AppKit"), .linkedFramework("ScreenCaptureKit")]
        ),
        .testTarget(name: "ThumbspanCoreTests", dependencies: ["ThumbspanCore"], path: "Tests/ThumbspanCoreTests"),
        // Scripted fingers through the app's own views and controller, offscreen.
        .testTarget(name: "ThumbspanAppTests", dependencies: ["thumbspan", "ThumbspanCore"], path: "Tests/ThumbspanAppTests"),
    ],
    // Swift 5 language mode: the app hasn't been annotated for strict concurrency.
    swiftLanguageModes: [.v5]
)
