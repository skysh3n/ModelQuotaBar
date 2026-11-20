---
kind: build_system
name: macOS SwiftUI 应用的构建、测试与 CI 流水线
category: build_system
scope:
    - '**'
source_files:
    - Package.swift
    - scripts/build.sh
    - scripts/test.sh
    - scripts/install.sh
    - .github/workflows/ci.yml
---

## 1. 使用的系统与工具

- **Xcode / xcodebuild**：应用（`ModelQuotaBar`）与 WidgetKit 小组件扩展（`QuotaWidget`）通过 `ModelQuotaBar.xcodeproj` 工程构建，由 `scripts/build.sh` 封装。
- **Swift Package Manager (SPM)**：`Package.swift` 仅声明 `QuotaCore` 库与 Swift 5 语言模式，注释明确说明“应用本体和小组件扩展是 Xcode 工程里的两个 target”，SPM 产物不用于分发，只给 QuotaCore 建模块和跑单元测试。
- **swiftc 直接编译**：`scripts/test.sh` 绕过 `swift test`，直接用 `swiftc -enable-testing` 编译 `Sources/QuotaCore` 与 `Tests/QuotaCoreTests`，因为 XCTest.framework 只在完整 Xcode 中提供，Command Line Tools 环境不可用。
- **GitHub Actions CI**：`.github/workflows/ci.yml` 在 `macos-15` runner 上执行测试、`swift build`、无签名构建，并校验 WidgetKit 扩展是否嵌入。
- **Apple 代码签名**：WidgetKit 扩展必须由 Apple 签发的证书签名才会被系统加载；ad-hoc 或无签名扩展会被 pluginkit 静默忽略（见 `scripts/build.sh` 注释）。

## 2. 关键文件

- `Package.swift` — SPM 清单，定义 `QuotaCore` 库与 Swift 5 语言模式。
- `scripts/build.sh` — xcodebuild 封装：选择 scheme/configuration、注入 `CURRENT_PROJECT_VERSION`、处理签名与 `dist/` 输出。
- `scripts/test.sh` — 纯 swiftc 编译 + 运行单元测试的脚本。
- `scripts/install.sh` — 构建 → 复制到 `/Applications` → 启动的便捷脚本。
- `.github/workflows/ci.yml` — GitHub Actions 流水线。
- `dist/` — 构建产物目录（`大模型额度.app`）。

## 3. 架构与约定

### 3.1 双入口构建

- **应用与小组件**：通过 Xcode 工程中的两个 target 构建，共享 `Sources/QuotaCore` 源码（不是 framework 依赖），避免在工程中嵌 framework 的麻烦。
- **SPM 仅服务于测试**：`Package.swift` 的注释写明它“只用来给 QuotaCore 建模块、跑单元测试”，且 `swiftLanguageMode(.v5)` 与工程 `SWIFT_VERSION = 5.0` 保持一致。

### 3.2 版本号策略

- WidgetKit 按 `CFBundleVersion` 判断扩展是否更新。`scripts/build.sh` 每次构建生成动态 `BUILD_NUMBER`（默认 `date +%Y%m%d%H%M%S`），并通过 `-CURRENT_PROJECT_VERSION=$BUILD_NUMBER` 注入，防止系统复用旧扩展导致新枚举/代码不生效。

### 3.3 构建产物位置

- DerivedData 刻意放在仓库外：`$HOME/Library/Caches/ModelQuotaBar/xcode`（可被 `BUILD_DIR` 覆盖），原因是仓库若位于 iCloud 同步目录（如「桌面」），FileProvider 会给产物附加 `com.apple.fileprovider.*` / `decmpfs` 扩展属性，codesign 会拒绝。
- 最终产物复制至 `dist/大模型额度.app`，使用 `ditto` 保留扩展属性与签名，随后 `xattr -cr` 清理可能破坏签名校验的属性。

### 3.4 签名与安装

- 支持三种方式：
  - `TEAM_ID=ABCDE12345 ./scripts/build.sh` — 指定开发团队签名。
  - `./scripts/build.sh` — 使用工程里已配好的签名设置。
  - `NO_SIGN=1 ./scripts/build.sh` — 跳过签名，仅验证编译。
- `scripts/install.sh` 复用 `build.sh`，先 `pkill -x ModelQuotaBar` 与 `pkill -x QuotaWidget`（小组件扩展进程跨重装常驻，需杀掉才能刷新配置列表），再用 `ditto` 复制到 `/Applications` 并 `open`。

### 3.5 测试体系

- 不使用 XCTest.framework，而是 `swiftc -enable-testing` 编译被测模块与测试源，由 `Tests/QuotaCoreTests/TestSupport.swift` 中的自定义执行器驱动。
- 目标平台固定为 `uname -m -apple-macosx14.0`（ARM/Intel 自动适配）。
- CI 同时运行 `./scripts/test.sh` 与 `swift build`，确保 `Package.swift` 本身也能构建，避免语言模式漂移。

### 3.6 CI 流水线

- 触发条件：`main` 分支 push 与所有 pull_request。
- 步骤：显示 `xcodebuild -version` / `swift --version` → 运行单元测试 → `swift build` → `NO_SIGN=1 ./scripts/build.sh` → 校验 `dist/*.app/Contents/PlugIns/QuotaWidget.appex/Contents/Info.plist` 存在。

## 4. 约定与约束

- **必须使用 Xcode 构建应用与小组件**：`scripts/build.sh` 开头检查 `xcodebuild` 是否存在，否则退出。
- **WidgetKit 扩展必须签名**：未签名/ad-hoc 扩展会被 pluginkit 静默忽略；CI 以 `NO_SIGN=1` 跳过签名，但本地调试需要 Apple 签发证书。
- **钥匙串解锁**：CodeSign 失败常见原因是屏幕锁定导致钥匙串上锁，脚本会在日志含 `errSec|interaction|locked` 时给出提示。
- **构建目录必须在仓库外**：`scripts/build.sh` 与 `scripts/test.sh` 均将 DerivedData/临时产物放到 `$HOME/Library/Caches/ModelQuotaBar/*`，规避 iCloud FileProvider 对扩展属性的干扰。
- **QuotaCore 保持 Swift 5 语言模式**：`Package.swift` 显式设置 `.swiftLanguageMode(.v5)`，注释指出升级语言模式需单独改代码（例如 `TaskGroup` 传 `Any?` 等 Swift 5 写法）。
- **应用 Bundle 名使用中文**：`APP_BUNDLE_NAME="大模型额度.app"`，Finder 优先显示 `CFBundleDisplayName`，但系统缓存顽固时文件名先被看到，直接用中文名最省事；可执行文件名仍保持英文 `ModelQuotaBar`。
- **CI 要求小组件扩展嵌入成功**：流水线最后一步断言 `dist/*.app/Contents/PlugIns/QuotaWidget.appex/Contents/Info.plist` 存在，否则 CI 失败。
- **安装前杀掉旧进程**：`scripts/install.sh` 强制 `pkill -x ModelQuotaBar` 与 `pkill -x QuotaWidget`，避免测试到旧版本或小组件配置不刷新。
