# API 参考

<cite>
**本文引用的文件**   
- [QuotaProvider.swift](file://Sources/QuotaCore/QuotaProvider.swift)
- [QuotaSnapshot.swift](file://Sources/QuotaCore/QuotaSnapshot.swift)
- [WidgetSource.swift](file://Sources/QuotaCore/WidgetSource.swift)
- [ProviderRegistry.swift](file://Sources/QuotaCore/ProviderRegistry.swift)
- [QuotaFetcher.swift](file://Sources/QuotaCore/QuotaFetcher.swift)
- [SharedStore.swift](file://Sources/QuotaCore/SharedStore.swift)
- [QwenTokenPlanProvider.swift](file://Sources/QuotaCore/Providers/QwenTokenPlan/QwenTokenPlanProvider.swift)
- [DeepSeekProvider.swift](file://Sources/QuotaCore/Providers/DeepSeek/DeepSeekProvider.swift)
- [CursorProvider.swift](file://Sources/QuotaCore/Providers/Cursor/CursorProvider.swift)
- [QoderProvider.swift](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift)
- [QuotaBar.swift](file://App/Views/QuotaBar.swift)
- [README.md](file://README.md)
</cite>

## 目录
1. [简介](#简介)
2. [项目结构](#项目结构)
3. [核心组件](#核心组件)
4. [架构总览](#架构总览)
5. [详细组件分析](#详细组件分析)
6. [依赖关系分析](#依赖关系分析)
7. [性能与刷新特性](#性能与刷新特性)
8. [错误处理与异常](#错误处理与异常)
9. [版本兼容性与迁移指南](#版本兼容性与迁移指南)
10. [附录：快速示例与最佳实践](#附录快速示例与最佳实践)

## 简介
本 API 参考面向 ModelQuotaBar 的核心扩展点，重点说明以下能力：
- `QuotaProvider` 协议：新增额度来源的统一契约。
- `QuotaSnapshot` 数据模型：一次拉取到的完整额度快照。
- `WidgetSource` 枚举：小组件可显示来源的声明与过滤逻辑。
- `ProviderRegistry`：已支持 Provider 的注册表与查询接口。
- 相关辅助类型：`ProviderID`、`CredentialField`、`ProviderCredential`、`WebLoginSpec`、`ProviderMetadata`、`ProviderDescriptor`、`QuotaError`、`WidgetSnapshot` 等。
- 典型调用流程：从 Provider 拉取快照到小组件渲染的数据流。

该文档不直接粘贴实现代码，而是通过“章节来源”指向具体源码行号；如需查看实现细节，请跳转对应文件。

## 项目结构
ModelQuotaBar 采用“多厂商 Provider + 统一快照模型 + 小组件精简快照”的分层设计：
- `Sources/QuotaCore`：与界面无关的核心模块，包含协议、模型、抓取器、共享存储和 Provider 注册表。
- `App/Views`：主应用 UI，例如进度条 `QuotaBar`。
- `Widget`：小组件扩展，使用 `WidgetSource` 控制显示来源。
- `Tests/QuotaCoreTests`：单元测试。

```mermaid
graph TB
subgraph "核心模块 QuotaCore"
QP["QuotaProvider 协议"]
QS["QuotaSnapshot 模型"]
WS["WidgetSource 枚举"]
PR["ProviderRegistry 注册表"]
QF["QuotaFetcher 抓取器"]
SS["SharedStore 共享存储"]
end
subgraph "具体 Provider"
QW["QwenTokenPlanProvider"]
DS["DeepSeekProvider"]
CU["CursorProvider"]
QO["QoderProvider"]
end
subgraph "UI"
QB["QuotaBar 视图"]
WJ["小组件 WidgetKit"]
end
QW --> QP
DS --> QP
CU --> QP
QO --> QP
PR --> QP
QF --> PR
QF --> QP
QF --> QS
SS --> QS
WS --> SS
WS --> PR
QS --> SS
SS --> WJ
QS --> QB
```

**图表来源**
- [QuotaProvider.swift:214-224](file://Sources/QuotaCore/QuotaProvider.swift#L214-L224)
- [QuotaSnapshot.swift:62-115](file://Sources/QuotaCore/QuotaSnapshot.swift#L62-L115)
- [WidgetSource.swift:79-191](file://Sources/QuotaCore/WidgetSource.swift#L79-L191)
- [ProviderRegistry.swift:6-17](file://Sources/QuotaCore/ProviderRegistry.swift#L6-L17)
- [QuotaFetcher.swift:5-92](file://Sources/QuotaCore/QuotaFetcher.swift#L5-L92)
- [SharedStore.swift:16-194](file://Sources/QuotaCore/SharedStore.swift#L16-L194)

**章节来源**
- [README.md:228-239](file://README.md#L228-L239)

## 核心组件
本节聚焦 API 参考中最关键的公共类型与协议：

- `QuotaProvider`：所有额度来源必须实现的协议。
- `QuotaSnapshot`：一次拉取的完整额度快照。
- `WidgetSource`：小组件可显示的来源枚举。
- `ProviderRegistry`：Provider 注册表。
- 凭据与元数据：`ProviderID`、`CredentialField`、`ProviderCredential`、`WebLoginSpec`、`ProviderMetadata`、`ProviderDescriptor`。
- 错误类型：`QuotaError`。
- 小组件快照：`WidgetSnapshot`、`WidgetWindow`。

这些类型共同构成“新增一个厂商只需实现协议并注册”的扩展机制。

**章节来源**
- [QuotaProvider.swift:3-261](file://Sources/QuotaCore/QuotaProvider.swift#L3-L261)
- [QuotaSnapshot.swift:3-115](file://Sources/QuotaCore/QuotaSnapshot.swift#L3-L115)
- [WidgetSource.swift:79-238](file://Sources/QuotaCore/WidgetSource.swift#L79-L238)
- [ProviderRegistry.swift:6-17](file://Sources/QuotaCore/ProviderRegistry.swift#L6-L17)
- [SharedStore.swift:196-353](file://Sources/QuotaCore/SharedStore.swift#L196-L353)

## 架构总览
下图展示一次典型的额度刷新流程：小组件或主应用通过 `QuotaFetcher` 选择已启用且凭据完整的 Provider，调用其 `fetchSnapshot`，得到 `QuotaSnapshot`，再转换为小组件所需的 `WidgetSnapshot` 写入共享存储。

```mermaid
sequenceDiagram
participant Caller as "调用方<br/>主应用 / 小组件"
participant Fetcher as "QuotaFetcher"
participant Registry as "ProviderRegistry"
participant Provider as "QuotaProvider 实现"
participant Store as "SharedStore"
participant Widget as "小组件渲染"
Caller->>Fetcher : "fetchWidgetSnapshots(ids)"
Fetcher->>Registry : "获取 all Provider"
Registry-->>Fetcher : "[ProviderDescriptor]"
Fetcher->>Fetcher : "按启用列表 + 凭据完整性筛选"
Fetcher->>Provider : "fetchSnapshot(credential)"
Provider-->>Fetcher : "QuotaSnapshot"
Fetcher->>Fetcher : "转为 WidgetSnapshot"
Fetcher->>Store : "saveMerging(fresh, keeping)"
Store-->>Caller : "合并后的快照数组"
Caller->>Widget : "reload / 渲染"
```

**图表来源**
- [QuotaFetcher.swift:37-92](file://Sources/QuotaCore/QuotaFetcher.swift#L37-L92)
- [ProviderRegistry.swift:6-17](file://Sources/QuotaCore/ProviderRegistry.swift#L6-L17)
- [SharedStore.swift:138-194](file://Sources/QuotaCore/SharedStore.swift#L138-L194)

## 详细组件分析

### QuotaProvider 协议与相关类型

#### 协议定义
`QuotaProvider` 是所有额度来源的统一契约。新增厂商需要：
1. 实现静态 `metadata`。
2. 声明 `credentialFields`。
3. 实现 `fetchSnapshot(credential:) async throws -> QuotaSnapshot`。

```mermaid
classDiagram
class QuotaProvider {
<<protocol>>
+static metadata : ProviderMetadata
+static credentialFields : [CredentialField]
+static fetchSnapshot(credential) QuotaSnapshot
}
class ProviderMetadata {
+id : ProviderID
+vendor : String
+plan : String
+summary : String
+consoleURL : URL?
+consoleHint : String?
+webLogin : WebLoginSpec?
+displayName : String
+consoleURL(for) URL?
+webLogin(for) WebLoginSpec?
}
class CredentialField {
<<struct>>
+id : String
+title : String
+hint : String?
+kind : Kind
+isOptional : Bool
+defaultValue : String?
}
class ProviderCredential {
<<struct>>
+subscript(key) String?
+isComplete(for) Bool
+resolvingDefaults(for) ProviderCredential
+allValues : [String : String]
}
class WebLoginSpec {
<<struct>>
+url : URL
+postLoginURL : URL?
+cookieName : String
+targetFieldID : String
+hint : String
+validateCookie : (String) async -> Bool?
}
class ProviderDescriptor {
<<struct>>
+metadata : ProviderMetadata
+credentialFields : [CredentialField]
+id : ProviderID
+fetchSnapshot(credential) QuotaSnapshot
}
QuotaProvider --> ProviderMetadata : "使用"
QuotaProvider --> CredentialField : "声明表单字段"
QuotaProvider --> ProviderCredential : "接收凭据"
ProviderDescriptor --> ProviderMetadata : "包装"
ProviderDescriptor --> QuotaProvider : "封装 fetch"
```

**图表来源**
- [QuotaProvider.swift:154-261](file://Sources/QuotaCore/QuotaProvider.swift#L154-L261)

#### 关键方法说明

| 名称 | 所属类型 | 参数 | 返回值 | 行为说明 |
|---|---|---|---|---|
| `metadata` | `QuotaProvider`（静态） | 无 | `ProviderMetadata` | 描述厂商、套餐、控制台地址、网页登录规格等元信息。 |
| `credentialFields` | `QuotaProvider`（静态） | 无 | `[CredentialField]` | 设置界面自动生成表单所需字段，第一个通常作为主凭据。 |
| `fetchSnapshot(credential:)` | `QuotaProvider`（静态） | `credential: ProviderCredential` | `async throws -> QuotaSnapshot` | 拉取一次额度快照；失败时抛出 `QuotaError`。 |
| `descriptor` | `QuotaProvider`（静态扩展） | 无 | `ProviderDescriptor` | 由协议自动生成的值类型描述符，便于注册和比较。 |

**章节来源**
- [QuotaProvider.swift:214-261](file://Sources/QuotaCore/QuotaProvider.swift#L214-L261)

#### 凭据与表单字段

`CredentialField` 支持三种输入形态：
- 普通文本。
- 敏感输入（如 Cookie、API Key）。
- 下拉选择（带选项 id、标题、可选详情）。

`ProviderCredential` 提供：
- 按字段 id 取值，自动去除空白。
- 校验是否完整：必填字段有值或存在默认值即视为满足。
- 补全默认值：不会覆盖用户已有值。
- 持久化键值对：空串规范化为 nil。

**章节来源**
- [QuotaProvider.swift:16-109](file://Sources/QuotaCore/QuotaProvider.swift#L16-L109)

#### 网页登录规格

`WebLoginSpec` 用于“在 App 内嵌窗口登录并自动抓取 Cookie”的场景：
- `url`：引导用户登录的页面。
- `postLoginURL`：登录后跳转到业务域名的页面，某些站点会在这一步下发业务 Cookie。
- `cookieName`：要抓取的 Cookie 名。
- `targetFieldID`：抓到后写入哪个凭据字段。
- `hint`：提示语。
- `validateCookie`：可选校验器，避免把未登录但同名非空的 Cookie 误判为成功。

**章节来源**
- [QuotaProvider.swift:111-152](file://Sources/QuotaCore/QuotaProvider.swift#L111-L152)

#### 元数据与描述符

`ProviderMetadata` 是 Provider 的静态展示与配置元数据，包括：
- 厂商名、套餐名、一句话说明。
- 控制台地址及解析器。
- 控制台用量页提示。
- 网页登录规格及解析器。
- 当前凭据对应的控制台地址和网页登录规格。

`ProviderDescriptor` 是值类型的 Provider 描述，便于存放、比较和 SwiftUI 遍历。

**章节来源**
- [QuotaProvider.swift:154-208](file://Sources/QuotaCore/QuotaProvider.swift#L154-L208)
- [QuotaProvider.swift:226-261](file://Sources/QuotaCore/QuotaProvider.swift#L226-L261)

### QuotaSnapshot 数据模型

`QuotaSnapshot` 表示一次拉取得到的完整额度快照，适用于主应用卡片、缓存、以及转换为小组件快照。

| 字段 | 类型 | 含义 | 使用场景 |
|---|---|---|---|
| `accountLabel` | `String?` | 账户标识，如 UID 或邮箱 | 主界面展示账号归属。 |
| `planName` | `String?` | 套餐名称，如 Lite、Pro、Premium | 标题旁徽章、分组展示。 |
| `status` | `String?` | 套餐状态，如 VALID | 诊断与提示。 |
| `isAvailable` | `Bool?` | 账户是否可继续调用 | 余额型来源常用。 |
| `windows` | `[QuotaWindow]` | 额度窗口列表，按展示顺序排列 | 主窗口优先、其余窗口次要展示。 |
| `balance` | `CreditBalance?` | 附加额度包或充值余额 | DeepSeek 余额、千问 Credits 包、Cursor Credits。 |
| `expiresAt` | `Date?` | 套餐到期时间 | 到期提示。 |
| `remainingDays` | `Int?` | 套餐剩余天数 | 厂商直接给出时优先使用。 |
| `updatedAt` | `Date` | 本次数据抓取时间 | 小组件更新时间、缓存有效性判断。 |

`QuotaWindow` 表示一个有时间起止的额度窗口，例如每 5 小时、每周、每月：
- `id`：窗口标识，如 `5h`、`weekly`、`monthly`。
- `title`：展示标题。
- `usedRatio`：已用比例，钳制在 0...1。
- `resetsAt`：重置时间。
- `totalQuota`：总配额，厂商只返回百分比时为 nil。
- `unit`：计量单位，如 Credits、USD、次。
- `remainingRatio`：剩余比例，派生属性。

`CreditBalance` 表示账户余额：
- `remaining`：剩余金额或 Credits。
- `total`：总额，可选。
- `unit`：币种或单位。
- `used`：已用金额，可选。

**章节来源**
- [QuotaSnapshot.swift:3-115](file://Sources/QuotaCore/QuotaSnapshot.swift#L3-L115)

### WidgetSource 枚举

`WidgetSource` 是小组件可显示的来源枚举，目前内置通义千问、DeepSeek、Cursor、Qoder CN。它负责：
- 定义每个来源的 rawValue 与显示名。
- 计算可用来源：已启用且凭据完整。
- 截断最多显示两个来源。
- 根据勾选来源过滤快照。
- 判断是否需要刷新。

```mermaid
flowchart TD
Start(["开始"]) --> LoadEnabled["加载已启用来源"]
LoadEnabled --> LoadConfigured["加载凭据完整来源"]
LoadConfigured --> Available["计算可用来源"]
Available --> FilterSelected["按用户勾选过滤"]
FilterSelected --> Truncate["最多保留两个来源"]
Truncate --> SelectSnapshots["从快照中选出对应来源"]
SelectSnapshots --> End(["结束"])
```

**图表来源**
- [WidgetSource.swift:101-191](file://Sources/QuotaCore/WidgetSource.swift#L101-L191)

**章节来源**
- [WidgetSource.swift:79-238](file://Sources/QuotaCore/WidgetSource.swift#L79-L238)

### ProviderRegistry 管理接口

`ProviderRegistry` 是已支持的 Provider 注册表：
- `all`：所有已注册的 Provider 描述符。
- `descriptor(for:)`：按 `ProviderID` 查找描述符。

新增厂商时，只需在 `all` 中添加一行 `YourProvider.descriptor`，设置界面与刷新逻辑会自动带上它。

**章节来源**
- [ProviderRegistry.swift:6-17](file://Sources/QuotaCore/ProviderRegistry.swift#L6-L17)

### 具体 Provider 实现要点

#### 通义千问 Token Plan
- 凭据：控制台会话 Cookie 与站点选择。
- 网页登录：中国站与国际站分别对应不同登录域名。
- 数据源：百炼控制台网关内部接口。
- 输出：5 小时、每周、每月窗口，可能附带 Credits 余额。

**章节来源**
- [QwenTokenPlanProvider.swift:7-95](file://Sources/QuotaCore/Providers/QwenTokenPlan/QwenTokenPlanProvider.swift#L7-L95)
- [QwenTokenPlanProvider.swift:109-182](file://Sources/QuotaCore/Providers/QwenTokenPlan/QwenTokenPlanProvider.swift#L109-L182)

#### DeepSeek 余额
- 凭据：API Key。
- 数据源：官方公开余额接口。
- 输出：无时间窗口，只有 `CreditBalance`。

**章节来源**
- [DeepSeekProvider.swift:9-31](file://Sources/QuotaCore/Providers/DeepSeek/DeepSeekProvider.swift#L9-L31)
- [DeepSeekProvider.swift:68-94](file://Sources/QuotaCore/Providers/DeepSeek/DeepSeekProvider.swift#L68-L94)

#### Cursor 订阅用量
- 凭据：网页登录态 Cookie。
- 数据源：控制台内部接口与编辑器 RPC。
- 输出：当前周期用量窗口（周或月），Account balance 中的 Credits。
- 容错：周期接口不稳定时使用本地缓存兜底。

**章节来源**
- [CursorProvider.swift:12-40](file://Sources/QuotaCore/Providers/Cursor/CursorProvider.swift#L12-L40)
- [CursorProvider.swift:48-103](file://Sources/QuotaCore/Providers/Cursor/CursorProvider.swift#L48-L103)
- [CursorProvider.swift:604-743](file://Sources/QuotaCore/Providers/Cursor/CursorProvider.swift#L604-L743)

#### Qoder CN Credits 用量
- 凭据：阿里云 SSO 下 qoder.com.cn 的业务 Cookie。
- 数据源：用户信息、订阅套餐、Credits 配额。
- 输出：月度 Credits 配额与附加资源包余额。

**章节来源**
- [QoderProvider.swift:15-43](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift#L15-L43)
- [QoderProvider.swift:145-205](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift#L145-L205)

### QuotaBar 视图与展示逻辑
`QuotaBar` 是主应用中额度进度条的视图组件，填充的是剩余比例，颜色随剩余比例变化，越少越醒目。它与 `QuotaWindow` 配合，展示标题、剩余百分比、总量与重置时间。

**章节来源**
- [QuotaBar.swift:3-67](file://App/Views/QuotaBar.swift#L3-L67)

## 依赖关系分析

```mermaid
graph LR
QP["QuotaProvider"] --> QS["QuotaSnapshot"]
QP --> CE["CredentialField"]
QP --> PC["ProviderCredential"]
QP --> PM["ProviderMetadata"]
QP --> PD["ProviderDescriptor"]
PR["ProviderRegistry"] --> PD
QF["QuotaFetcher"] --> PR
QF --> QP
QF --> QS
SS["SharedStore"] --> QS
SS --> WSnap["WidgetSnapshot"]
WS["WidgetSource"] --> SS
WS --> PR
```

**图表来源**
- [QuotaProvider.swift:3-261](file://Sources/QuotaCore/QuotaProvider.swift#L3-L261)
- [ProviderRegistry.swift:6-17](file://Sources/QuotaCore/ProviderRegistry.swift#L6-L17)
- [QuotaFetcher.swift:5-92](file://Sources/QuotaCore/QuotaFetcher.swift#L5-L92)
- [SharedStore.swift:196-353](file://Sources/QuotaCore/SharedStore.swift#L196-L353)
- [WidgetSource.swift:79-238](file://Sources/QuotaCore/WidgetSource.swift#L79-L238)

**章节来源**
- [QuotaProvider.swift:3-261](file://Sources/QuotaCore/QuotaProvider.swift#L3-L261)
- [ProviderRegistry.swift:6-17](file://Sources/QuotaCore/ProviderRegistry.swift#L6-L17)
- [QuotaFetcher.swift:5-92](file://Sources/QuotaCore/QuotaFetcher.swift#L5-L92)
- [SharedStore.swift:16-353](file://Sources/QuotaCore/SharedStore.swift#L16-L353)
- [WidgetSource.swift:79-238](file://Sources/QuotaCore/WidgetSource.swift#L79-L238)

## 性能与刷新特性
- 小组件刷新由系统调度，约 15 分钟一次，实际节奏受使用频率影响。
- 小组件右上角刷新按钮通过交互式 Intent 触发，不计入系统刷新预算。
- 主应用打开时优先显示本地缓存，不自动请求；完全没缓存时首次补拉。
- 切换尺寸或编辑勾选时先秒出缓存，不阻塞网络。
- `WidgetSource.needsRefresh` 根据最新快照时间与最大年龄判断是否需要重新抓取。

**章节来源**
- [README.md:146-159](file://README.md#L146-L159)
- [WidgetSource.swift:169-191](file://Sources/QuotaCore/WidgetSource.swift#L169-L191)

## 错误处理与异常

### QuotaError 类型
`QuotaError` 面向最终用户，尽量说明下一步该做什么：

| 错误类型 | 含义 | 常见原因 | 建议操作 |
|---|---|---|---|
| `missingCredential(field)` | 必填凭据缺失 | 未在设置中填写 Cookie 或 API Key | 去设置中填写对应字段。 |
| `sessionExpired` | 会话失效 | Cookie 过期或登录态丢失 | 重新登录获取凭据。 |
| `invalidCredential(reason)` | 凭据无效 | API Key 被拒绝或权限不足 | 检查密钥是否正确复制。 |
| `network(reason)` | 网络失败 | DNS、超时、HTTP 非 2xx | 检查网络或服务端状态。 |
| `decoding(reason)` | 响应无法解析 | 服务端返回格式变化或缺少关键字段 | 等待厂商修复或更新适配。 |
| `api(message)` | 业务错误 | 服务端返回业务错误消息 | 查看服务端错误详情。 |

**章节来源**
- [QuotaProvider.swift:263-294](file://Sources/QuotaCore/QuotaProvider.swift#L263-L294)

### Provider 侧错误处理模式
各 Provider 在拉取数据时遵循统一模式：
1. 校验必填凭据，缺失则抛 `missingCredential`。
2. 发起网络请求，捕获底层错误并转为 `network`。
3. 检查 HTTP 状态码，401/403 通常转为 `sessionExpired` 或 `invalidCredential`。
4. 解析 JSON，失败转 `decoding`。
5. 业务字段缺失或非法时转 `decoding` 或 `api`。

**章节来源**
- [DeepSeekProvider.swift:38-66](file://Sources/QuotaCore/Providers/DeepSeek/DeepSeekProvider.swift#L38-L66)
- [CursorProvider.swift:48-103](file://Sources/QuotaCore/Providers/Cursor/CursorProvider.swift#L48-L103)
- [QoderProvider.swift:50-115](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift#L50-L115)

### QuotaFetcher 的错误收敛
`QuotaFetcher.fetch` 将 Provider 抛出的 `QuotaError` 原样返回，其他异常统一转为 `network`，调用方可据此提示用户。

**章节来源**
- [QuotaFetcher.swift:5-25](file://Sources/QuotaCore/QuotaFetcher.swift#L5-L25)

## 版本兼容性与迁移指南

### 新增厂商迁移步骤
1. 在 `Sources/QuotaCore/Providers/` 下新建目录并实现 `QuotaProvider`。
2. 在 `ProviderRegistry.all` 中添加 `YourProvider.descriptor`。
3. 如果支持网页登录，补充 `webLogin` 或 `webLoginResolver`。
4. 若要在小组件中单独列出来源，在 `WidgetSource` 添加 case。
5. 补充单元测试。

**章节来源**
- [README.md:177-205](file://README.md#L177-L205)
- [ProviderRegistry.swift:6-17](file://Sources/QuotaCore/ProviderRegistry.swift#L6-L17)
- [WidgetSource.swift:79-95](file://Sources/QuotaCore/WidgetSource.swift#L79-L95)

### 小组件 Bundle ID 变更
修改小组件 bundle ID 时，需要同步修改 `SharedStore.widgetBundleIdentifier`，否则共享目录路径不一致，小组件读不到主应用写入的快照。

**章节来源**
- [SharedStore.swift:16-20](file://Sources/QuotaCore/SharedStore.swift#L16-L20)
- [README.md:88-89](file://README.md#L88-L89)

### 旧版本兼容
- 小组件读取共享目录时，若启用列表不存在，退回仅凭凭据判断的旧逻辑。
- `WidgetSnapshot` 的 `title` 字段为空时，界面回退到 `vendor`。
- `WidgetSource.availableSources(enabled:configured:)` 允许传入 nil 的 enabled 集合，便于测试与旧版本兼容。

**章节来源**
- [SharedStore.swift:80-96](file://Sources/QuotaCore/SharedStore.swift#L80-L96)
- [SharedStore.swift:200-285](file://Sources/QuotaCore/SharedStore.swift#L200-L285)
- [WidgetSource.swift:113-125](file://Sources/QuotaCore/WidgetSource.swift#L113-L125)

## 附录：快速示例与最佳实践

### 新增一个 Provider 的最小实现
- 定义 `ProviderMetadata`：包含 id、vendor、plan、summary、consoleURL 等。
- 定义 `credentialFields`：至少一个必填字段，如 Cookie 或 API Key。
- 实现 `fetchSnapshot(credential:)`：校验凭据、发起请求、解析响应、构造 `QuotaSnapshot`。
- 在 `ProviderRegistry.all` 中注册。

参考路径：
- [QwenTokenPlanProvider.swift:7-95](file://Sources/QuotaCore/Providers/QwenTokenPlan/QwenTokenPlanProvider.swift#L7-L95)
- [DeepSeekProvider.swift:9-31](file://Sources/QuotaCore/Providers/DeepSeek/DeepSeekProvider.swift#L9-L31)
- [QoderProvider.swift:15-43](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift#L15-L43)

### 使用 QuotaFetcher 拉取快照
- 单 Provider：调用 `QuotaFetcher.fetch(provider)`，返回 `(QuotaSnapshot?, QuotaError?)`。
- 小组件批量：调用 `QuotaFetcher.fetchWidgetSnapshots(ids:)`，返回 `[WidgetSnapshot]`。

参考路径：
- [QuotaFetcher.swift:5-25](file://Sources/QuotaCore/QuotaFetcher.swift#L5-L25)
- [QuotaFetcher.swift:37-92](file://Sources/QuotaCore/QuotaFetcher.swift#L37-L92)

### 使用 SharedStore 读写小组件快照
- 写入：`SharedStore.save(snapshots)`。
- 合并写入：`SharedStore.saveMerging(fresh, keeping:)`。
- 读取：`SharedStore.loadSnapshots()`。

参考路径：
- [SharedStore.swift:110-151](file://Sources/QuotaCore/SharedStore.swift#L110-L151)
- [SharedStore.swift:124-136](file://Sources/QuotaCore/SharedStore.swift#L124-L136)

### 使用 WidgetSource 控制显示来源
- 获取可用来源：`WidgetSource.availableSources()`。
- 过滤勾选来源：`WidgetSource.displaySources(_:available:)`。
- 从快照中选择来源：`WidgetSource.select(_:from:)`。
- 判断是否需要刷新：`WidgetSource.needsRefresh(_:sources:maxAge:available:)`。

参考路径：
- [WidgetSource.swift:101-191](file://Sources/QuotaCore/WidgetSource.swift#L101-L191)

### 最佳实践
- Provider 应优先返回结构化数据，避免强依赖 UI 文案。
- 对不稳定接口使用缓存兜底，如 Cursor 的 WeeklyCache 与 CreditsCache。
- 错误信息面向用户，明确下一步操作。
- 小组件快照尽量精简，避免传递不必要字段。
- 新增厂商时同步补充测试，确保解析逻辑稳定。

**章节来源**
- [CursorProvider.swift:604-743](file://Sources/QuotaCore/Providers/Cursor/CursorProvider.swift#L604-L743)
- [QuotaProvider.swift:263-294](file://Sources/QuotaCore/QuotaProvider.swift#L263-L294)
- [SharedStore.swift:196-353](file://Sources/QuotaCore/SharedStore.swift#L196-L353)