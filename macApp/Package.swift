// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Zvod",
    platforms: [.macOS(.v14)],
    // Sparkle — оновлення аппки (docs/specs/updates.md); UI свій, Sparkle лише шукає, качає, перевіряє підпис і ставить.
    dependencies: [.package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.1")],
    targets: [
        .target(name: "ZvodCore"),
        .executableTarget(
            name: "Zvod",
            dependencies: ["ZvodCore", .product(name: "Sparkle", package: "Sparkle")],
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"]), .linkedFramework("Carbon"), .linkedFramework("ServiceManagement"), .linkedFramework("UserNotifications"), .linkedFramework("LocalAuthentication"), .linkedFramework("WebKit")]
        ),
        // lebase-mcp: MCP-сервер аппки для агента (docs/specs/lebase-mcp.md), лежить у Lebase.app/Contents/MacOS.
        .executableTarget(name: "LebaseMCP", dependencies: ["ZvodCore"]),
        // lebase-script: помічник скриптів синку модулів (docs/specs/module-scripts.md) — JavaScriptCore без доступу назовні,
        // усі виклики `lebase.*` виконує аппка. Від ядра не залежить.
        .executableTarget(name: "LebaseScript", linkerSettings: [.linkedFramework("JavaScriptCore")]),
        .testTarget(name: "ZvodCoreTests", dependencies: ["ZvodCore"]),
    ]
)
