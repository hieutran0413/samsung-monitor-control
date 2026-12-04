// swift-tools-version: 6.0
import Foundation
import PackageDescription

let settingsDesignKitPath = ProcessInfo.processInfo.environment["SETTINGS_DESIGN_KIT_PATH"] ?? "../SettingsDesignKit"
let packageDirectory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
let generatedDirectories = ["build", "__pycache__"].filter {
    FileManager.default.fileExists(atPath: packageDirectory.appendingPathComponent($0).path)
}

let package = Package(
    name: "SamsungMonitorControl",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "SamsungMonitorControl", targets: ["SamsungMonitorControl"])
    ],
    dependencies: [
        .package(name: "SettingsDesignKit", path: settingsDesignKitPath)
    ],
    targets: [
        .executableTarget(
            name: "SamsungMonitorControl",
            dependencies: [
                .product(name: "SettingsDesignKit", package: "SettingsDesignKit")
            ],
            path: ".",
            exclude: [
                "Agent", "README.md", "build.sh", "deep_scan.py", "docs", "probe_api.py",
                "samsung_ipc.py", "tests", "vendor"
            ] + generatedDirectories,
            sources: ["main.swift", "MonitorModel.swift", "DisplayControl.swift", "MonitorViews.swift", "MonitorSettingsView.swift"]
        )
    ],
    swiftLanguageModes: [.v5]
)
