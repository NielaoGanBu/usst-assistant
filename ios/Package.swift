// swift-tools-version: 5.9
import PackageDescription

// 只用来在命令行测试 UsstAssistant/Core 里的纯逻辑。App 本身用 UsstAssistant.xcodeproj 构建。
let package = Package(
    name: "UsstCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    targets: [
        .target(name: "UsstCore", path: "UsstAssistant/Core"),
        .testTarget(name: "UsstCoreTests", dependencies: ["UsstCore"], path: "Tests/UsstCoreTests"),
    ]
)
