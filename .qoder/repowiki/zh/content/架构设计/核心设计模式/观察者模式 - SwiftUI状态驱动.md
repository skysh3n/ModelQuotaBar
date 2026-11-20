# 观察者模式 - SwiftUI状态驱动

<cite>
**本文引用的文件**   
- [SharedStore.swift](file://Sources/QuotaCore/SharedStore.swift)
- [QuotaStore.swift](file://Sources/QuotaCore/QuotaStore.swift)
- [AppEnvironment.swift](file://App/AppEnvironment.swift)
- [ModelQuotaBarApp.swift](file://App/ModelQuotaBarApp.swift)
- [DashboardView.swift](file://App/Views/DashboardView.swift)
- [QuotaWidget.swift](file://Widget/QuotaWidget.swift)
- [AppSettings.swift](file://Sources/QuotaCore/AppSettings.swift)
</cite>

## 目录
1. [引言](#引言)
2. [项目结构](#项目结构)
3. [核心组件](#核心组件)
4. [架构总览](#架构总览)
5. [详细组件分析](#详细组件分析)
6. [依赖关系分析](#依赖关系分析)
7. [性能与优化](#性能与优化)
8. [故障排查](#故障排查)
9. [结论](#结论)
10. [附录：最佳实践与常见陷阱](#附录最佳实践与常见陷阱)

## 引言
本文围绕 ModelQuotaBar 中的“观察者模式”展开，重点解释 SwiftUI 的状态管理机制如何通过 `@Observable`、`@MainActor` 等现代 Swift 特性实现数据到 UI 的自动更新；说明 `SharedStore` 如何作为主应用与小组件之间的共享数据源；并给出在 MVVM 架构中如何使用 Store 作为 ViewModel 层，以及跨进程（主应用与小组件）的数据同步策略。文档同时包含架构图、时序图、流程图和常见问题排查建议，帮助读者从概念到实现全面理解。

## 项目结构
本项目采用分层组织方式：
- App 层：SwiftUI 视图、应用入口、全局环境容器。
- QuotaCore 层：业务逻辑、数据模型、存储与网络抓取协调。
- Widget 层：桌面小组件，负责读取共享快照并渲染。

```mermaid
graph TB
subgraph "应用层"
App["ModelQuotaBarApp<br/>应用入口"]
Env["AppEnvironment<br/>全局依赖容器"]
Dash["DashboardView<br/>主界面"]
end
subgraph "核心层"
Settings["AppSettings<br/>启用来源配置"]
Store["QuotaStore<br/>额度查询调度中心"]
Shared["SharedStore<br/>主应用与小组件共享存储"]
end
subgraph "小组件层"
Widget["QuotaWidget<br/>时间线 Provider + 视图"]
end
App --> Env
Env --> Store
Env --> Settings
Dash --> Env
Store --> Shared
Widget --> Shared
```

图表来源
- [ModelQuotaBarApp.swift:21-37](file://App/ModelQuotaBarApp.swift#L21-L37)
- [AppEnvironment.swift:5-42](file://App/AppEnvironment.swift#L5-L42)
- [DashboardView.swift:5-25](file://App/Views/DashboardView.swift#L5-L25)
- [AppSettings.swift:8-35](file://Sources/QuotaCore/AppSettings.swift#L8-L35)
- [QuotaStore.swift:19-53](file://Sources/QuotaCore/QuotaStore.swift#L19-L53)
- [SharedStore.swift:16-194](file://Sources/QuotaCore/SharedStore.swift#L16-L194)
- [QuotaWidget.swift:86-126](file://Widget/QuotaWidget.swift#L86-L126)

章节来源
- [ModelQuotaBarApp.swift:21-37](file://App/ModelQuotaBarApp.swift#L21-L37)
- [AppEnvironment.swift:5-42](file://App/AppEnvironment.swift#L5-L42)
- [DashboardView.swift:5-25](file://App/Views/DashboardView.swift#L5-L25)
- [AppSettings.swift:8-35](file://Sources/QuotaCore/AppSettings.swift#L8-L35)
- [QuotaStore.swift:19-53](file://Sources/QuotaCore/QuotaStore.swift#L19-L53)
- [SharedStore.swift:16-194](file://Sources/QuotaCore/SharedStore.swift#L16-L194)
- [QuotaWidget.swift:86-126](file://Widget/QuotaWidget.swift#L86-L126)

## 核心组件
- AppEnvironment：全局依赖容器，持有 `AppSettings` 与 `QuotaStore`，并在初始化时订阅 `QuotaStore` 的小组件数据变化回调，触发 WidgetKit 刷新。
- QuotaStore：额度查询调度中心，使用 `@Observable` 暴露结果集合、加载状态、最后更新时间等属性；提供 `refreshAll()` 并发抓取各 Provider 的结果，合并后落盘并写入共享存储。
- SharedStore：主应用与小组件之间的共享存储，负责读写 JSON 快照与启用来源列表，处理沙盒路径解析与原子写入。
- DashboardView：主界面，通过 `.environment(AppEnvironment.self)` 获取全局环境，直接观察 `QuotaStore` 的变化来刷新 UI。
- QuotaWidget：小组件时间线 Provider，读取 `SharedStore` 中的快照进行渲染，并在必要时后台刷新。

章节来源
- [AppEnvironment.swift:5-42](file://App/AppEnvironment.swift#L5-L42)
- [QuotaStore.swift:19-213](file://Sources/QuotaCore/QuotaStore.swift#L19-L213)
- [SharedStore.swift:16-194](file://Sources/QuotaCore/SharedStore.swift#L16-L194)
- [DashboardView.swift:5-25](file://App/Views/DashboardView.swift#L5-L25)
- [QuotaWidget.swift:86-126](file://Widget/QuotaWidget.swift#L86-L126)

## 架构总览
下图展示“观察者模式”在主应用与小组件中的协作方式：
- 主应用侧：`DashboardView` 通过 `AppEnvironment` 持有 `QuotaStore`，当 `QuotaStore` 的属性变化时，SwiftUI 自动重绘。
- 小组件侧：`QuotaWidget` 通过 `SharedStore` 读取上次写入的快照，独立渲染。
- 数据通道：`QuotaStore` 将最新快照写入 `SharedStore`，并通过回调通知应用层刷新小组件时间线。

```mermaid
sequenceDiagram
participant View as "DashboardView"
participant Env as "AppEnvironment"
participant Store as "QuotaStore"
participant Shared as "SharedStore"
participant Widget as "QuotaWidget"
View->>Env : 调用 refresh()
Env->>Store : refreshAll()
Store->>Store : 并发抓取各 Provider
Store->>Store : apply(updates)
Store->>Shared : save(merged snapshots)
Store-->>Env : onWidgetDataChanged?
Env->>Widget : reloadAllTimelines()
Widget->>Shared : loadSnapshots()
Widget-->>View : 小组件显示最新快照
```

图表来源
- [DashboardView.swift:36-44](file://App/Views/DashboardView.swift#L36-L44)
- [AppEnvironment.swift:31-41](file://App/AppEnvironment.swift#L31-L41)
- [QuotaStore.swift:84-151](file://Sources/QuotaCore/QuotaStore.swift#L84-L151)
- [QuotaStore.swift:182-212](file://Sources/QuotaCore/QuotaStore.swift#L182-L212)
- [SharedStore.swift:110-136](file://Sources/QuotaCore/SharedStore.swift#L110-L136)
- [QuotaWidget.swift:94-125](file://Widget/QuotaWidget.swift#L94-L125)

## 详细组件分析

### QuotaStore：MVVM 中的 ViewModel 层
`QuotaStore` 是典型的 ViewModel：它封装了数据获取、状态管理、缓存与发布逻辑，并通过 `@Observable` 暴露给 SwiftUI 视图。

- 关键属性
  - `results`: 各 Provider 的查询结果集合。
  - `isRefreshing`: 是否正在刷新。
  - `lastRefreshAt`: 最近一次成功拉取的时间。
  - `onWidgetDataChanged`: 当小组件数据变化时的回调。

- 关键方法
  - `syncWithSettings()`: 根据当前启用的 Provider 对齐结果数组，避免闪烁。
  - `refreshAll()`: 并发抓取所有已启用 Provider，合并结果并保存。
  - `publishToWidget()`: 将最新快照写入共享存储，并在内容变化时触发回调。

```mermaid
classDiagram
class QuotaStore {
+results : [ProviderResult]
+lastRefreshAt : Date?
+isRefreshing : Bool
+onWidgetDataChanged : () -> Void
+syncWithSettings() void
+refreshAll() async void
-apply(updates) void
-saveCache() void
-publishToWidget() void
}
class ProviderResult {
+id : ProviderID
+metadata : ProviderMetadata
+snapshot : QuotaSnapshot?
+error : QuotaError?
+isLoading : Bool
+lastSuccessAt : Date?
+isConfigured : Bool
}
QuotaStore --> ProviderResult : "管理"
```

图表来源
- [QuotaStore.swift:19-53](file://Sources/QuotaCore/QuotaStore.swift#L19-L53)
- [QuotaStore.swift:84-151](file://Sources/QuotaCore/QuotaStore.swift#L84-L151)
- [QuotaStore.swift:128-151](file://Sources/QuotaCore/QuotaStore.swift#L128-L151)

章节来源
- [QuotaStore.swift:19-53](file://Sources/QuotaCore/QuotaStore.swift#L19-L53)
- [QuotaStore.swift:84-151](file://Sources/QuotaCore/QuotaStore.swift#L84-L151)
- [QuotaStore.swift:128-151](file://Sources/QuotaCore/QuotaStore.swift#L128-L151)

### SharedStore：跨进程共享数据源
`SharedStore` 负责主应用与小组件之间的数据交换，核心职责包括：
- 解析共享目录路径（考虑沙盒与非沙盒差异）。
- 原子写入快照与启用来源列表。
- 合并新旧快照，保证顺序与一致性。
- 比较快照内容是否真正变化，避免不必要的小组件重载。

```mermaid
flowchart TD
Start(["写入快照"]) --> CheckURL["检查共享目录 URL"]
CheckURL --> |存在| Encode["编码为 JSON 数据"]
CheckURL --> |不存在| End(["结束"])
Encode --> AtomicWrite["原子写入文件"]
AtomicWrite --> End
```

图表来源
- [SharedStore.swift:110-136](file://Sources/QuotaCore/SharedStore.swift#L110-L136)
- [SharedStore.swift:143-180](file://Sources/QuotaCore/SharedStore.swift#L143-L180)

章节来源
- [SharedStore.swift:16-194](file://Sources/QuotaCore/SharedStore.swift#L16-L194)

### AppEnvironment：全局依赖容器与观察者桥接
`AppEnvironment` 作为全局依赖容器，持有 `AppSettings` 与 `QuotaStore`，并在初始化时：
- 订阅 `QuotaStore.onWidgetDataChanged`，触发 `WidgetCenter.shared.reloadAllTimelines()`。
- 启动时若无本地缓存，则异步触发一次刷新。
- 提供 `refresh()` 与 `providersDidChange()` 供视图调用。

```mermaid
sequenceDiagram
participant App as "ModelQuotaBarApp"
participant Env as "AppEnvironment"
participant Store as "QuotaStore"
participant Widget as "WidgetKit"
App->>Env : 创建 AppEnvironment
Env->>Store : 设置 onWidgetDataChanged
Env->>Widget : reloadAllTimelines()
Env->>Store : hasCachedData?
alt 无缓存
Env->>Store : refreshAll()
end
```

图表来源
- [AppEnvironment.swift:12-29](file://App/AppEnvironment.swift#L12-L29)
- [ModelQuotaBarApp.swift:21-37](file://App/ModelQuotaBarApp.swift#L21-L37)

章节来源
- [AppEnvironment.swift:5-42](file://App/AppEnvironment.swift#L5-L42)
- [ModelQuotaBarApp.swift:21-37](file://App/ModelQuotaBarApp.swift#L21-L37)

### DashboardView：观察者模式的 UI 表现
`DashboardView` 通过 `.environment(AppEnvironment.self)` 获取全局环境，并直接观察 `QuotaStore` 的属性变化：
- 当 `store.isRefreshing` 变化时，显示或隐藏进度指示器。
- 当 `store.results` 变化时，重新渲染 Provider 卡片。
- 当 `store.lastRefreshAt` 变化时，显示更新时间。

```mermaid
flowchart TD
Start(["视图渲染"]) --> ObserveStore["观察 QuotaStore 属性"]
ObserveStore --> IsRefreshing{"isRefreshing?"}
IsRefreshing --> |是| ShowProgress["显示进度指示器"]
IsRefreshing --> |否| HideProgress["隐藏进度指示器"]
ObserveStore --> ResultsChange{"results 变化?"}
ResultsChange --> |是| RenderCards["重新渲染 Provider 卡片"]
ResultsChange --> |否| SkipRender["跳过渲染"]
ObserveStore --> LastRefresh{"lastRefreshAt 变化?"}
LastRefresh --> |是| UpdateTime["更新时间戳"]
LastRefresh --> |否| SkipTime["不更新时间戳"]
```

图表来源
- [DashboardView.swift:29-60](file://App/Views/DashboardView.swift#L29-L60)

章节来源
- [DashboardView.swift:5-25](file://App/Views/DashboardView.swift#L5-L25)
- [DashboardView.swift:29-60](file://App/Views/DashboardView.swift#L29-L60)

### QuotaWidget：小组件的观察者模式
`QuotaWidget` 通过 `AppIntentTimelineProvider` 提供时间线条目，核心逻辑：
- 优先返回缓存快照，保证切换尺寸时秒回。
- 若需要刷新，则在后台异步抓取并合并快照。
- 若内容发生变化，调用 `WidgetReloader.reload()` 触发重绘。

```mermaid
sequenceDiagram
participant System as "系统"
participant Provider as "QuotaTimelineProvider"
participant Shared as "SharedStore"
participant Fetcher as "QuotaFetcher"
System->>Provider : timeline(for : )
Provider->>Shared : loadSnapshots()
alt 有缓存
Provider->>Provider : needsRefresh?
alt 需要刷新
Provider->>Fetcher : fetchWidgetSnapshots(ids : )
Fetcher-->>Provider : fresh snapshots
Provider->>Shared : saveMerging(fresh, keeping : )
Provider->>System : reload()
end
Provider-->>System : Timeline(cached)
else 无缓存
Provider->>Fetcher : fetchWidgetSnapshots(ids : )
Fetcher-->>Provider : fresh snapshots
Provider-->>System : Timeline(fresh)
end
```

图表来源
- [QuotaWidget.swift:86-126](file://Widget/QuotaWidget.swift#L86-L126)
- [QuotaWidget.swift:63-77](file://Widget/QuotaWidget.swift#L63-L77)

章节来源
- [QuotaWidget.swift:86-126](file://Widget/QuotaWidget.swift#L86-L126)
- [QuotaWidget.swift:63-77](file://Widget/QuotaWidget.swift#L63-L77)

## 依赖关系分析
- `DashboardView` 依赖 `AppEnvironment`，间接依赖 `QuotaStore` 与 `AppSettings`。
- `AppEnvironment` 依赖 `QuotaStore` 与 `AppSettings`，并桥接 `WidgetKit`。
- `QuotaStore` 依赖 `SharedStore` 进行跨进程数据同步。
- `QuotaWidget` 依赖 `SharedStore` 读取共享快照。

```mermaid
graph LR
DashboardView --> AppEnvironment
AppEnvironment --> QuotaStore
AppEnvironment --> AppSettings
QuotaStore --> SharedStore
QuotaWidget --> SharedStore
```

图表来源
- [DashboardView.swift:5-25](file://App/Views/DashboardView.swift#L5-L25)
- [AppEnvironment.swift:5-42](file://App/AppEnvironment.swift#L5-L42)
- [QuotaStore.swift:19-53](file://Sources/QuotaCore/QuotaStore.swift#L19-L53)
- [QuotaWidget.swift:86-126](file://Widget/QuotaWidget.swift#L86-L126)

章节来源
- [DashboardView.swift:5-25](file://App/Views/DashboardView.swift#L5-L25)
- [AppEnvironment.swift:5-42](file://App/AppEnvironment.swift#L5-L42)
- [QuotaStore.swift:19-53](file://Sources/QuotaCore/QuotaStore.swift#L19-L53)
- [QuotaWidget.swift:86-126](file://Widget/QuotaWidget.swift#L86-L126)

## 性能与优化
- 并发抓取：`QuotaStore.refreshAll()` 使用 `withTaskGroup` 并发抓取各 Provider，减少总等待时间。
- 原子写入：`SharedStore.save()` 使用 `.atomic` 选项，避免小组件读到半写文件。
- 内容比较：`SharedStore.snapshotsHaveSameContent()` 忽略 `updatedAt`，避免仅时间戳变化导致不必要的小组件重载。
- 缓存优先：小组件优先返回缓存快照，仅在必要时后台刷新，保证 UI 响应速度。
- 最小化数据传递：`WidgetSnapshot` 仅包含渲染所需字段，减少序列化开销。

章节来源
- [QuotaStore.swift:109-122](file://Sources/QuotaCore/QuotaStore.swift#L109-L122)
- [SharedStore.swift:110-136](file://Sources/QuotaCore/SharedStore.swift#L110-L136)
- [SharedStore.swift:182-192](file://Sources/QuotaCore/SharedStore.swift#L182-L192)
- [QuotaWidget.swift:94-125](file://Widget/QuotaWidget.swift#L94-L125)

## 故障排查
- 小组件一直显示空状态：
  - 检查 `SharedStore.isShared` 是否为真，确认共享目录可写。
  - 确认主应用已写入快照文件。
- 小组件未刷新：
  - 检查 `QuotaStore.onWidgetDataChanged` 是否被正确设置。
  - 确认 `WidgetCenter.shared.reloadAllTimelines()` 是否被调用。
- 数据不同步：
  - 检查 `SharedStore.mergeSnapshots()` 是否正确过滤 `keepIDs`。
  - 确认 `SharedStore.snapshotsHaveSameContent()` 的比较逻辑是否符合预期。

章节来源
- [DashboardView.swift:96-103](file://App/Views/DashboardView.swift#L96-L103)
- [AppEnvironment.swift:17-21](file://App/AppEnvironment.swift#L17-L21)
- [SharedStore.swift:143-180](file://Sources/QuotaCore/SharedStore.swift#L143-L180)

## 结论
ModelQuotaBar 通过 `@Observable` 与 `@MainActor` 实现了现代化的观察者模式，使 SwiftUI 视图能够自动响应数据变化。`SharedStore` 作为跨进程共享数据源，确保了主应用与小组件之间的数据一致性。在 MVVM 架构中，`QuotaStore` 扮演 ViewModel 角色，封装业务逻辑并暴露状态给视图层。通过并发抓取、原子写入、内容比较与缓存优先等优化策略，系统在性能与用户体验之间取得了良好平衡。

## 附录：最佳实践与常见陷阱
- 最佳实践
  - 使用 `@Observable` 暴露可变状态，避免手动通知机制。
  - 使用 `@MainActor` 确保 UI 相关代码在主线程执行。
  - 通过 `.environment()` 注入全局依赖，便于测试与解耦。
  - 使用原子写入与内容比较，避免不必要的 UI 重载。
- 常见陷阱
  - 误用 `@StateObject` 与 `@ObservedObject`：在现代 SwiftUI 中，推荐使用 `@Observable` 与 `@Environment`。
  - 忽略沙盒路径差异：主应用与小组件的路径解析逻辑必须区分。
  - 过度刷新：仅在内容真正变化时触发小组件重载。
  - 数据不一致：确保 `keepIDs` 过滤逻辑与启用列表一致。

章节来源
- [AppEnvironment.swift:5-42](file://App/AppEnvironment.swift#L5-L42)
- [SharedStore.swift:48-58](file://Sources/QuotaCore/SharedStore.swift#L48-L58)
- [QuotaStore.swift:182-212](file://Sources/QuotaCore/QuotaStore.swift#L182-L212)