# 策略模式 - QuotaProvider协议

<cite>
**本文引用的文件**   
- [QuotaProvider.swift](file://Sources/QuotaCore/QuotaProvider.swift)
- [ProviderRegistry.swift](file://Sources/QuotaCore/ProviderRegistry.swift)
- [CursorProvider.swift](file://Sources/QuotaCore/Providers/Cursor/CursorProvider.swift)
- [DeepSeekProvider.swift](file://Sources/QuotaCore/Providers/DeepSeek/DeepSeekProvider.swift)
- [QoderProvider.swift](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift)
- [QwenTokenPlanProvider.swift](file://Sources/QuotaCore/Providers/QwenTokenPlan/QwenTokenPlanProvider.swift)
- [QuotaSnapshot.swift](file://Sources/QuotaCore/QuotaSnapshot.swift)
- [CursorTests.swift](file://Tests/QuotaCoreTests/CursorTests.swift)
- [DeepSeekTests.swift](file://Tests/QuotaCoreTests/DeepSeekTests.swift)
- [QoderTests.swift](file://Tests/QuotaCoreTests/QoderTests.swift)
</cite>

## 目录
1. [引言](#引言)
2. [项目结构](#项目结构)
3. [核心组件](#核心组件)
4. [架构总览](#架构总览)
5. [详细组件分析](#详细组件分析)
6. [依赖关系分析](#依赖关系分析)
7. [性能与健壮性](#性能与健壮性)
8. [新增厂商实现指南](#新增厂商实现指南)
9. [故障排查](#故障排查)
10. [结论](#结论)

## 引言
本文围绕 ModelQuotaBar 中的额度查询策略模式展开，重点解释 `QuotaProvider` 协议如何定义统一的额度查询接口，以及通义千问、DeepSeek、Cursor、Qoder 四个具体厂商如何实现该协议。文档将说明策略模式的职责分离、扩展机制、错误模型、数据模型和测试方式，并给出新增一个厂商的完整步骤与最佳实践。

## 项目结构
本项目采用“协议 + 多个具体 Provider”的策略模式组织额度来源：
- 协议层：`QuotaProvider` 定义统一能力；`ProviderDescriptor` 把类型能力包装为值类型，便于 UI 列表展示与调用。
- 实现层：每个厂商一个枚举实现 `QuotaProvider`，封装凭据、网络请求、响应解析与缓存策略。
- 注册层：`ProviderRegistry` 集中声明所有可用 Provider，新增厂商只需在此登记。
- 数据层：`QuotaSnapshot`、`QuotaWindow`、`CreditBalance` 等统一描述一次拉取结果。

```mermaid
graph TB
Registry["ProviderRegistry<br/>注册表"] --> Desc1["ProviderDescriptor<br/>Cursor"]
Registry --> Desc2["ProviderDescriptor<br/>DeepSeek"]
Registry --> Desc3["ProviderDescriptor<br/>Qoder"]
Registry --> Desc4["ProviderDescriptor<br/>通义千问 Token Plan"]
subgraph "策略实现"
Cursor["CursorProvider"]
DeepSeek["DeepSeekProvider"]
Qoder["QoderProvider"]
Qwen["QwenTokenPlanProvider"]
end
Protocol["QuotaProvider 协议"] --> Cursor
Protocol --> DeepSeek
Protocol --> Qoder
Protocol --> Qwen
Data["QuotaSnapshot / QuotaWindow / CreditBalance"]
Cursor --> Data
DeepSeek --> Data
Qoder --> Data
Qwen --> Data
```

**图表来源**
- [ProviderRegistry.swift:6-16](file://Sources/QuotaCore/ProviderRegistry.swift#L6-L16)
- [QuotaProvider.swift:214-260](file://Sources/QuotaCore/QuotaProvider.swift#L214-L260)
- [CursorProvider.swift:12-40](file://Sources/QuotaCore/Providers/Cursor/CursorProvider.swift#L12-L40)
- [DeepSeekProvider.swift:9-26](file://Sources/QuotaCore/Providers/DeepSeek/DeepSeekProvider.swift#L9-L26)
- [QoderProvider.swift:15-43](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift#L15-L43)
- [QwenTokenPlanProvider.swift:7-66](file://Sources/QuotaCore/Providers/QwenTokenPlan/QwenTokenPlanProvider.swift#L7-L66)
- [QuotaSnapshot.swift:3-115](file://Sources/QuotaCore/QuotaSnapshot.swift#L3-L115)

**章节来源**
- [ProviderRegistry.swift:1-17](file://Sources/QuotaCore/ProviderRegistry.swift#L1-L17)
- [QuotaProvider.swift:1-294](file://Sources/QuotaCore/QuotaProvider.swift#L1-L294)
- [QuotaSnapshot.swift:1-115](file://Sources/QuotaCore/QuotaSnapshot.swift#L1-L115)

## 核心组件
本节聚焦策略模式的核心抽象与数据契约。

### QuotaProvider 协议
- 提供静态元数据 `metadata`，用于 UI 展示、控制台链接、内嵌登录规格等。
- 提供凭据字段 `credentialFields`，UI 自动生成表单，无需改动界面代码。
- 提供 `fetchSnapshot(credential:)` 异步方法，返回统一快照。
- 通过协议扩展提供 `descriptor`，自动包装成 `ProviderDescriptor`，避免在 UI 中直接持有 existential metatype。

```mermaid
classDiagram
class QuotaProvider {
<<protocol>>
+static metadata : ProviderMetadata
+static credentialFields : [CredentialField]
+static fetchSnapshot(credential) async throws -> QuotaSnapshot
+static descriptor : ProviderDescriptor
}
class ProviderDescriptor {
+metadata : ProviderMetadata
+credentialFields : [CredentialField]
+id : ProviderID
+fetchSnapshot(credential) async throws -> QuotaSnapshot
}
class ProviderMetadata {
+id : ProviderID
+vendor : String
+plan : String
+summary : String
+consoleURL : URL?
+consoleHint : String?
+webLogin : WebLoginSpec?
}
class CredentialField {
+id : String
+title : String
+hint : String?
+kind : Kind
+isOptional : Bool
+defaultValue : String?
}
class ProviderID {
+rawValue : String
}
QuotaProvider --> ProviderDescriptor : "descriptor()"
ProviderDescriptor --> ProviderMetadata
ProviderMetadata --> ProviderID
ProviderDescriptor --> CredentialField
```

**图表来源**
- [QuotaProvider.swift:4-14](file://Sources/QuotaCore/QuotaProvider.swift#L4-L14)
- [QuotaProvider.swift:16-62](file://Sources/QuotaCore/QuotaProvider.swift#L16-L62)
- [QuotaProvider.swift:154-208](file://Sources/QuotaCore/QuotaProvider.swift#L154-L208)
- [QuotaProvider.swift:214-260](file://Sources/QuotaCore/QuotaProvider.swift#L214-L260)

### 数据模型
- `QuotaSnapshot`：一次额度拉取的完整结果，包含账户标签、套餐名、状态、用量窗口数组、余额、到期时间、更新时间等。
- `QuotaWindow`：一个带重置时间的额度窗口（如每周、每月），已用比例钳制在 0..1。
- `CreditBalance`：按量计费或附加资源包的余额，支持剩余、总量和单位。

```mermaid
classDiagram
class QuotaSnapshot {
+accountLabel : String?
+planName : String?
+status : String?
+isAvailable : Bool?
+windows : [QuotaWindow]
+balance : CreditBalance?
+expiresAt : Date?
+remainingDays : Int?
+updatedAt : Date
+primaryWindow : QuotaWindow?
}
class QuotaWindow {
+id : String
+title : String
+usedRatio : Double
+resetsAt : Date?
+totalQuota : Double?
+unit : String
+remainingRatio : Double
}
class CreditBalance {
+remaining : Double
+total : Double?
+unit : String
+used : Double?
}
QuotaSnapshot --> QuotaWindow : "包含"
QuotaSnapshot --> CreditBalance : "可选"
```

**图表来源**
- [QuotaSnapshot.swift:3-42](file://Sources/QuotaCore/QuotaSnapshot.swift#L3-L42)
- [QuotaSnapshot.swift:44-60](file://Sources/QuotaCore/QuotaSnapshot.swift#L44-L60)
- [QuotaSnapshot.swift:62-115](file://Sources/QuotaCore/QuotaSnapshot.swift#L62-L115)

**章节来源**
- [QuotaProvider.swift:214-260](file://Sources/QuotaCore/QuotaProvider.swift#L214-L260)
- [QuotaSnapshot.swift:1-115](file://Sources/QuotaCore/QuotaSnapshot.swift#L1-L115)

## 架构总览
策略模式在本项目中的职责划分如下：
- 协议层：`QuotaProvider` 定义统一能力，屏蔽不同厂商差异。
- 实现层：各厂商 Provider 负责凭据校验、网络请求、响应解析、错误映射与本地缓存。
- 注册层：`ProviderRegistry` 暴露所有 Provider 的描述符，供设置界面与刷新逻辑使用。
- 数据层：`QuotaSnapshot` 作为统一输出，UI 只消费该类型。

```mermaid
sequenceDiagram
participant UI as "设置界面/刷新逻辑"
participant Registry as "ProviderRegistry"
participant Descriptor as "ProviderDescriptor"
participant Provider as "具体 QuotaProvider"
participant Network as "HTTP/JSON"
participant Snapshot as "QuotaSnapshot"
UI->>Registry : 获取 all 描述符
Registry-->>UI : [ProviderDescriptor...]
UI->>Descriptor : fetchSnapshot(credential)
Descriptor->>Provider : fetchSnapshot(credential)
Provider->>Network : 凭据校验 + 发起请求
Network-->>Provider : JSON 响应
Provider->>Provider : 解析 + 容错 + 缓存
Provider-->>Descriptor : QuotaSnapshot
Descriptor-->>UI : QuotaSnapshot
```

**图表来源**
- [ProviderRegistry.swift:6-16](file://Sources/QuotaCore/ProviderRegistry.swift#L6-L16)
- [QuotaProvider.swift:230-260](file://Sources/QuotaCore/QuotaProvider.swift#L230-L260)
- [CursorProvider.swift:48-103](file://Sources/QuotaCore/Providers/Cursor/CursorProvider.swift#L48-L103)
- [DeepSeekProvider.swift:29-66](file://Sources/QuotaCore/Providers/DeepSeek/DeepSeekProvider.swift#L29-L66)
- [QoderProvider.swift:50-70](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift#L50-L70)
- [QwenTokenPlanProvider.swift:68-95](file://Sources/QuotaCore/Providers/QwenTokenPlan/QwenTokenPlanProvider.swift#L68-L95)

## 详细组件分析

### 通义千问 Token Plan 提供者
- 目标：查询百炼控制台个人版 Token Plan 的 5 小时/每周/每月额度与 Credits。
- 鉴权：控制台会话 Cookie，支持站点选择（中国站/国际站）。
- 并发：并行拉取 usage、subscription、quota-config、addon summary，usage 必须成功，其他可容错。
- 解析：从 usage 提取百分比窗口，从 quota-config 按 planCode 取总量，从 addon 取余额。

```mermaid
flowchart TD
Start(["fetchSnapshot"]) --> Validate["校验 Cookie 与站点"]
Validate --> Parallel["并行请求 usage / subscription / quota-config / addon"]
Parallel --> UsageOK{"usage 是否成功?"}
UsageOK --> |否| ThrowDecoding["抛出 decoding 错误"]
UsageOK --> |是| ParseWindows["解析 5h / weekly / monthly 窗口"]
ParseWindows --> Totals["按 planCode 取配额总量"]
Totals --> Balance["解析 addon 余额"]
Balance --> Build["构建 QuotaSnapshot"]
Build --> End(["返回"])
```

**图表来源**
- [QwenTokenPlanProvider.swift:68-95](file://Sources/QuotaCore/Providers/QwenTokenPlan/QwenTokenPlanProvider.swift#L68-L95)
- [QwenTokenPlanProvider.swift:109-182](file://Sources/QuotaCore/Providers/QwenTokenPlan/QwenTokenPlanProvider.swift#L109-L182)

**章节来源**
- [QwenTokenPlanProvider.swift:7-66](file://Sources/QuotaCore/Providers/QwenTokenPlan/QwenTokenPlanProvider.swift#L7-L66)
- [QwenTokenPlanProvider.swift:68-95](file://Sources/QuotaCore/Providers/QwenTokenPlan/QwenTokenPlanProvider.swift#L68-L95)
- [QwenTokenPlanProvider.swift:109-182](file://Sources/QuotaCore/Providers/QwenTokenPlan/QwenTokenPlanProvider.swift#L109-L182)

### DeepSeek 提供者
- 目标：查询开放平台账户充值余额。
- 鉴权：API Key（Bearer）。
- 行为：仅填充 `QuotaSnapshot.balance`，不产生时间窗口。
- 优先级：优先人民币币种，其次唯一币种。

```mermaid
flowchart TD
StartDS(["fetchSnapshot"]) --> CheckKey["校验 API Key"]
CheckKey --> Request["GET /user/balance"]
Request --> HTTPCheck{"HTTP 状态码"}
HTTPCheck --> |401/403| InvalidKey["invalidCredential"]
HTTPCheck --> |其他非2xx| NetworkErr["network 错误"]
HTTPCheck --> |2xx| Decode["解码 balance_infos"]
Decode --> SelectCurrency["优先 CNY，否则唯一币种"]
SelectCurrency --> BuildDS["构造余额快照"]
BuildDS --> EndDS(["返回"])
```

**图表来源**
- [DeepSeekProvider.swift:29-66](file://Sources/QuotaCore/Providers/DeepSeek/DeepSeekProvider.swift#L29-L66)
- [DeepSeekProvider.swift:70-94](file://Sources/QuotaCore/Providers/DeepSeek/DeepSeekProvider.swift#L70-L94)

**章节来源**
- [DeepSeekProvider.swift:9-26](file://Sources/QuotaCore/Providers/DeepSeek/DeepSeekProvider.swift#L9-L26)
- [DeepSeekProvider.swift:29-66](file://Sources/QuotaCore/Providers/DeepSeek/DeepSeekProvider.swift#L29-L66)
- [DeepSeekProvider.swift:70-94](file://Sources/QuotaCore/Providers/DeepSeek/DeepSeekProvider.swift#L70-L94)

### Cursor 提供者
- 目标：查询订阅用量与 Account balance（Credits）。
- 鉴权：会话 Cookie，支持内嵌网页登录。
- 并发：当前周期用量、套餐信息、赠送额度、Stripe 余额并行拉取，择优合并。
- 容错：新旧接口回退、空壳响应处理、周窗口与余额缓存。

```mermaid
sequenceDiagram
participant CP as "CursorProvider"
participant Summary as "/api/usage-summary"
participant Period as "GetCurrentPeriodUsage / dashboard 周期接口"
participant Grants as "grants / stripe"
participant Cache as "WeeklyCache / CreditsCache"
CP->>Summary : 读取 membership / individualUsage
CP->>Period : 并行拉取周期用量
CP->>Grants : 并行拉取赠送额度与 Stripe
Period-->>CP : 百分比 / 重置时间
Grants-->>CP : grants / customerBalance
CP->>CP : makeSnapshot()
CP->>Cache : WeeklyCache.apply()
CP->>Cache : CreditsCache.apply()
Cache-->>CP : 增强后的快照
CP-->>Caller : QuotaSnapshot
```

**图表来源**
- [CursorProvider.swift:48-103](file://Sources/QuotaCore/Providers/Cursor/CursorProvider.swift#L48-L103)
- [CursorProvider.swift:123-194](file://Sources/QuotaCore/Providers/Cursor/CursorProvider.swift#L123-L194)
- [CursorProvider.swift:340-421](file://Sources/QuotaCore/Providers/Cursor/CursorProvider.swift#L340-L421)
- [CursorProvider.swift:604-743](file://Sources/QuotaCore/Providers/Cursor/CursorProvider.swift#L604-L743)

**章节来源**
- [CursorProvider.swift:12-40](file://Sources/QuotaCore/Providers/Cursor/CursorProvider.swift#L12-L40)
- [CursorProvider.swift:48-103](file://Sources/QuotaCore/Providers/Cursor/CursorProvider.swift#L48-L103)
- [CursorProvider.swift:340-421](file://Sources/QuotaCore/Providers/Cursor/CursorProvider.swift#L340-L421)
- [CursorProvider.swift:604-743](file://Sources/QuotaCore/Providers/Cursor/CursorProvider.swift#L604-L743)

### Qoder CN 提供者
- 目标：查询订阅套餐 Credits 配额与附加资源包剩余。
- 鉴权：阿里云 SSO 下的业务域 Cookie。
- 并发：用户信息、套餐信息、Credits 详情并行拉取。
- 解析：月度配额窗口 + 附加包余额。

```mermaid
flowchart TD
StartQ(["fetchSnapshot"]) --> ValidateQ["校验 Cookie"]
ValidateQ --> ParallelQ["并行 GET /me /userplan /usages/big_model_credits"]
ParallelQ --> MergeQ["合并 user / plan / credits"]
MergeQ --> WindowsQ["解析 plan_quota 月度窗口"]
WindowsQ --> AddonQ["解析 resource_package_quota 余额"]
AddonQ --> BuildQ["构建 QuotaSnapshot"]
BuildQ --> EndQ(["返回"])
```

**图表来源**
- [QoderProvider.swift:50-70](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift#L50-L70)
- [QoderProvider.swift:145-205](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift#L145-L205)

**章节来源**
- [QoderProvider.swift:15-43](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift#L15-L43)
- [QoderProvider.swift:50-70](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift#L50-L70)
- [QoderProvider.swift:145-205](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift#L145-L205)

## 依赖关系分析
- 耦合度：Provider 之间相互独立，仅共享协议与数据模型，耦合低。
- 内聚性：每个 Provider 内聚了凭据处理、网络、解析、缓存，职责清晰。
- 外部依赖：HTTP 客户端、JSON 序列化、日期格式化、共享存储（Cursor 缓存）。
- 注册点：`ProviderRegistry.all` 是扩展入口，新增厂商无需修改 UI。

```mermaid
graph LR
QP["QuotaProvider 协议"] --> QW["QuotaWindow"]
QP --> QS["QuotaSnapshot"]
QP --> CB["CreditBalance"]
PR["ProviderRegistry"] --> PD["ProviderDescriptor"]
PD --> QP
CP["CursorProvider"] --> QS
DS["DeepSeekProvider"] --> QS
QO["QoderProvider"] --> QS
QW["QwenTokenPlanProvider"] --> QS
```

**图表来源**
- [QuotaProvider.swift:214-260](file://Sources/QuotaCore/QuotaProvider.swift#L214-L260)
- [ProviderRegistry.swift:6-16](file://Sources/QuotaCore/ProviderRegistry.swift#L6-L16)
- [QuotaSnapshot.swift:3-115](file://Sources/QuotaCore/QuotaSnapshot.swift#L3-L115)

**章节来源**
- [ProviderRegistry.swift:1-17](file://Sources/QuotaCore/ProviderRegistry.swift#L1-L17)
- [QuotaProvider.swift:214-260](file://Sources/QuotaCore/QuotaProvider.swift#L214-L260)
- [QuotaSnapshot.swift:1-115](file://Sources/QuotaCore/QuotaSnapshot.swift#L1-L115)

## 性能与健壮性
- 并发优化：多接口并行拉取，先到的有效数据优先返回，降低整体延迟。
- 容错策略：对空壳响应、缺失字段、旧接口进行回退；网络/鉴权错误映射到统一错误类型。
- 缓存机制：Cursor 的周窗口与余额缓存提升弱网与抖动场景下的稳定性。
- 错误模型：`QuotaError` 区分缺失凭据、会话过期、凭据无效、网络失败、解析失败、服务端错误，便于 UI 提示下一步操作。

**章节来源**
- [CursorProvider.swift:123-194](file://Sources/QuotaCore/Providers/Cursor/CursorProvider.swift#L123-L194)
- [CursorProvider.swift:604-743](file://Sources/QuotaCore/Providers/Cursor/CursorProvider.swift#L604-L743)
- [QuotaProvider.swift:263-294](file://Sources/QuotaCore/QuotaProvider.swift#L263-L294)

## 新增厂商实现指南
以下以“新增一个额度查询策略”为目标，给出完整步骤与最佳实践。

### 步骤一：新建 Provider 类型
- 在 `Sources/QuotaCore/Providers/<Vendor>/` 下创建 `<Vendor>Provider.swift`。
- 使用 `enum <Vendor>Provider: QuotaProvider` 实现协议。

参考路径
- [CursorProvider.swift:12-40](file://Sources/QuotaCore/Providers/Cursor/CursorProvider.swift#L12-L40)
- [DeepSeekProvider.swift:9-26](file://Sources/QuotaCore/Providers/DeepSeek/DeepSeekProvider.swift#L9-L26)
- [QoderProvider.swift:15-43](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift#L15-L43)
- [QwenTokenPlanProvider.swift:7-66](file://Sources/QuotaCore/Providers/QwenTokenPlan/QwenTokenPlanProvider.swift#L7-L66)

### 步骤二：声明静态元数据
- 填写 `metadata`：厂商名、套餐名、摘要、控制台链接、帮助文案、内嵌登录规格（可选）。
- 若控制台地址或登录域名随凭据变化，使用 `consoleURLResolver` 与 `webLoginResolver`。

参考路径
- [QwenTokenPlanProvider.swift:8-23](file://Sources/QuotaCore/Providers/QwenTokenPlan/QwenTokenPlanProvider.swift#L8-L23)
- [CursorProvider.swift:13-31](file://Sources/QuotaCore/Providers/Cursor/CursorProvider.swift#L13-L31)
- [QoderProvider.swift:16-34](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift#L16-L34)

### 步骤三：声明凭据字段
- 填写 `credentialFields`，包括键名、标题、提示、类型（文本/密钥/下拉）、是否必填、默认值。
- UI 会根据字段自动生成表单，无需额外 UI 代码。

参考路径
- [DeepSeekProvider.swift:19-26](file://Sources/QuotaCore/Providers/DeepSeek/DeepSeekProvider.swift#L19-L26)
- [QwenTokenPlanProvider.swift:50-66](file://Sources/QuotaCore/Providers/QwenTokenPlan/QwenTokenPlanProvider.swift#L50-L66)
- [CursorProvider.swift:33-40](file://Sources/QuotaCore/Providers/Cursor/CursorProvider.swift#L33-L40)

### 步骤四：实现 fetchSnapshot
- 校验凭据，缺失时抛出 `QuotaError.missingCredential`。
- 发起网络请求，捕获网络错误并映射为 `QuotaError.network`。
- 解析响应，缺失关键字段时抛出 `QuotaError.decoding`。
- 构造 `QuotaSnapshot`，按需填充 `windows` 与 `balance`。

参考路径
- [DeepSeekProvider.swift:29-66](file://Sources/QuotaCore/Providers/DeepSeek/DeepSeekProvider.swift#L29-L66)
- [QoderProvider.swift:50-70](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift#L50-L70)
- [QwenTokenPlanProvider.swift:68-95](file://Sources/QuotaCore/Providers/QwenTokenPlan/QwenTokenPlanProvider.swift#L68-L95)

### 步骤五：注册 Provider
- 在 `ProviderRegistry.all` 中加入 `<Vendor>Provider.descriptor`。
- 如需按 ID 查找，可使用 `ProviderRegistry.descriptor(for:)`。

参考路径
- [ProviderRegistry.swift:6-16](file://Sources/QuotaCore/ProviderRegistry.swift#L6-L16)

### 步骤六：编写测试
- 覆盖解析主路径、边界条件、错误分支。
- 验证凭据缺失在发请求前报错。
- 验证注册表能正确找到新 Provider。

参考路径
- [DeepSeekTests.swift:4-14](file://Tests/QuotaCoreTests/DeepSeekTests.swift#L4-L14)
- [QoderTests.swift:4-12](file://Tests/QuotaCoreTests/QoderTests.swift#L4-L12)
- [CursorTests.swift:9-38](file://Tests/QuotaCoreTests/CursorTests.swift#L9-L38)

### 最佳实践
- 尽量使用并发拉取多个接口，提高鲁棒性与速度。
- 对空壳响应做显式判断，避免误判为“余额为 0”。
- 对易抖动的指标（如 Credits）引入短期缓存，避免界面闪烁。
- 错误信息面向用户，明确下一步操作（重新登录、检查密钥、检查网络）。
- 保持 `QuotaSnapshot` 语义一致：窗口表示配额进度，余额表示充值或附加包。

## 故障排查
常见错误与定位建议：
- 缺少凭据：检查 `credentialFields` 与用户输入，确保必填字段已填。
- 会话过期：Cookie 失效时抛出 `sessionExpired`，引导重新登录。
- 凭据无效：API Key 被拒绝或权限不足，抛出 `invalidCredential`。
- 网络失败：超时或连接异常，抛出 `network`。
- 解析失败：响应格式不符，抛出 `decoding`，检查字段名与嵌套结构。
- 服务端错误：业务侧返回错误，抛出 `api`。

参考路径
- [QuotaProvider.swift:263-294](file://Sources/QuotaCore/QuotaProvider.swift#L263-L294)
- [DeepSeekProvider.swift:54-66](file://Sources/QuotaCore/Providers/DeepSeek/DeepSeekProvider.swift#L54-L66)
- [QoderProvider.swift:95-114](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift#L95-L114)
- [CursorProvider.swift:278-293](file://Sources/QuotaCore/Providers/Cursor/CursorProvider.swift#L278-L293)

**章节来源**
- [QuotaProvider.swift:263-294](file://Sources/QuotaCore/QuotaProvider.swift#L263-L294)
- [DeepSeekProvider.swift:54-66](file://Sources/QuotaCore/Providers/DeepSeek/DeepSeekProvider.swift#L54-L66)
- [QoderProvider.swift:95-114](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift#L95-L114)
- [CursorProvider.swift:278-293](file://Sources/QuotaCore/Providers/Cursor/CursorProvider.swift#L278-L293)

## 结论
通过 `QuotaProvider` 协议与 `ProviderDescriptor` 值类型包装，ModelQuotaBar 实现了高内聚、低耦合的策略模式：
- 解耦：UI 与刷新逻辑只依赖协议与数据模型，不关心具体厂商实现。
- 可扩展：新增厂商仅需实现协议并在注册表中登记，UI 自动适配。
- 可测试：每个 Provider 的解析与错误分支都有对应单测，保障质量。
- 健壮性：并发拉取、空壳处理、短期缓存与统一错误模型提升了用户体验。

新增厂商时遵循本文步骤与最佳实践，即可快速接入新的额度查询策略，并保持系统的一致性与可维护性。