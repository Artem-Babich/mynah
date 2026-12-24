// swift-tools-version: 6.0
// SPDX-License-Identifier: GPL-3.0-or-later
import PackageDescription

let package = Package(
    name: "Mynah",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Mynah", targets: ["Mynah"]),
        .executable(name: "mynah-cli", targets: ["MynahCLI"]),
    ],
    dependencies: [
        .package(url: "https://github.com/FluidInference/FluidAudio.git", from: "0.18.4"),
        // Self-update (R54): MIT, binary framework copied into Mynah.app/Contents/Frameworks by build-app.sh.
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.10.1"),
    ],
    targets: [
        // Pure logic, no audio/UI/model dependencies — fully unit-tested.
        .target(
            name: "MynahCore",
            path: "src/MynahCore"
        ),
        // tinyasr C API; libtinyasr.a comes from scripts/build-tinyasr.sh (vendor/tinyasr, Rust).
        .systemLibrary(
            name: "CTinyASR",
            path: "src/CTinyASR"
        ),
        // llama.cpp C API (MIT) for text polish (R58); libllama.dylib comes from scripts/build-llama.sh, arm64 only.
        .systemLibrary(
            name: "CLlama",
            path: "src/CLlama"
        ),
        // Speech engines shared by app and CLI: Parakeet TDT v3 (FluidAudio) and tinyasr; the text polisher (llama.cpp).
        .target(
            name: "MynahEngine",
            dependencies: [
                "MynahCore",
                "CTinyASR",
                "CLlama",
                .product(name: "FluidAudio", package: "FluidAudio"),
            ],
            path: "src/MynahEngine",
            linkerSettings: [.unsafeFlags([
                "-L", Context.packageDirectory + "/.build/tinyasr",
                "-L", Context.packageDirectory + "/.build/llama",
            ])]
        ),
        // Menu-bar app: hotkey, recording, transcription, paste.
        .executableTarget(
            name: "Mynah",
            dependencies: [
                "MynahCore",
                "MynahEngine",
                .product(name: "Sparkle", package: "Sparkle"),
            ],
            path: "src/Mynah",
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        ),
        // CLI: download the model and transcribe a file (smoke test without UI).
        .executableTarget(
            name: "MynahCLI",
            dependencies: ["MynahCore", "MynahEngine"],
            path: "src/MynahCLI",
            // libllama.dylib (text polish) is used straight from the build folder by the dev CLI.
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", Context.packageDirectory + "/.build/llama"])]
        ),
        .testTarget(
            name: "MynahCoreTests",
            dependencies: ["MynahCore"],
            path: "src/test/MynahCoreTests"
        ),
    ],
    swiftLanguageModes: [.v5]
)
