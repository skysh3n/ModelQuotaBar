---
kind: dependency_management
name: Swift Package + Xcode 双构建依赖管理（无第三方库）
category: dependency_management
scope:
    - '**'
source_files:
    - Package.swift
    - scripts/test.sh
    - scripts/build.sh
    - .github/workflows/ci.yml
---

## 1. 使用的系统/方法

本项目是纯 Swift/macOS 应用，**没有引入任何第三方 Swift Package、CocoaPods、Carthage 或 vendored 库**。所有依赖均为 Apple SDK：

- `Sources/QuotaCore` 中所有 `.swift` 文件仅 `import Foundation`，网络请求使用 `URLSession`，UI 由 App/Widget 中的 SwiftUI/AppKit 提供。
- 依赖声明集中在根目录的 `Package.swift`，但只用于定义 `QuotaCore` 模块与单元测试目标；它不声明任何外部依赖（`dependencies: []` 为空）。
- 实际的应用与小组件扩展通过 Xcode 工程 `ModelQuotaBar.xcodeproj` 直接编译源码，而非依赖 SPM 产物。

## 2. 关键文件

- `Package.swift` — SPM 清单，仅声明 `QuotaCore` library target，平台限制为 macOS 14，语言模式强制 `swiftLanguageMode(.v5)`。
- `scripts/test.sh` — 绕过 `swift test`，直接用 `swiftc` 编译 QuotaCore 与 Tests，因为 XCTest.framework 只在完整 Xcode 中可用，Command Line Tools 环境不可用。
- `scripts/build.sh` — 调用 `xcodebuild` 构建 ModelQuotaBar.app 与 QuotaWidget.appex，输出到仓库外的 `BUILD_DIR`（默认 `$HOME/Library/Caches/ModelQuotaBar/xcode`），再 `ditto` 复制到 `dist/`。
- `.github/workflows/ci.yml` — GitHub Actions 在 `macos-15` runner 上执行 `./scripts/test.sh`、`swift build`（校验 Package.swift 可构建）、`./scripts/build.sh`（`NO_SIGN=1`）并验证 Widget 扩展已嵌入。

## 3. 架构与约定

- **SPM 仅服务于测试与模块边界**：注释明确说明“这个清单只用来给 QuotaCore 建模块、跑单元测试”，应用本体和 WidgetKit 扩展各自把 `Sources/QuotaCore` 源码直接编进自己的模块，避免在 Xcode 工程中嵌入 framework。
- **Xcode 工程是主构建入口**：应用与小组件扩展的 target、签名、Bundle 配置等全部在 `ModelQuotaBar.xcodeproj` 中维护。
- **测试不使用 XCTest 框架**：`scripts/test.sh` 注释写明“测试因此不依赖任何测试框架，由 Tests/QuotaCoreTests/TestSupport.swift 里的执行器直接跑”，通过 `-enable-testing` 暴露 internal API 供测试访问。
- **构建产物隔离 iCloud FileProvider**：`DERIVED` 与 `TEST_BUILD_DIR` 都放在仓库外（`$HOME/Library/Caches/ModelQuotaBar/...`），因为当仓库位于 iCloud 同步目录时，FileProvider 附加的 `com.apple.fileprovider.*` / `decmpfs` 扩展属性会导致 `codesign` 拒绝。
- **小组件版本号动态生成**：`BUILD_NUMBER="${BUILD_NUMBER:-$(date +%Y%m%d%H%M%S)}"`，每次构建生成新值以绕过 WidgetKit 按 `CFBundleVersion` 缓存旧扩展的问题。

## 4. 约定与约束

- **无第三方依赖**：仓库中没有 `Package.resolved`、`Podfile.lock`、`Cartfile`、`go.sum`、`package.json` 等锁文件或私有注册表配置；所有代码仅依赖 Apple SDK。
- **Swift 语言模式锁定 v5**：`Package.swift` 显式设置 `.swiftLanguageMode(.v5)`，注释解释“QuotaCore 里还有 TaskGroup 传 Any? 之类的 Swift 5 写法，升级语言模式要单独改代码”。
- **最低平台 macOS 14**：Package.swift 与 test.sh 均将最低版本设为 macOS 14.0。
- **CI 必须通过 `swift build`**：workflow 显式运行 `swift build` 以“确保 Package.swift 本身也能构建（Xcode 工程不经过它，容易漏掉语言模式问题）”。
- **构建脚本要求 xcodebuild 存在**：`scripts/build.sh` 开头检查 `command -v xcodebuild`，不存在则退出。
- **签名相关环境变量**：`TEAM_ID` 指定开发团队，`NO_SIGN=1` 跳过签名（仅验证编译），`CONFIGURATION` 默认 Release，`BUILD_DIR` 自定义 DerivedData 路径。
- **安装后清理扩展属性**：build.sh 在安装提示中要求 `xattr -cr "/Applications/$APP_BUNDLE_NAME"`，因为 iCloud FileProvider 可能在拷贝后重新附加属性导致签名校验失败。