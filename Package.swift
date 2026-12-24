// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Pictor",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "Pictor", targets: ["Pictor"]),
        .executable(name: "update-signer", targets: ["UpdateSigner"]),
    ],
    targets: [
        // 纯逻辑：选区和坐标、标注文档、长图拼接、敏感信息识别、快捷键、文件和历史、出图排版。不依赖 AppKit，可单测。
        .target(name: "PictorCore"),
        // 菜单栏 App：截图采集、遮罩和工具条、标注绘制、贴图、录屏、识别、设置界面。
        .executableTarget(
            name: "Pictor",
            dependencies: ["PictorCore", "AppUpdater"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        // 检查更新和安装更新。Tessera 和 Pictor 两个仓库里是同一份，改了要一起改。
        .target(name: "AppUpdater"),
        // 发版工具，不进 App：生成签名密钥、给更新包签名。
        .executableTarget(name: "UpdateSigner", dependencies: ["AppUpdater"]),
        .testTarget(name: "AppUpdaterTests", dependencies: ["AppUpdater"]),
        .testTarget(name: "PictorCoreTests", dependencies: ["PictorCore"]),
        // 标注画出来的像素对不对（打码、放大镜），要用到 App 里的渲染代码。
        .testTarget(name: "PictorTests", dependencies: ["Pictor", "PictorCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
