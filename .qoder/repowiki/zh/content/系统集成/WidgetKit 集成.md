基于我对代码的分析，我现在了解了这个重要的架构变更。让我更新文档以反映从数组型来源选择到布尔参数（showQwen、showDeepSeek、showCursor、showQoder）的变更：

# WidgetKit 集成

<cite>
**本文引用的文件**   
- [QuotaWidget.swift](file://Widget/QuotaWidget.swift)
- [QuotaWidgetBundle.swift](file://Widget/QuotaWidgetBundle.swift)
- [SharedStore.swift](file://Sources/QuotaCore/SharedStore.swift)
- [QuotaStore.swift](file://Sources/QuotaCore/QuotaStore.swift)
- [WidgetSource.swift](file://Sources/QuotaCore/WidgetSource.swift)
- [QuotaFetcher.swift](file://Sources/QuotaCore/QuotaFetcher.swift)
- [QuotaBar.swift](file://App/Views/QuotaBar.swift)
</cite>

## 更新摘要
**已进行的变更**   
- 更新了 AppIntentConfiguration 配置方式，从数组型多选参数改为独立的布尔参数（showQwen、showDeepSeek、showCursor、showQoder）
- 解释了 macOS WidgetKit 解码问题的解决方案
- 更新了 SelectSourcesIntent 和 RefreshQuotaIntent 的实现细节
- 增强了配置意图的说明和故障排查指南

## 目录
1. [简介](#简介)
2. [项目结构](#项目结构)
3. [核心组件](#核心组件)
4. [架构总览](#架构总览)
5. [详细组件分析](#详细组件分析)
6. [依赖关系分析](#依赖关系分析)
7. [性能与刷新策略](#性能与刷新策略)
8. [故障排查指南](#故障排查指南)
9. [结论](#结论)

## 简介
本文面向 ModelQuotaBar 的 WidgetKit 集成，围绕 ModelQuotaBar 小组件的完整实现进行系统化说明。重点包括：
- QuotaTimelineProvider 的时间线提供器实现，以及 placeholder、snapshot、timeline 的职责分工。
- **更新的** AppIntentConfiguration 的配置方式，使用独立的布尔参数（showQwen、showDeepSeek、showCursor、showQoder）而非数组型多选，解决 macOS WidgetKit 解码问题，支持小尺寸（systemSmall）和中尺寸（systemMedium）两种布局。
- QuotaEntry 数据模型的设计，包括 allSnapshots、sources、isPlaceholder 字段及其渲染语义。
- 小组件生命周期管理：从冷启动到缓存更新、后台刷新与重载。
- 刷新策略：quotaRefreshPolicy 的约 15 分钟刷新机制，以及 needsRefresh 的时效判断。
- 不同尺寸的渲染逻辑：SmallWidgetView 与 MediumWidgetView 的差异。
- 小组件与主应用的数据同步机制：通过 SharedStore 在进程间共享快照和启用来源。

## 项目结构
WidgetKit 相关代码主要分布在两个位置：
- Widget 扩展入口与 UI：QuotaWidgetBundle、QuotaWidget、QuotaEntry、各视图。
- QuotaCore 公共库：SharedStore、WidgetSource、QuotaFetcher、QuotaStore 等跨进程/跨模块能力。

```mermaid
graph TB
subgraph "Widget 扩展"
WB["QuotaWidgetBundle<br/>注册小组件"]
QW["QuotaWidget<br/>配置 + 视图"]
QTP["QuotaTimelineProvider<br/>时间线提供器"]
QE["QuotaEntry<br/>时间线条目"]
SV["SmallWidgetView<br/>小尺寸渲染"]
MV["MediumWidgetView<br/>中尺寸渲染"]
RQI["RefreshQuotaIntent<br/>刷新按钮意图"]
end
subgraph "QuotaCore 公共库"
SS["SharedStore<br/>共享存储"]
WS["WidgetSource<br/>来源枚举/过滤"]
QF["QuotaFetcher<br/>抓取器"]
QS["QuotaStore<br/>主应用状态/发布"]
end
WB --> QW
QW --> QTP
QW --> QE
QW --> SV
QW --> MV
QW --> RQI
QTP --> SS
QTP --> WS
QTP --> QF
RQI --> QF
RQI --> SS
QS --> SS
```

**图表来源**
- [QuotaWidgetBundle.swift:4-9](file://Widget/QuotaWidgetBundle.swift#L4-L9)
- [QuotaWidget.swift:581-595](file://Widget/QuotaWidget.swift#L581-L595)
- [QuotaWidget.swift:86-126](file://Widget/QuotaWidget.swift#L86-L126)
- [QuotaWidget.swift:7-32](file://Widget/QuotaWidget.swift#L7-L32)
- [QuotaWidget.swift:185-234](file://Widget/QuotaWidget.swift#L185-L234)
- [QuotaWidget.swift:346-374](file://Widget/QuotaWidget.swift#L346-L374)
- [WidgetSource.swift:10-60](file://Sources/QuotaCore/WidgetSource.swift#L10-L60)
- [SharedStore.swift:16-194](file://Sources/QuotaCore/SharedStore.swift#L16-L194)
- [QuotaFetcher.swift:5-91](file://Sources/QuotaCore/QuotaFetcher.swift#L5-L91)
- [QuotaStore.swift:182-212](file://Sources/QuotaCore/QuotaStore.swift#L182-L212)

**章节来源**
- [QuotaWidgetBundle.swift:4-9](file://Widget/QuotaWidgetBundle.swift#L4-L9)
- [QuotaWidget.swift:581-595](file://Widget/QuotaWidget.swift#L581-L595)

## 核心组件
本节聚焦 WidgetKit 集成的关键类型与职责：
- QuotaEntry：时间线条目，承载全部快照、勾选来源、占位标记。
- QuotaTimelineProvider：时间线提供器，负责 placeholder、snapshot、timeline 的实现。
- QuotaWidget：小组件配置，绑定 SelectSourcesIntent 与 QuotaTimelineProvider。
- SmallWidgetView / MediumWidgetView：按尺寸渲染不同数量的来源。
- RefreshQuotaIntent：小组件右上角刷新按钮触发的 AppIntent。
- SharedStore：主应用与小组件之间的共享存储。
- WidgetSource：来源枚举、可用性与显示过滤。
- QuotaFetcher：小组件侧抓取额度快照。
- QuotaStore：主应用侧状态管理与向小组件容器发布快照。

**章节来源**
- [QuotaWidget.swift:7-32](file://Widget/QuotaWidget.swift#L7-L32)
- [QuotaWidget.swift:86-126](file://Widget/QuotaWidget.swift#L86-L126)
- [QuotaWidget.swift:581-595](file://Widget/QuotaWidget.swift#L581-L595)
- [QuotaWidget.swift:185-234](file://Widget/QuotaWidget.swift#L185-L234)
- [QuotaWidget.swift:346-374](file://Widget/QuotaWidget.swift#L346-L374)
- [WidgetSource.swift:10-60](file://Sources/QuotaCore/WidgetSource.swift#L10-L60)
- [SharedStore.swift:16-194](file://Sources/QuotaCore/SharedStore.swift#L16-L194)
- [QuotaFetcher.swift:5-91](file://Sources/QuotaCore/QuotaFetcher.swift#L5-L91)
- [QuotaStore.swift:182-212](file://Sources/QuotaCore/QuotaStore.swift#L182-L212)

## 架构总览
WidgetKit 集成采用"主应用写、小组件读"的进程间通信模式：
- 主应用通过 QuotaStore 抓取并合并快照，写入 SharedStore 的小组件沙盒容器。
- 小组件通过 QuotaTimelineProvider 读取 SharedStore 中的快照，渲染为 QuotaEntry。
- 用户可通过小组件右上角刷新按钮触发 RefreshQuotaIntent，在扩展进程内直接拉取最新数据。
- WidgetSource 统一控制来源可用性、显示数量与过滤逻辑。
- QuotaFetcher 在小组件侧复用同一套抓取逻辑，不依赖主应用运行。

```mermaid
sequenceDiagram
participant User as "用户"
participant Widget as "QuotaTimelineProvider"
participant Store as "SharedStore"
participant Fetcher as "QuotaFetcher"
participant System as "系统调度"
Note over System,Widget : 小组件冷启动或定时刷新
System->>Widget : timeline(for : )
Widget->>Store : loadSnapshots()
alt 有缓存
Widget->>Store : 判断是否需要刷新
alt 需要刷新
Widget->>Fetcher : fetchWidgetSnapshots(ids)
Fetcher-->>Widget : 新快照
Widget->>Store : saveMerging(fresh, keeping)
Widget->>System : reloadAllTimelines()
end
Widget-->>System : Timeline(entries, policy)
else 无缓存
Widget->>Fetcher : fetchWidgetSnapshots(ids)
Fetcher-->>Widget : 新快照
Widget->>Store : saveMerging(fresh, keeping)
Widget-->>System : Timeline(entries, policy)
end
```

**图表来源**
- [QuotaWidget.swift:94-125](file://Widget/QuotaWidget.swift#L94-L125)
- [SharedStore.swift:124-151](file://Sources/QuotaCore/SharedStore.swift#L124-L151)
- [QuotaFetcher.swift:61-91](file://Sources/QuotaCore/QuotaFetcher.swift#L61-L91)
- [WidgetSource.swift:172-190](file://Sources/QuotaCore/WidgetSource.swift#L172-L190)

## 详细组件分析

### QuotaEntry 数据模型
QuotaEntry 是时间线的最小展示单元，包含：
- date：条目时间戳。
- allSnapshots：全部来源的快照集合，供渲染层根据 sources 过滤。
- sources：用户在配置中勾选的来源列表。
- isPlaceholder：是否为组件库预览占位数据；占位时跳过「可用来源」过滤，直接展示示例数据。

selectedSnapshots 属性负责将 sources 与 allSnapshots 匹配，并按 WidgetSource.maxSourcesPerWidget 截断，确保小尺寸只显示一个、中尺寸最多显示两个。

```mermaid
classDiagram
class QuotaEntry {
+Date date
+[WidgetSnapshot] allSnapshots
+[WidgetSource] sources
+Bool isPlaceholder
+selectedSnapshots : [WidgetSnapshot]
}
class WidgetSnapshot {
+String id
+String vendor
+String? title
+String? planName
+String? primaryTitle
+Double? primaryRemainingRatio
+Date? primaryResetsAt
+Double? primaryTotalQuota
+String? primaryUnit
+Double? balanceRemaining
+String? balanceUnit
+[WidgetWindow] secondaryWindows
+Int? remainingDays
+Date updatedAt
+displayTitle : String
+isBalanceOnly : Bool
}
class WidgetSource {
<<enum>>
+maxSourcesPerWidget : Int
+displayName : String
+availableSources() : [WidgetSource]
+effectiveDisplaySources(sources, available) : [WidgetSource]
+displaySources(sources, available) : [WidgetSource]
+select(sources, from) : [WidgetSnapshot]
+needsRefresh(snapshots, sources, now, maxAge, available) : Bool
}
QuotaEntry --> WidgetSnapshot : "包含"
QuotaEntry --> WidgetSource : "使用"
```

**图表来源**
- [QuotaWidget.swift:7-32](file://Widget/QuotaWidget.swift#L7-L32)
- [SharedStore.swift:200-285](file://Sources/QuotaCore/SharedStore.swift#L200-L285)
- [WidgetSource.swift:79-190](file://Sources/QuotaCore/WidgetSource.swift#L79-L190)

**章节来源**
- [QuotaWidget.swift:7-32](file://Widget/QuotaWidget.swift#L7-L32)

### QuotaTimelineProvider 时间线提供器
QuotaTimelineProvider 实现 AppIntentTimelineProvider，承担以下职责：
- placeholder(in:)：返回组件库预览用的占位条目，便于设计器与组件库快速看到效果。
- snapshot(for:, in:)：返回即时快照；预览模式下返回占位，否则返回基于当前配置的缓存条目。
- timeline(for:, in:)：核心流程：
  - 优先读取 SharedStore.loadSnapshots()。
  - 若存在缓存且未过期，则立即返回 Timeline，并在后台按需刷新。
  - 若无缓存（冷启动），则同步等待一轮抓取，再返回 Timeline。
  - 设置 quotaRefreshPolicy() 作为下次刷新时间点。

placeholder、snapshot、timeline 三者共同保证：
- 组件库预览不阻塞网络。
- 切换尺寸时能秒回缓存。
- 冷启动时能尽快拿到真实数据。

```mermaid
flowchart TD
Start(["进入 timeline"]) --> LoadCache["读取 SharedStore.loadSnapshots()"]
LoadCache --> HasCache{"是否有缓存?"}
HasCache --> |否| ColdStart["调用 refreshSelectedSources() 抓取"]
ColdStart --> BuildCold["构建 Timeline(entries=[QuotaEntry], policy=quotaRefreshPolicy())"]
BuildCold --> End(["返回 Timeline"])
HasCache --> |是| CheckNeed["WidgetSource.needsRefresh(...)"]
CheckNeed --> NeedRefresh{"需要刷新?"}
NeedRefresh --> |是| BackgroundTask["后台 Task 执行 refreshSelectedSources()"]
BackgroundTask --> Compare["比较新旧内容是否变化"]
Compare --> Changed{"内容变化?"}
Changed --> |是| Reload["WidgetReloader.reload()"]
Changed --> |否| ReturnCached["返回缓存 Timeline"]
NeedRefresh --> |否| ReturnCached
ReturnCached --> End
```

**图表来源**
- [QuotaWidget.swift:94-125](file://Widget/QuotaWidget.swift#L94-L125)
- [WidgetSource.swift:172-190](file://Sources/QuotaCore/WidgetSource.swift#L172-L190)

**章节来源**
- [QuotaWidget.swift:86-126](file://Widget/QuotaWidget.swift#L86-L126)

### AppIntentConfiguration 配置方式
**更新** QuotaWidget 使用 AppIntentConfiguration 绑定 SelectSourcesIntent 与 QuotaTimelineProvider，并声明支持 systemSmall 与 systemMedium 两种尺寸。SelectSourcesIntent 现在使用四个独立的布尔参数（showQwen、showDeepSeek、showCursor、showQoder）来表示通义千问、DeepSeek、Cursor、Qoder CN 的勾选状态，最终转换为 sources: [WidgetSource]。

关键点：
- **重要变更**：多选参数不使用数组型 AppEnum，而是拆成独立 Bool 参数，避免 macOS 宿主解码异常导致静默回退默认值。macOS 的 WidgetKit 宿主会把多选结果存成带显示信息的选项字典（value/title/symbol/...），扩展侧解码这个数组时失败，静默回落到声明里的默认值——用户勾了两个来源却看到默认的三个。
- 配置项不随尺寸变化；渲染层根据 family 决定显示数量：小尺寸取第一个，中尺寸并列显示全部勾选（最多两个）。

```mermaid
sequenceDiagram
participant User as "用户"
participant Config as "SelectSourcesIntent"
participant Widget as "QuotaWidget(AppIntentConfiguration)"
participant Provider as "QuotaTimelineProvider"
User->>Config : 勾选/取消来源 (showQwen/showDeepSeek/showCursor/showQoder)
Config-->>Widget : 保存 sources
Widget->>Provider : timeline(for : configuration)
Provider-->>Widget : Timeline(QuotaEntry)
Widget-->>User : 渲染 Small/Medium 视图
```

**图表来源**
- [WidgetSource.swift:204-236](file://Sources/QuotaCore/WidgetSource.swift#L204-L236)
- [QuotaWidget.swift:581-595](file://Widget/QuotaWidget.swift#L581-L595)

**章节来源**
- [WidgetSource.swift:204-236](file://Sources/QuotaCore/WidgetSource.swift#L204-L236)
- [QuotaWidget.swift:581-595](file://Widget/QuotaWidget.swift#L581-L595)

### 小组件生命周期管理
小组件的生命周期涵盖以下阶段：
- 冷启动：timeline 发现无缓存，调用 refreshSelectedSources 抓取并写入 SharedStore，然后返回 Timeline。
- 热路径：已有缓存时立即返回，避免阻塞渲染；如需刷新则在后台 Task 中执行。
- 后台刷新：refreshSelectedSources 只抓取当前勾选的来源，并通过 SharedStore.saveMerging 合并结果；若内容变化则触发 WidgetReloader.reload()。
- 定时刷新：quotaRefreshPolicy 设置为 Date().addingTimeInterval(15 * 60)，由系统决定是否实际刷新。

```mermaid
stateDiagram-v2
[*] --> 冷启动
冷启动 --> 首次抓取 : "无缓存"
首次抓取 --> 已缓存 : "写入 SharedStore"
已缓存 --> 渲染缓存 : "立即返回 Timeline"
渲染缓存 --> 后台刷新 : "needsRefresh=true"
后台刷新 --> 内容变化 : "saveMerging 后对比"
内容变化 --> 重载小组件 : "WidgetReloader.reload()"
后台刷新 --> 无需刷新 : "内容未变"
渲染缓存 --> 定时刷新 : "quotaRefreshPolicy"
```

**图表来源**
- [QuotaWidget.swift:94-125](file://Widget/QuotaWidget.swift#L94-L125)
- [QuotaWidget.swift:71-83](file://Widget/QuotaWidget.swift#L71-L83)
- [WidgetSource.swift:172-190](file://Sources/QuotaCore/WidgetSource.swift#L172-L190)

**章节来源**
- [QuotaWidget.swift:71-83](file://Widget/QuotaWidget.swift#L71-L83)
- [QuotaWidget.swift:94-125](file://Widget/QuotaWidget.swift#L94-L125)

### 刷新策略
- quotaRefreshPolicy：返回 .after(Date().addingTimeInterval(15 * 60))，即约 15 分钟后请求系统再次刷新。
- needsRefresh：综合判断：
  - 有效来源为空时不刷新。
  - 若勾选来源缺失快照，则刷新。
  - 若选中快照中最旧更新时间超过阈值（默认 14 分钟），则刷新。
- 刷新范围：仅刷新当前勾选的来源，避免无关供应商的网络开销。

```mermaid
flowchart TD
A["needsRefresh(snapshots, sources, available)"] --> B{"有效来源是否为空?"}
B --> |是| C["返回 false"]
B --> |否| D{"是否存在缺失来源?"}
D --> |是| E["返回 true"]
D --> |否| F["计算最旧更新时间"]
F --> G{"是否超过最大年龄?"}
G --> |是| H["返回 true"]
G --> |否| I["返回 false"]
```

**图表来源**
- [WidgetSource.swift:172-190](file://Sources/QuotaCore/WidgetSource.swift#L172-L190)

**章节来源**
- [QuotaWidget.swift:79-83](file://Widget/QuotaWidget.swift#L79-L83)
- [WidgetSource.swift:172-190](file://Sources/QuotaCore/WidgetSource.swift#L172-L190)

### 不同尺寸的渲染逻辑
- SmallWidgetView：
  - 仅展示 selectedSnapshots 的第一个来源。
  - 用量型来源显示百分比、进度条、副窗口摘要、底部 Credits/余额块与更新时间。
  - 纯余额型来源放大余额数字，底部显示更新时间。
- MediumWidgetView：
  - 单来源时铺满整张卡片，数字更大。
  - 多来源时左右分栏，每栏独立 SourceColumn，宽度由 GeometryReader 计算，并预留刷新按钮空间。
  - 每个 SourceColumn 区分用量型与纯余额型，分别渲染标题、百分比/余额、进度条、副窗口、Credits/余额块与更新时间。

```mermaid
flowchart TD
Entry["QuotaEntry.selectedSnapshots"] --> Family{"family == .systemMedium ?"}
Family --> |是| Multi{"snapshots.count > 1 ?"}
Family --> |否| Single["SmallWidgetView(snapshot.first)"]
Multi --> |是| Columns["HStack 多栏 SourceColumn"]
Multi --> |否| Full["Single SourceColumn 铺满"]
Columns --> Render["渲染多个来源"]
Full --> Render
```

**图表来源**
- [QuotaWidget.swift:131-159](file://Widget/QuotaWidget.swift#L131-L159)
- [QuotaWidget.swift:185-234](file://Widget/QuotaWidget.swift#L185-L234)
- [QuotaWidget.swift:346-374](file://Widget/QuotaWidget.swift#L346-L374)

**章节来源**
- [QuotaWidget.swift:131-159](file://Widget/QuotaWidget.swift#L131-L159)
- [QuotaWidget.swift:185-234](file://Widget/QuotaWidget.swift#L185-L234)
- [QuotaWidget.swift:346-374](file://Widget/QuotaWidget.swift#L346-L374)

### 小组件与主应用的数据同步机制
SharedStore 是主应用与小组件之间的共享存储桥接：
- 共享目录解析：
  - 小组件进程（有沙盒）：applicationSupportDirectory 已经落在小组件容器内，直接使用。
  - 主应用进程（无沙盒）：需拼出小组件容器的路径写入。
- 快照读写：
  - 主应用通过 QuotaStore.publishToWidget 生成 WidgetSnapshot 并写入 SharedStore。
  - 小组件通过 SharedStore.loadSnapshots 读取快照用于渲染。
- 启用来源镜像：
  - 主应用将启用的 ProviderID 列表写入 enabled-sources.json。
  - 小组件据此判断哪些来源可用，并与凭据完整性结合得到 availableSources。

```mermaid
graph LR
MainApp["主应用<br/>QuotaStore"] --> |写入| Shared["SharedStore<br/>quota-snapshot.json / enabled-sources.json"]
WidgetExt["小组件扩展<br/>QuotaTimelineProvider"] --> |读取| Shared
Shared --> WidgetExt
```

**图表来源**
- [SharedStore.swift:16-59](file://Sources/QuotaCore/SharedStore.swift#L16-L59)
- [SharedStore.swift:80-136](file://Sources/QuotaCore/SharedStore.swift#L80-L136)
- [QuotaStore.swift:182-212](file://Sources/QuotaCore/QuotaStore.swift#L182-L212)

**章节来源**
- [SharedStore.swift:16-59](file://Sources/QuotaCore/SharedStore.swift#L16-L59)
- [SharedStore.swift:80-136](file://Sources/QuotaCore/SharedStore.swift#L80-L136)
- [QuotaStore.swift:182-212](file://Sources/QuotaCore/QuotaStore.swift#L182-L212)

## 依赖关系分析
WidgetKit 集成涉及的依赖关系如下：
- QuotaWidgetBundle 注册 QuotaWidget。
- QuotaWidget 使用 AppIntentConfiguration 绑定 SelectSourcesIntent 与 QuotaTimelineProvider。
- QuotaTimelineProvider 依赖 SharedStore、WidgetSource、QuotaFetcher。
- RefreshQuotaIntent 依赖 QuotaFetcher 与 SharedStore，并触发 WidgetReloader.reload()。
- QuotaStore 在主应用侧负责状态管理与向 SharedStore 发布快照。

```mermaid
graph TB
WB["QuotaWidgetBundle"] --> QW["QuotaWidget"]
QW --> QTP["QuotaTimelineProvider"]
QW --> RQI["RefreshQuotaIntent"]
QTP --> SS["SharedStore"]
QTP --> WS["WidgetSource"]
QTP --> QF["QuotaFetcher"]
RQI --> QF
RQI --> SS
QS["QuotaStore"] --> SS
```

**图表来源**
- [QuotaWidgetBundle.swift:4-9](file://Widget/QuotaWidgetBundle.swift#L4-L9)
- [QuotaWidget.swift:581-595](file://Widget/QuotaWidget.swift#L581-L595)
- [QuotaWidget.swift:86-126](file://Widget/QuotaWidget.swift#L86-L126)
- [WidgetSource.swift:10-60](file://Sources/QuotaCore/WidgetSource.swift#L10-L60)
- [QuotaFetcher.swift:5-91](file://Sources/QuotaCore/QuotaFetcher.swift#L5-L91)
- [QuotaStore.swift:182-212](file://Sources/QuotaCore/QuotaStore.swift#L182-L212)

**章节来源**
- [QuotaWidgetBundle.swift:4-9](file://Widget/QuotaWidgetBundle.swift#L4-L9)
- [QuotaWidget.swift:581-595](file://Widget/QuotaWidget.swift#L581-L595)
- [WidgetSource.swift:10-60](file://Sources/QuotaCore/WidgetSource.swift#L10-L60)
- [QuotaFetcher.swift:5-91](file://Sources/QuotaCore/QuotaFetcher.swift#L5-L91)
- [QuotaStore.swift:182-212](file://Sources/QuotaCore/QuotaStore.swift#L182-L212)

## 性能与刷新策略
- 冷启动优化：无缓存时才同步等待一轮抓取，避免不必要的延迟。
- 热路径优化：有缓存时立即返回，网络刷新放在后台 Task，不阻塞渲染。
- 刷新范围控制：仅刷新当前勾选的来源，减少无效网络请求。
- 定时刷新策略：quotaRefreshPolicy 设置为约 15 分钟后刷新，具体节奏由系统决定。
- 内容去重：SharedStore.snapshotsHaveSameContent 忽略 updatedAt，避免仅时间戳变化导致频繁重载。
- 主应用侧缓存：QuotaStore 维护本地快照缓存，启动时先出界面，再按需补拉。

**章节来源**
- [QuotaWidget.swift:94-125](file://Widget/QuotaWidget.swift#L94-L125)
- [QuotaWidget.swift:79-83](file://Widget/QuotaWidget.swift#L79-L83)
- [SharedStore.swift:182-194](file://Sources/QuotaCore/SharedStore.swift#L182-L194)
- [QuotaStore.swift:21-53](file://Sources/QuotaCore/QuotaStore.swift#L21-L53)

## 故障排查指南
常见问题与定位要点：
- 小组件一直显示「还没取到额度」：
  - 检查 SharedStore.containerURL 是否正确解析到小组件容器路径。
  - 确认主应用是否成功写入 quota-snapshot.json 与 enabled-sources.json。
  - 验证小组件扩展是否具有沙盒权限。
- **新增** 勾选来源不生效或显示异常：
  - 检查 SelectSourcesIntent 的布尔参数（showQwen、showDeepSeek、showCursor、showQoder）是否正确传递。
  - 确认 macOS WidgetKit 宿主没有将多选参数解码失败回退到默认值。
  - 验证 WidgetSource.availableSources 与 effectiveDisplaySources 过滤逻辑。
- 刷新按钮无效：
  - 检查 RefreshQuotaIntent.perform 是否成功调用 QuotaFetcher.fetchWidgetSnapshots 与 WidgetReloader.reload。
- 数据不同步：
  - 核对 QuotaStore.publishToWidget 是否生成正确的 WidgetSnapshot 并写入 SharedStore。
  - 确认 SharedStore.mergeSnapshots 与 snapshotsHaveSameContent 的逻辑是否符合预期。

**章节来源**
- [SharedStore.swift:16-59](file://Sources/QuotaCore/SharedStore.swift#L16-L59)
- [WidgetSource.swift:105-148](file://Sources/QuotaCore/WidgetSource.swift#L105-L148)
- [WidgetSource.swift:51-60](file://Sources/QuotaCore/WidgetSource.swift#L51-L60)
- [QuotaStore.swift:182-212](file://Sources/QuotaCore/QuotaStore.swift#L182-L212)

## 结论
ModelQuotaBar 的 WidgetKit 集成通过 QuotaTimelineProvider、QuotaEntry、AppIntentConfiguration 与 SharedStore 的组合，实现了跨进程的数据同步与多尺寸渲染。其核心优势在于：
- 清晰的职责分离：时间线提供器专注数据获取与刷新策略，视图专注尺寸适配。
- 高效的缓存机制：冷启动与热路径兼顾，后台刷新不阻塞渲染。
- **改进的配置方式**：通过独立的布尔参数（showQwen、showDeepSeek、showCursor、showQoder）实现多选来源，兼容 macOS 宿主的解码行为，避免了数组型 AppEnum 参数的解码问题。
- 稳健的进程间通信：SharedStore 明确约定共享目录与原子写入，避免数据损坏。

该方案在保证用户体验的同时，也便于扩展新的来源与尺寸布局。