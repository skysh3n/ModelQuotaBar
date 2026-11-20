---
kind: configuration_system
name: ModelQuotaBar 配置系统：UserDefaults + 共享容器 JSON + 凭据文件三轨持久化
category: configuration_system
scope:
    - '**'
source_files:
    - Sources/QuotaCore/AppSettings.swift
    - Sources/QuotaCore/SharedStore.swift
    - Sources/QuotaCore/Support/CredentialStore.swift
    - App/AppEnvironment.swift
    - App/ModelQuotaBarApp.swift
---

## 1. 采用的方案

本项目没有使用任何第三方配置库，也没有 `.env` / `yaml` / `toml` 等外部配置文件。运行时配置通过三层本地持久化实现：

- **应用开关与 UI 偏好** → `UserDefaults`（`AppSettings`）。
- **主应用与 WidgetKit 小组件之间的共享数据** → 共享沙盒容器下的 JSON 文件（`SharedStore`）。
- **各 Provider 的登录凭据（Cookie/Token）** → 同一共享容器下的加密权限 JSON 文件（`CredentialStore`）。

所有配置均无远程下发、无环境变量注入、无 feature flag 框架；配置即「用户在本机留下的状态」。

## 2. 关键文件

| 文件 | 职责 |
|---|---|
| `Sources/QuotaCore/AppSettings.swift` | 封装 `enabledProviderIDs`，读写 `UserDefaults` 并同步到共享目录 |
| `Sources/QuotaCore/SharedStore.swift` | 主应用 ↔ 小组件共享存储（启用列表、额度快照），含路径解析、原子写入、快照合并 |
| `Sources/QuotaCore/Support/CredentialStore.swift` | 凭据文件 I/O，含旧位置迁移、`0o600` 权限设置、`CredentialError` |
| `App/AppEnvironment.swift` | 全局依赖容器，组装 `AppSettings` + `QuotaStore`，监听变化后刷新小组件时间线 |
| `App/ModelQuotaBarApp.swift` | SwiftUI `@main` 入口，把 `AppEnvironment` 注入为 `.environment(_:)` |
| `Widget/QuotaWidget.swift` | WidgetKit 扩展，从 `SharedStore.loadSnapshots()` 读取渲染数据 |

## 3. 架构与约定

### 3.1 共享容器的路径策略

`SharedStore.containerURL` 通过 `resolveContainerURL(appSupport:home:)` 判断当前进程是否运行在小组件沙盒内：

- 小组件进程：`.applicationSupportDirectory` 已经落在自身容器下，直接作为 base。
- 主应用进程：需要手动拼出 `~/Library/Containers/<widgetBundleIdentifier>/Data/Library/Application Support/ModelQuotaBar/`。

共享目录由 `widgetBundleIdentifier = "com.skysh3n.ModelQuotaBar.widget"` 推导，注释明确标注：修改 Xcode bundle ID 时必须同步改这里。该设计刻意避免 App Group（无需 provisioning profile，clone 构建门槛低）。

### 3.2 配置分层与优先级

`AppSettings.resolveInitialProviderIDs` 按以下顺序合并来源：

1. `UserDefaults` 中已保存的 `enabledProviderIDs`。
2. 若 UserDefaults 不存在（首次启动或旧版本升级），回退到共享目录中的 `enabled-sources.json`。
3. 若两者都不存在，再扫描 `CredentialStore` 中已有完整凭据的来源，自动补齐，避免「主界面只启千问、小组件却显示 Cursor/DeepSeek」的两套真相。
4. 过滤掉未知 `ProviderID` 和重复项。

### 3.3 双写机制

`AppSettings.persist()` 同时写入两处：

```swift
defaults.set(enabledProviderIDs.map(\.rawValue), forKey: Key.enabledProviders)
SharedStore.saveEnabledProviderIDs(enabledProviderIDs.map(\.rawValue))
```

这样主应用读 `UserDefaults`，小组件读共享 JSON，保证两端一致。

### 3.4 凭据存储的特殊处理

`CredentialStore` 不使用钥匙串，原因是钥匙串按代码签名识别调用方，本地自编译签名每次变化都会弹系统密码框。改用文件，并通过 `FileManager.default.setAttributes([.posixPermissions: 0o600], ...)` 限制属主读写。

同时支持从旧位置（`~/Library/Application Support/ModelQuotaBar/credentials.json`）迁移到新共享容器，迁移成功才删除旧文件。

### 3.5 小组件数据流

主应用抓取完成后调用 `SharedStore.saveMerging(_:keeping:)`，先按 keepIDs 过滤缓存与新数据，再原子写入 `quota-snapshot.json`；小组件侧通过 `WidgetCenter.shared.reloadAllTimelines()` 触发刷新。

## 4. 约定与约束

- **配置键名集中声明**：`AppSettings.Key` 枚举集中管理 UserDefaults key（如 `enabledProviderIDs`），新增配置应沿用此模式。
- **共享文件名固定**：`snapshotFileName = "quota-snapshot.json"`、`enabledFileName = "enabled-sources.json"`、`fileName = "credentials.json"`，新增共享文件需在此处注册。
- **共享目录不可写时降级**：`SharedStore.isShared` 检测可写性，小组件读到空数据而非崩溃。
- **凭据文件权限强制为 `0o600`**：`CredentialStore.persist` 在原子写入后显式设置 posix 权限，这是唯一落盘凭据的路径。
- **bundle ID 与共享路径强耦合**：`SharedStore.widgetBundleIdentifier` 是硬编码常量，修改 Xcode bundle ID 必须同步更新此处，否则小组件无法找到共享目录。
- **无环境变量/远程配置**：仓库中未发现 `.env`、`Info.plist` 之外的运行时配置加载逻辑，所有行为差异仅来自本机持久化文件。
- **WidgetSnapshot 独立于内部模型**：`WidgetSnapshot` 刻意不复用 `QuotaSnapshot`，以减少跨进程传输字段，避免已安装小组件因内部模型变更而崩溃。

## 5. 未覆盖的配置维度

- 无 feature flag 系统。
- 无多环境（dev/stage/prod）配置切换。
- 无网络超时、重试次数等运行时参数暴露给用户。
- 无配置 schema 校验（JSON 结构靠 Codable 解码失败兜底）。