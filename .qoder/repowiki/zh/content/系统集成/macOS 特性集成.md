# macOS 特性集成

<cite>
**本文引用的文件**   
- [App/ModelQuotaBarApp.swift](file://App/ModelQuotaBarApp.swift)
- [App/AppEnvironment.swift](file://App/AppEnvironment.swift)
- [App/Views/DashboardView.swift](file://App/Views/DashboardView.swift)
- [App/Views/InitialFocusSuppressor.swift](file://App/Views/InitialFocusSuppressor.swift)
- [App/Views/WebLoginSheet.swift](file://App/Views/WebLoginSheet.swift)
- [App/Info.plist](file://App/Info.plist)
- [Sources/QuotaCore/WidgetSource.swift](file://Sources/QuotaCore/WidgetSource.swift)
- [Sources/QuotaCore/SharedStore.swift](file://Sources/QuotaCore/SharedStore.swift)
- [Sources/QuotaCore/QuotaStore.swift](file://Sources/QuotaCore/QuotaStore.swift)
</cite>

## 目录
1. [简介](#简介)
2. [项目结构](#项目结构)
3. [核心组件](#核心组件)
4. [架构总览](#架构总览)
5. [详细组件分析](#详细组件分析)
6. [依赖关系分析](#依赖关系分析)
7. [性能与体验优化](#性能与体验优化)
8. [故障排查指南](#故障排查指南)
9. [结论](#结论)
10. [附录：与其他 macOS 应用集成的可能性](#附录与其他-macos-应用集成的可能性)

## 简介
本文件聚焦 ModelQuotaBar 在 macOS 上的平台特性集成，说明如何通过系统能力提升用户体验。重点包括：
- 主窗口生命周期、登录项清理与关闭行为
- 桌面小组件（WidgetKit）的数据共享与刷新机制
- 键盘焦点控制与 Web 登录流程
- 多来源额度数据的缓存、合并与发布策略
- 深色模式与主题适配的视觉基础
- 多显示器环境下的窗口行为
- 与 Spotlight 等系统能力的扩展思路

需要特别说明的是：当前仓库未实现菜单栏状态栏图标、通知中心提醒、Dock 图标状态管理或全局快捷键；这些内容在本节以“现状”和“扩展建议”形式给出。

## 项目结构
本项目采用 SwiftUI + AppKit 混合开发，核心数据逻辑位于 QuotaCore，UI 层位于 App，小组件相关逻辑位于 Widget 与 QuotaCore 中的 WidgetSource。

```mermaid
graph TB
subgraph "应用"
A["ModelQuotaBarApp<br/>应用入口与生命周期"]
B["DashboardView<br/>主界面"]
C["AppEnvironment<br/>全局环境与刷新调度"]
D["InitialFocusSuppressor<br/>焦点抑制"]
E["WebLoginSheet<br/>Web 登录弹窗"]
F["Info.plist<br/>应用元信息"]
end
subgraph "核心库"
G["QuotaStore<br/>额度查询与缓存"]
H["SharedStore<br/>主应用与小组件共享存储"]
I["WidgetSource<br/>小组件来源与意图"]
end
A --> B
B --> C
C --> G
G --> H
H --> I
B --> D
B --> E
F -.-> A
```

图表来源
- [App/ModelQuotaBarApp.swift:1-37](file://App/ModelQuotaBarApp.swift#L1-L37)
- [App/Views/DashboardView.swift:1-112](file://App/Views/DashboardView.swift#L1-L112)
- [App/AppEnvironment.swift:1-43](file://App/AppEnvironment.swift#L1-L43)
- [App/Views/InitialFocusSuppressor.swift:1-39](file://App/Views/InitialFocusSuppressor.swift#L1-L39)
- [App/Views/WebLoginSheet.swift:33-100](file://App/Views/WebLoginSheet.swift#L33-L100)
- [App/Info.plist:1-34](file://App/Info.plist#L1-L34)
- [Sources/QuotaCore/QuotaStore.swift:1-253](file://Sources/QuotaCore/QuotaStore.swift#L1-L253)
- [Sources/QuotaCore/SharedStore.swift:1-353](file://Sources/QuotaCore/SharedStore.swift#L1-L353)
- [Sources/QuotaCore/WidgetSource.swift:1-238](file://Sources/QuotaCore/WidgetSource.swift#L1-L238)

章节来源
- [App/ModelQuotaBarApp.swift:1-37](file://App/ModelQuotaBarApp.swift#L1-L37)
- [App/Info.plist:1-34](file://App/Info.plist#L1-L34)

## 核心组件
- 应用入口与生命周期
  - AppDelegate 负责启动时清理旧版登录项残留，并设置“关闭最后一个窗口即退出”的行为。
  - @main 定义 WindowGroup 主窗口，默认尺寸与命令组配置。
- 全局环境与刷新
  - AppEnvironment 持有 AppSettings 与 QuotaStore，并在初始化时注册小组件刷新回调、必要时触发首次补拉。
- 主界面
  - DashboardView 展示额度概览、来源配置与小组件使用说明，支持手动刷新。
- 焦点抑制
  - InitialFocusSuppressor 通过 AppKit 阻止窗口打开时自动聚焦输入框，避免误覆盖凭据。
- Web 登录
  - WebLoginSheet 使用 WKWebView 加载厂商控制台页面，轮询 Cookie 完成登录态捕获。
- 额度数据与缓存
  - QuotaStore 负责并发抓取各 Provider 的额度快照，维护本地缓存与小组件共享数据。
  - SharedStore 提供主应用与小组件之间的共享目录读写，保证原子写入与内容一致性比较。
- 小组件与意图
  - WidgetSource 定义小组件可显示来源、选择意图与刷新意图，限制最多两个来源显示，并提供可用性过滤与时效判断。

章节来源
- [App/ModelQuotaBarApp.swift:6-37](file://App/ModelQuotaBarApp.swift#L6-L37)
- [App/AppEnvironment.swift:5-43](file://App/AppEnvironment.swift#L5-L43)
- [App/Views/DashboardView.swift:1-112](file://App/Views/DashboardView.swift#L1-L112)
- [App/Views/InitialFocusSuppressor.swift:1-39](file://App/Views/InitialFocusSuppressor.swift#L1-L39)
- [App/Views/WebLoginSheet.swift:33-100](file://App/Views/WebLoginSheet.swift#L33-L100)
- [Sources/QuotaCore/QuotaStore.swift:19-213](file://Sources/QuotaCore/QuotaStore.swift#L19-L213)
- [Sources/QuotaCore/SharedStore.swift:16-194](file://Sources/QuotaCore/SharedStore.swift#L16-L194)
- [Sources/QuotaCore/WidgetSource.swift:5-238](file://Sources/QuotaCore/WidgetSource.swift#L5-L238)

## 架构总览
下图展示了从用户操作到数据落盘与小组件刷新的完整链路。

```mermaid
sequenceDiagram
participant User as "用户"
participant App as "ModelQuotaBarApp"
participant Env as "AppEnvironment"
participant Store as "QuotaStore"
participant Core as "QuotaFetcher/Provider"
participant Shared as "SharedStore"
participant Widget as "WidgetKit"
User->>App : 启动应用
App->>Env : 初始化环境
Env->>Store : 构造并加载缓存
Env->>Widget : 启动时重载时间线
User->>App : 点击「刷新」
App->>Env : refresh()
Env->>Store : refreshAll()
Store->>Core : 并发抓取各来源快照
Core-->>Store : 返回快照/错误
Store->>Store : 合并结果、写本地缓存
Store->>Shared : 生成小组件快照并保存
Store->>Env : onWidgetDataChanged()
Env->>Widget : reloadAllTimelines()
Widget-->>User : 桌面小组件更新
```

图表来源
- [App/ModelQuotaBarApp.swift:21-37](file://App/ModelQuotaBarApp.swift#L21-L37)
- [App/AppEnvironment.swift:12-43](file://App/AppEnvironment.swift#L12-L43)
- [Sources/QuotaCore/QuotaStore.swift:84-213](file://Sources/QuotaCore/QuotaStore.swift#L84-L213)
- [Sources/QuotaCore/SharedStore.swift:110-194](file://Sources/QuotaCore/SharedStore.swift#L110-L194)
- [Sources/QuotaCore/WidgetSource.swift:51-60](file://Sources/QuotaCore/WidgetSource.swift#L51-L60)

## 详细组件分析

### 应用生命周期与登录项清理
- 启动时检查并清理旧版 SMAppService 注册的登录项，避免系统设置中残留。
- 关闭最后一个窗口即退出应用，但小组件仍由系统调度独立刷新。

```mermaid
flowchart TD
Start(["应用启动"]) --> CheckSM["检查登录项状态"]
CheckSM --> |已启用| Unregister["注销旧登录项"]
CheckSM --> |未启用| Skip["跳过"]
Unregister --> Ready["进入主界面"]
Skip --> Ready
Ready --> CloseWindow{"关闭最后一个窗口？"}
CloseWindow --> |是| Exit["退出应用进程"]
CloseWindow --> |否| KeepRunning["保持运行"]
```

图表来源
- [App/ModelQuotaBarApp.swift:7-18](file://App/ModelQuotaBarApp.swift#L7-L18)

章节来源
- [App/ModelQuotaBarApp.swift:6-18](file://App/ModelQuotaBarApp.swift#L6-L18)

### 桌面小组件与共享存储
- 共享目录定位
  - SharedStore 根据进程是否处于沙盒容器内，动态解析小组件容器路径，确保主应用能写入、小组件能读取。
- 启用列表同步
  - AppSettings 将启用的来源 ID 同时写入 UserDefaults 与 SharedStore，供小组件与主界面一致决策。
- 快照合并与发布
  - QuotaStore 在抓取完成后，按“仍启用且凭据完整”的规则过滤，再与磁盘缓存合并，仅当内容变化时触发小组件重载。
- 小组件意图
  - SelectSourcesIntent 与 RefreshQuotaIntent 分别用于选择显示来源与主动刷新，限制最多两个来源显示，避免拥挤。

```mermaid
classDiagram
class SharedStore {
+containerURL : URL?
+isShared : Bool
+loadEnabledProviderIDs() [String]?
+saveEnabledProviderIDs(ids)
+save(snapshots)
+loadSnapshots() [WidgetSnapshot]
+saveMerging(fresh, keeping) [WidgetSnapshot]
}
class QuotaStore {
+results : [ProviderResult]
+refreshAll() async
+syncWithSettings()
-publishToWidget()
}
class WidgetSource {
+availableSources() [WidgetSource]
+displaySources(sources, available) [WidgetSource]
+needsRefresh(snapshots, sources, now, maxAge, available) Bool
}
SharedStore <.. QuotaStore : "写入/读取快照"
WidgetSource <.. QuotaStore : "决定显示来源"
```

图表来源
- [Sources/QuotaCore/SharedStore.swift:16-194](file://Sources/QuotaCore/SharedStore.swift#L16-L194)
- [Sources/QuotaCore/QuotaStore.swift:19-213](file://Sources/QuotaCore/QuotaStore.swift#L19-L213)
- [Sources/QuotaCore/WidgetSource.swift:71-191](file://Sources/QuotaCore/WidgetSource.swift#L71-L191)

章节来源
- [Sources/QuotaCore/SharedStore.swift:16-194](file://Sources/QuotaCore/SharedStore.swift#L16-L194)
- [Sources/QuotaCore/QuotaStore.swift:153-213](file://Sources/QuotaCore/QuotaStore.swift#L153-L213)
- [Sources/QuotaCore/WidgetSource.swift:71-191](file://Sources/QuotaCore/WidgetSource.swift#L71-L191)

### 刷新流程与缓存策略
- 启动策略
  - 若存在本地缓存则直接出界面，无缓存才补拉一次，避免空屏。
- 刷新流程
  - 并发抓取所有已启用来源，保留上次成功时间，失败不丢旧数据。
- 小组件发布
  - 只保留仍启用且凭据完整的来源；停用或清空凭据的来源从缓存移除；内容变化才触发 WidgetCenter 重载。

```mermaid
flowchart TD
S(["开始刷新"]) --> Sync["对齐启用列表与缓存"]
Sync --> Empty{"是否有可用来源？"}
Empty --> |否| PublishEmpty["发布空快照并保存缓存"]
Empty --> |是| Fetch["并发抓取各来源"]
Fetch --> Apply["合并结果并更新时间戳"]
Apply --> SaveCache["写本地完整缓存"]
SaveCache --> Publish["生成小组件快照并保存"]
Publish --> Changed{"内容是否变化？"}
Changed --> |是| Reload["触发小组件重载"]
Changed --> |否| End(["结束"])
Reload --> End
PublishEmpty --> End
```

图表来源
- [App/AppEnvironment.swift:22-29](file://App/AppEnvironment.swift#L22-L29)
- [Sources/QuotaCore/QuotaStore.swift:84-151](file://Sources/QuotaCore/QuotaStore.swift#L84-L151)
- [Sources/QuotaCore/QuotaStore.swift:182-213](file://Sources/QuotaCore/QuotaStore.swift#L182-L213)

章节来源
- [App/AppEnvironment.swift:12-43](file://App/AppEnvironment.swift#L12-L43)
- [Sources/QuotaCore/QuotaStore.swift:84-213](file://Sources/QuotaCore/QuotaStore.swift#L84-L213)

### 键盘焦点与 Web 登录
- 焦点抑制
  - 通过 NSViewRepresentable 包装 SuppressorView，在视图进入窗口后清除 initialFirstResponder，并在主线程异步确认首个响应者是否为文本输入，若是则交还窗口本身，避免误选输入框。
- Web 登录
  - 使用 WKWebView 加载厂商控制台页面，持久化网站数据存储以保持登录态；Coordinator 监听导航与 Cookie 变化，轮询捕获会话 Cookie，结合业务页跳转状态进行校验。

```mermaid
sequenceDiagram
participant View as "DashboardView"
participant Focus as "InitialFocusSuppressor"
participant Sheet as "WebLoginSheet"
participant WebView as "WKWebView"
participant Coord as "Coordinator"
View->>Focus : 注入背景抑制器
Focus->>Focus : viewDidMoveToWindow()
Focus->>Focus : 清 initialFirstResponder
Focus->>Focus : 异步检查 firstResponder
View->>Sheet : 打开登录弹窗
Sheet->>WebView : 加载控制台 URL
WebView->>Coord : 设置导航代理与 Cookie 观察
Coord->>Coord : 轮询 Cookie 并校验业务页
Coord-->>Sheet : 捕获成功回调
```

图表来源
- [App/Views/InitialFocusSuppressor.swift:15-39](file://App/Views/InitialFocusSuppressor.swift#L15-L39)
- [App/Views/WebLoginSheet.swift:54-100](file://App/Views/WebLoginSheet.swift#L54-L100)

章节来源
- [App/Views/InitialFocusSuppressor.swift:1-39](file://App/Views/InitialFocusSuppressor.swift#L1-L39)
- [App/Views/WebLoginSheet.swift:33-100](file://App/Views/WebLoginSheet.swift#L33-L100)

### 深色模式与主题适配
- 颜色与前景色
  - 进度条与文案大量使用 SwiftUI 语义色（如 .quaternary、.tertiary、.secondary），天然跟随系统浅色/深色主题。
- 额度可视化
  - 剩余比例越低，颜色越醒目，符合直觉；百分比文案与进度条方向保持一致，避免视觉矛盾。
- 卡片与背景
  - 使用圆角与半透明背景增强层次，适配不同主题对比度。

章节来源
- [App/Views/QuotaBar.swift:1-67](file://App/Views/QuotaBar.swift#L1-L67)
- [App/Views/DashboardView.swift:1-112](file://App/Views/DashboardView.swift#L1-L112)

### 多显示器环境下的窗口管理
- 当前实现
  - 主窗口通过 SwiftUI WindowGroup 声明，未显式指定屏幕绑定或多窗口策略。
- 行为预期
  - macOS 会为每个显示器独立管理窗口位置；关闭窗口即退出应用，小组件不受影响。
- 建议
  - 如需固定主窗口于某显示器或支持多实例，可在 AppKit 层对 NSWindow 进行 screen 与 frame 管理；当前代码未包含该逻辑。

章节来源
- [App/ModelQuotaBarApp.swift:21-37](file://App/ModelQuotaBarApp.swift#L21-L37)

### 菜单栏、通知、Dock 与快捷键的现状与建议
- 菜单栏与状态栏图标
  - 当前未实现 NSStatusItem 或菜单栏菜单；如需集成，可在 AppDelegate 中创建状态栏图标并绑定弹出菜单与动作。
- 通知系统
  - 当前未使用 UNUserNotificationCenter；如需提醒额度变化或更新完成，可在 QuotaStore.publishToWidget 成功后发送本地通知。
- Dock 图标状态
  - 当前未自定义 Dock 图标状态；如需反映运行状态，可使用 NSApplication.dockTile 更新 badge 或图像。
- 键盘快捷键
  - 当前未注册全局快捷键；可通过 ServiceManagement 或 NSHotKey 实现快捷刷新或打开主窗口。

[本节为概念性建议，不直接分析具体源码文件]

## 依赖关系分析
- 模块耦合
  - App 层依赖 QuotaCore 的数据与共享存储；WidgetSource 作为桥梁连接主应用与小组件。
- 外部框架
  - 使用 WidgetKit 进行小组件渲染与时间线重载；使用 ServiceManagement 处理登录项；使用 AppKit/SwiftUI 构建 UI。
- 潜在循环依赖
  - QuotaCore 不直接 import WidgetKit，而是通过回调让 App 层触发 WidgetCenter 重载，避免核心依赖 UI 框架。

```mermaid
graph LR
App["App 层"] --> Core["QuotaCore"]
Core --> WidgetKit["WidgetKit"]
App --> AppKit["AppKit"]
App --> SwiftUI["SwiftUI"]
App --> ServiceManagement["ServiceManagement"]
```

图表来源
- [App/ModelQuotaBarApp.swift:1-3](file://App/ModelQuotaBarApp.swift#L1-L3)
- [App/AppEnvironment.swift:1-4](file://App/AppEnvironment.swift#L1-L4)
- [Sources/QuotaCore/QuotaStore.swift:1-3](file://Sources/QuotaCore/QuotaStore.swift#L1-L3)
- [Sources/QuotaCore/WidgetSource.swift:1-4](file://Sources/QuotaCore/WidgetSource.swift#L1-L4)

章节来源
- [App/ModelQuotaBarApp.swift:1-3](file://App/ModelQuotaBarApp.swift#L1-L3)
- [App/AppEnvironment.swift:1-4](file://App/AppEnvironment.swift#L1-L4)
- [Sources/QuotaCore/QuotaStore.swift:1-3](file://Sources/QuotaCore/QuotaStore.swift#L1-L3)
- [Sources/QuotaCore/WidgetSource.swift:1-4](file://Sources/QuotaCore/WidgetSource.swift#L1-L4)

## 性能与体验优化
- 启动速度
  - 优先展示本地缓存，仅在无缓存时发起网络请求，减少首屏等待。
- 并发抓取
  - 使用任务组并发获取多个来源，缩短整体刷新时间。
- 小组件刷新节流
  - 仅在快照内容变化时触发 WidgetCenter 重载，避免频繁重绘。
- 共享存储原子写入
  - 使用原子写入防止小组件读到半写文件，提高稳定性。
- 焦点控制
  - 抑制初始焦点，避免误输入凭据，提升交互安全性。

[本节为通用指导，不直接分析具体源码文件]

## 故障排查指南
- 小组件一直为空
  - 检查 SharedStore.isShared 是否为 true；确认主应用有权限写入小组件容器目录。
  - 确认已启用来源的凭据完整，否则不会被纳入可用来源。
- 小组件不刷新
  - 检查 onWidgetDataChanged 是否被调用；确认 WidgetCenter.reloadAllTimelines 是否执行。
- 登录失败或 Cookie 未捕获
  - 检查 WebLoginSheet 的 Coordinator 是否正确监听导航与 Cookie 变化；确认业务页跳转逻辑。
- 焦点异常
  - 确认 InitialFocusSuppressor 是否在窗口显示后被正确执行；检查 firstResponder 类型。

章节来源
- [Sources/QuotaCore/SharedStore.swift:74-78](file://Sources/QuotaCore/SharedStore.swift#L74-L78)
- [Sources/QuotaCore/QuotaStore.swift:182-213](file://Sources/QuotaCore/QuotaStore.swift#L182-L213)
- [App/Views/WebLoginSheet.swift:80-100](file://App/Views/WebLoginSheet.swift#L80-L100)
- [App/Views/InitialFocusSuppressor.swift:20-31](file://App/Views/InitialFocusSuppressor.swift#L20-L31)

## 结论
ModelQuotaBar 在 macOS 上通过小组件与共享存储实现了跨进程的数据同步，配合本地缓存与并发抓取提升了启动速度与刷新效率。焦点抑制与 Web 登录流程增强了交互安全与可用性。虽然当前未实现菜单栏、通知、Dock 状态与全局快捷键，但已有架构为后续扩展提供了清晰切入点。

[本节为总结性内容，不直接分析具体源码文件]

## 附录：与其他 macOS 应用集成的可能性
- Spotlight 搜索集成
  - 可通过 Intents 与 IntentConfiguration 暴露额度查询意图，让用户在 Spotlight 中直接搜索并查看额度摘要。
- 快捷指令（Shortcuts）
  - 暴露刷新额度、切换来源等动作，便于自动化工作流。
- 通知中心
  - 在额度低于阈值或更新完成时发送本地通知，提醒用户关注用量。
- 菜单栏与状态栏
  - 添加状态栏图标，显示最近一次更新时间与关键指标，点击弹出菜单执行刷新或打开主窗口。
- Dock 图标
  - 使用 badge 显示待办事项数量或告警提示，增强可见性。

[本节为概念性建议，不直接分析具体源码文件]