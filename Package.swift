// swift-tools-version: 6.0
// Kesit: a small menu bar app for screenshots and screen videos.
// Built with SwiftPM; Scripts/build-app wraps the executable in a signed .app bundle. No outside packages.
import PackageDescription

let package = Package(
    name: "Kesit",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "Kesit", targets: ["Kesit"]),
    ],
    targets: [
        // Which language the app speaks. The texts themselves stand where they are used.
        .target(name: "KesitWords"),
        // Geometry, drawing, file names and the recents list: no AppKit and no ScreenCaptureKit, so it is testable
        // without a screen.
        .target(name: "KesitCore", dependencies: ["KesitWords"]),
        // Reading the text in a picture, with macOS's own Vision. Used only in a process of its own.
        .target(name: "KesitText", dependencies: ["KesitCore"]),
        // What a recorded video still needs: the speech loud enough, the last picture until the end. Used by both programs,
        // each time in a process that ends; it knows neither of them.
        .target(name: "KesitVideo"),
        .executableTarget(
            name: "Kesit",
            dependencies: ["KesitCore", "KesitText", "KesitVideo", "KesitWords"],
            linkerSettings: [.linkedFramework("Carbon")]
        ),
        // Demo videos: recording with the pointer's way, zooms, editor and export. It knows nothing of Kesit, which starts
        // its program and passes arguments.
        .target(name: "KesitFilm", dependencies: ["KesitVideo", "KesitWords"]),
        .executableTarget(name: "KesitTanitim", dependencies: ["KesitFilm"]),
        .testTarget(name: "KesitFilmTests", dependencies: ["KesitFilm"]),
        .testTarget(name: "KesitVideoTests", dependencies: ["KesitVideo"]),
        .testTarget(name: "KesitCoreTests", dependencies: ["KesitCore", "KesitWords"]),
        .testTarget(name: "KesitTextTests", dependencies: ["KesitText", "KesitCore"]),
    ]
)
