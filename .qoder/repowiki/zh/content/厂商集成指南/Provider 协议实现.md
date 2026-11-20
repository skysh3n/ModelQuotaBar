# Provider 协议实现

<cite>
**本文引用的文件**   
- [QuotaProvider.swift](file://Sources/QuotaCore/QuotaProvider.swift)
- [ProviderRegistry.swift](file://Sources/QuotaCore/ProviderRegistry.swift)
- [CursorProvider.swift](file://Sources/QuotaCore/Providers/Cursor/CursorProvider.swift)
- [DeepSeekProvider.swift](file://Sources/QuotaCore/Providers/DeepSeek/DeepSeekProvider.swift)
- [QoderProvider.swift](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift)
- [QwenTokenPlanProvider.swift](file://Sources/QuotaCore/Providers/QwenTokenPlan/QwenTokenPlanProvider.swift)
- [QuotaSnapshot.swift](file://Sources/QuotaCore/QuotaSnapshot.swift)
- [CredentialStore.swift](file://Sources/QuotaCore/Support/CredentialStore.swift)
</cite>

## 目录
1. [引言](#引言)
2. [项目结构](#项目结构)
3. [核心组件](#核心组件)
4. [架构总览](#架构总览)
5. [详细组件分析](#详细组件分析)
6. [依赖关系分析](#依赖关系分析)
7. [性能与可靠性建议](#性能与可靠性建议)
8. [故障排查指南](#故障排查指南)
9. [结论](#结论)
10. [附录：从零实现一个 Provider 的步骤清单](#附录从零实现一个-provider-的步骤清单)

## 引言
本文面向需要新增额度来源的开发者，提供一份可操作的 Provider 协议实现指南。内容覆盖以下目标：
- 如何定义 ProviderID、配置 CredentialField、实现 fetchSnapshot。
- 如何理解并配置 ProviderMetadata 的各个字段（vendor、plan、summary、consoleURL 等）。
- 如何设计 credentialFields，包括 text、secret、picker 三种凭据类型的使用场景。
- 如何参考现有实现，从零开始实现一个新的 Provider，包含错误处理与异步数据获取的最佳实践。

## 项目结构
本项目采用按功能域组织的 Swift Package 结构。与 Provider 协议直接相关的代码集中在 QuotaCore 模块中：
- 协议与元数据结构位于 `Sources/QuotaCore/QuotaProvider.swift`。
- 具体厂商实现位于 `Sources/QuotaCore/Providers/<厂商>/` 下。
- 快照模型位于 `Sources/QuotaCore/QuotaSnapshot.swift`。
- 注册表位于 `Sources/QuotaCore/ProviderRegistry.swift`。
- 凭据持久化位于 `Sources/QuotaCore/Support/CredentialStore.swift`。

```mermaid
graph TB
subgraph "QuotaCore"
QP["QuotaProvider.swift<br/>协议、元数据、凭据字段"]
QS["QuotaSnapshot.swift<br/>额度窗口、余额、快照"]
PR["ProviderRegistry.swift<br/>已启用 Provider 列表"]
CS["CredentialStore.swift<br/>凭据存储"]
end
subgraph "Providers"
CUR["CursorProvider.swift"]
DS["DeepSeekProvider.swift"]
QOD["QoderProvider.swift"]
QWEN["QwenTokenPlanProvider.swift"]
end
CUR --> QP
DS --> QP
QOD --> QP
QWEN --> QP
CUR --> QS
DS --> QS
QOD --> QS
QWEN --> QS
PR --> CUR
PR --> DS
PR --> QOD
PR --> QWEN
CS --> QP
```

**图表来源**
- [QuotaProvider.swift:154-224](file://Sources/QuotaCore/QuotaProvider.swift#L154-L224)
- [QuotaSnapshot.swift:8-114](file://Sources/QuotaCore/QuotaSnapshot.swift#L8-L114)
- [ProviderRegistry.swift:6-16](file://Sources/QuotaCore/ProviderRegistry.swift#L6-L16)
- [CursorProvider.swift:12-40](file://Sources/QuotaCore/Providers/Cursor/CursorProvider.swift#L12-L40)
- [DeepSeekProvider.swift:9-26](file://Sources/QuotaCore/Providers/DeepSeek/DeepSeekProvider.swift#L9-L26)
- [QoderProvider.swift:15-43](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift#L15-L43)
- [QwenTokenPlanProvider.swift:7-66](file://Sources/QuotaCore/Providers/QwenTokenPlan/QwenTokenPlanProvider.swift#L7-L66)

**章节来源**
- [QuotaProvider.swift:154-224](file://Sources/QuotaCore/QuotaProvider.swift#L154-L224)
- [ProviderRegistry.swift:6-16](file://Sources/QuotaCore/ProviderRegistry.swift#L6-L16)

## 核心组件
本节聚焦 Provider 协议及其相关类型，解释它们在“新增一个额度来源”时的职责边界。

- ProviderID：Provider 的唯一标识，用于注册、查找和设置界面区分不同来源。
- CredentialField：描述设置界面需要展示的凭据字段，支持文本、密钥、下拉选择三类。
- ProviderCredential：用户填写的凭据值容器，提供完整性校验、默认值填充、序列化等能力。
- WebLoginSpec：内嵌网页登录规格，用于自动抓取 Cookie 或会话票据。
- ProviderMetadata：Provider 的静态展示与帮助信息，包括厂商名、套餐名、控制台链接、登录说明等。
- QuotaProvider：所有额度来源必须实现的协议，要求提供 metadata、credentialFields 和 fetchSnapshot。
- ProviderDescriptor：将任意 QuotaProvider 包装为值类型描述符，便于 UI 渲染与调用。
- QuotaError：面向用户的错误枚举，涵盖缺失凭据、会话过期、网络失败、解析失败、业务错误等。

```mermaid
classDiagram
class ProviderID {
+string rawValue
}
class CredentialField {
+string id
+string title
+string hint
+Kind kind
+bool isOptional
+string defaultValue
}
class CredentialField_Kind {
<<enumeration>>
text
secret
picker(options)
}
class ProviderCredential {
+isComplete(fields) bool
+resolvingDefaults(fields) ProviderCredential
+allValues map
}
class WebLoginSpec {
+url URL
+postLoginURL URL?
+cookieName string
+targetFieldID string
+hint string
+validateCookie(cookie) async bool
}
class ProviderMetadata {
+id ProviderID
+vendor string
+plan string
+summary string
+consoleURL URL?
+consoleHint string?
+webLogin WebLoginSpec?
+consoleURLResolver(credential) URL?
+webLoginResolver(credential) WebLoginSpec?
+displayName string
}
class QuotaProvider {
<<protocol>>
+metadata ProviderMetadata
+credentialFields [CredentialField]
+fetchSnapshot(credential) async QuotaSnapshot
}
class ProviderDescriptor {
+metadata ProviderMetadata
+credentialFields [CredentialField]
+fetchSnapshot(credential) async QuotaSnapshot
}
class QuotaError {
<<enumeration>>
missingCredential(field)
sessionExpired
invalidCredential(reason)
network(reason)
decoding(reason)
api(message)
}
ProviderMetadata --> ProviderID : "使用"
ProviderMetadata --> WebLoginSpec : "可选"
QuotaProvider --> ProviderMetadata : "声明"
QuotaProvider --> CredentialField : "声明"
ProviderDescriptor --> ProviderMetadata : "持有"
ProviderDescriptor --> QuotaProvider : "包装"
QuotaError <.. QuotaProvider : "抛出"
```

**图表来源**
- [QuotaProvider.swift:3-224](file://Sources/QuotaCore/QuotaProvider.swift#L3-L224)
- [QuotaProvider.swift:226-294](file://Sources/QuotaCore/QuotaProvider.swift#L226-L294)

**章节来源**
- [QuotaProvider.swift:3-224](file://Sources/QuotaCore/QuotaProvider.swift#L3-L224)
- [QuotaProvider.swift:226-294](file://Sources/QuotaCore/QuotaProvider.swift#L226-L294)

## 架构总览
新增一个 Provider 的典型流程如下：
1. 在 Providers 目录下新建厂商模块，实现 QuotaProvider。
2. 在 ProviderRegistry.all 中注册该 Provider。
3. 通过 ProviderDescriptor 暴露给设置界面与刷新逻辑。
4. 设置界面根据 credentialFields 自动生成表单；用户填写后由 CredentialStore 持久化。
5. 刷新时调用 fetchSnapshot，返回 QuotaSnapshot，UI 层负责展示。

```mermaid
sequenceDiagram
participant UI as "设置界面"
participant Reg as "ProviderRegistry"
participant Prov as "QuotaProvider 实现"
participant Store as "CredentialStore"
participant Net as "网络请求"
participant Snap as "QuotaSnapshot"
UI->>Reg : 列出所有 Provider
Reg-->>UI : 返回 ProviderDescriptor 列表
UI->>Prov : 读取 metadata 与 credentialFields
UI->>UI : 生成凭据表单
UI->>Store : 保存 ProviderCredential
UI->>Prov : 调用 fetchSnapshot(credential)
Prov->>Net : 发起鉴权请求
Net-->>Prov : 返回响应数据
Prov->>Prov : 解析为 QuotaSnapshot
Prov-->>UI : 返回快照
UI->>UI : 展示用量窗口与余额
```

**图表来源**
- [ProviderRegistry.swift:6-16](file://Sources/QuotaCore/ProviderRegistry.swift#L6-L16)
- [QuotaProvider.swift:214-224](file://Sources/QuotaCore/QuotaProvider.swift#L214-L224)
- [CredentialStore.swift:68-98](file://Sources/QuotaCore/Support/CredentialStore.swift#L68-L98)
- [CursorProvider.swift:48-103](file://Sources/QuotaCore/Providers/Cursor/CursorProvider.swift#L48-L103)

## 详细组件分析

### ProviderMetadata 字段含义与配置方法
ProviderMetadata 是 Provider 的静态元数据，用于列表展示、设置界面和帮助文案。关键字段如下：
- id：ProviderID，唯一标识。
- vendor：厂商名，例如 Cursor、DeepSeek、通义千问、Qoder CN。
- plan：套餐名，例如订阅用量、API 余额、Token Plan。
- summary：一句话说明这个 Provider 查询的是什么。
- consoleURL：控制台地址，设置界面的「打开」按钮指向它。
- consoleURLResolver：根据当前凭据动态解析控制台地址，适用于站点变化场景。
- consoleHint：控制台用量页的帮助文案，指导用户复制 Cookie 或密钥。
- webLogin：内嵌网页登录规格，用于自动抓取 Cookie。
- webLoginResolver：根据当前凭据动态解析登录规格。

示例参考：
- Cursor 使用 webLogin 引导用户在弹窗中登录，自动取回会话 Cookie。
- Qoder CN 使用 webLogin 并附带 validateCookie，确保抓到的 Cookie 确实有效。
- 通义千问 Token Plan 同时使用 consoleURLResolver 与 webLoginResolver，根据 region 切换控制台与登录域名。

**章节来源**
- [QuotaProvider.swift:154-208](file://Sources/QuotaCore/QuotaProvider.swift#L154-L208)
- [CursorProvider.swift:13-31](file://Sources/QuotaCore/Providers/Cursor/CursorProvider.swift#L13-L31)
- [QoderProvider.swift:16-34](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift#L16-L34)
- [QwenTokenPlanProvider.swift:8-23](file://Sources/QuotaCore/Providers/QwenTokenPlan/QwenTokenPlanProvider.swift#L8-L23)

### CredentialField 的定义方式与使用场景
CredentialField 描述设置界面的一项输入控件，支持三种 Kind：
- text：普通单行输入，适合非敏感字符串。
- secret：需要遮挡显示的敏感输入，适合 Cookie、API Key 等。
- picker：下拉选择，适合站点、区域等有限选项。

每个字段包含：
- id：存储键名，也是 ProviderCredential 字典的键。
- title：显示标题。
- hint：提示语，帮助用户正确填写。
- kind：字段类型。
- isOptional：是否可选。
- defaultValue：默认值，未填写时自动补全。

示例参考：
- DeepSeek 使用 secret 类型的 apiKey。
- Qoder CN 使用 secret 类型的 cookie。
- 通义千问 Token Plan 使用 secret 类型的 cookie 与 picker 类型的 region，并提供默认值。

**章节来源**
- [QuotaProvider.swift:16-62](file://Sources/QuotaCore/QuotaProvider.swift#L16-L62)
- [DeepSeekProvider.swift:19-26](file://Sources/QuotaCore/Providers/DeepSeek/DeepSeekProvider.swift#L19-L26)
- [QoderProvider.swift:36-43](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift#L36-L43)
- [QwenTokenPlanProvider.swift:50-66](file://Sources/QuotaCore/Providers/QwenTokenPlan/QwenTokenPlanProvider.swift#L50-L66)

### fetchSnapshot 方法与异步数据获取最佳实践
fetchSnapshot 是 Provider 的核心方法，负责根据凭据拉取一次额度快照。常见模式包括：
- 校验必填凭据，缺失时抛出 QuotaError.missingCredential。
- 构造网络请求，设置超时、鉴权头、User-Agent、Referer 等。
- 并行发起多个接口请求，优先使用最快返回且数据完整的响应。
- 对 HTTP 状态码进行判断，401/403 通常视为会话过期或凭据无效。
- 解析 JSON 响应，失败时抛出 QuotaError.decoding。
- 组装 QuotaSnapshot，包含 windows、balance、updatedAt 等。

示例参考：
- Cursor 并行调用 usage-summary、period usage、plan info、grants、stripe 等多个接口，并通过缓存兜底。
- Qoder CN 并行调用 me、userplan、big_model_credits，再合并结果。
- 通义千问 Token Plan 并行调用 usage、subscription、quota-config、addonSummary，并对可选接口单独容错。

```mermaid
flowchart TD
Start(["进入 fetchSnapshot"]) --> Validate["校验凭据"]
Validate --> Valid{"凭据完整?"}
Valid --> |否| ThrowMissing["抛出 missingCredential"]
Valid --> |是| BuildReq["构建网络请求"]
BuildReq --> Parallel["并行发起多个接口请求"]
Parallel --> AwaitAll["等待所有任务完成"]
AwaitAll --> Parse["解析 JSON 响应"]
Parse --> Success{"解析成功?"}
Success --> |否| ThrowDecoding["抛出 decoding"]
Success --> |是| Compose["组装 QuotaSnapshot"]
Compose --> Return(["返回快照"])
ThrowMissing --> End(["结束"])
ThrowDecoding --> End
Return --> End
```

**图表来源**
- [CursorProvider.swift:48-103](file://Sources/QuotaCore/Providers/Cursor/CursorProvider.swift#L48-L103)
- [QoderProvider.swift:50-70](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift#L50-L70)
- [QwenTokenPlanProvider.swift:68-95](file://Sources/QuotaCore/Providers/QwenTokenPlan/QwenTokenPlanProvider.swift#L68-L95)

**章节来源**
- [CursorProvider.swift:48-103](file://Sources/QuotaCore/Providers/Cursor/CursorProvider.swift#L48-L103)
- [QoderProvider.swift:50-70](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift#L50-L70)
- [QwenTokenPlanProvider.swift:68-95](file://Sources/QuotaCore/Providers/QwenTokenPlan/QwenTokenPlanProvider.swift#L68-L95)

### 错误处理策略
项目中统一使用 QuotaError 表达错误，语义清晰且面向用户：
- missingCredential：必填凭据缺失。
- sessionExpired：会话失效，需重新登录。
- invalidCredential：凭据被拒绝，如 API Key 无效。
- network：网络层失败。
- decoding：服务端响应无法解析。
- api：网关返回的业务错误。

各 Provider 在网络层与解析层均会抛出这些错误，以便上层统一处理与提示。

**章节来源**
- [QuotaProvider.swift:263-294](file://Sources/QuotaCore/QuotaProvider.swift#L263-L294)
- [DeepSeekProvider.swift:54-65](file://Sources/QuotaCore/Providers/DeepSeek/DeepSeekProvider.swift#L54-L65)
- [QoderProvider.swift:95-114](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift#L95-L114)

### 数据模型：QuotaSnapshot、QuotaWindow、CreditBalance
- QuotaWindow：表示一个额度窗口，如每 5 小时、每周、每月，包含 usedRatio、resetsAt、totalQuota、unit。
- CreditBalance：表示账户余额或附加额度包，包含 remaining、total、unit。
- QuotaSnapshot：一次拉取得到的完整快照，包含 accountLabel、planName、status、windows、balance、expiresAt、remainingDays、updatedAt。

这些模型是 Provider 输出的统一格式，UI 层无需关心具体厂商差异。

**章节来源**
- [QuotaSnapshot.swift:8-114](file://Sources/QuotaCore/QuotaSnapshot.swift#L8-L114)

## 依赖关系分析
- Provider 实现依赖 QuotaProvider 协议与 QuotaSnapshot 模型。
- ProviderRegistry 聚合所有 ProviderDescriptor，供 UI 与刷新逻辑使用。
- CredentialStore 负责凭据的加载、保存与删除，路径位于共享容器，主应用与小组件共用。
- 各 Provider 内部可能依赖 URLSession、JSONSerialization、JSONDecoder 等系统库。

```mermaid
graph LR
QP["QuotaProvider.swift"] --> QS["QuotaSnapshot.swift"]
CUR["CursorProvider.swift"] --> QP
DS["DeepSeekProvider.swift"] --> QP
QOD["QoderProvider.swift"] --> QP
QWEN["QwenTokenPlanProvider.swift"] --> QP
PR["ProviderRegistry.swift"] --> CUR
PR --> DS
PR --> QOD
PR --> QWEN
CS["CredentialStore.swift"] --> QP
```

**图表来源**
- [ProviderRegistry.swift:6-16](file://Sources/QuotaCore/ProviderRegistry.swift#L6-L16)
- [QuotaProvider.swift:214-224](file://Sources/QuotaCore/QuotaProvider.swift#L214-L224)
- [QuotaSnapshot.swift:8-114](file://Sources/QuotaCore/QuotaSnapshot.swift#L8-L114)

**章节来源**
- [ProviderRegistry.swift:6-16](file://Sources/QuotaCore/ProviderRegistry.swift#L6-L16)
- [CredentialStore.swift:13-118](file://Sources/QuotaCore/Support/CredentialStore.swift#L13-L118)

## 性能与可靠性建议
- 并行请求：对于相互独立的接口（如用量、计划、余额），使用并发任务组提升整体速度。
- 快速失败与降级：当某个接口返回空壳或失败时，保留其他接口的有效数据，必要时使用缓存兜底。
- 超时控制：为网络请求设置合理超时，避免长时间阻塞 UI。
- 鉴权重试：遇到 401/403 时明确抛出会话过期错误，提示用户重新登录。
- 解析健壮性：对 JSON 结构做宽松匹配，兼容字段名变体与嵌套信封。

[本节为通用建议，不直接分析具体文件]

## 故障排查指南
常见问题与定位思路：
- 凭据缺失：检查 credentialFields 与 ProviderCredential.isComplete，确认用户是否填写了必填字段。
- 会话过期：检查 HTTP 状态码与响应体是否为 HTML，抛出 sessionExpired 并提示重新登录。
- 凭据无效：针对 API Key 或 Cookie 校验失败，抛出 invalidCredential 并给出原因。
- 网络异常：捕获 URLSession 错误，包装为 QuotaError.network。
- 解析失败：捕获 JSON 解码错误，包装为 QuotaError.decoding，并记录原始响应片段以便调试。
- 控制台链接不正确：检查 consoleURL 与 consoleURLResolver，确保根据 region 或凭据动态解析。

**章节来源**
- [QuotaProvider.swift:263-294](file://Sources/QuotaCore/QuotaProvider.swift#L263-L294)
- [CursorProvider.swift:245-294](file://Sources/QuotaCore/Providers/Cursor/CursorProvider.swift#L245-L294)
- [QoderProvider.swift:74-114](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift#L74-L114)

## 结论
实现一个新的 Provider 并不复杂：只需定义 ProviderID、配置 CredentialField、实现 fetchSnapshot，并在 ProviderRegistry 中注册。通过 ProviderMetadata 提供清晰的展示与帮助信息，借助 QuotaError 统一错误语义，最终输出统一的 QuotaSnapshot。现有 Cursor、DeepSeek、Qoder、通义千问的实现提供了丰富的参考，涵盖并发请求、缓存兜底、内嵌登录、动态解析等高级用法。

[本节为总结性内容，不直接分析具体文件]

## 附录：从零实现一个 Provider 的步骤清单
1. 创建新的 Provider 文件，例如 `MyProvider.swift`，实现 `QuotaProvider`。
2. 定义 `static var metadata = ProviderMetadata(...)`，填写 vendor、plan、summary、consoleURL、consoleHint、webLogin 等。
3. 定义 `static var credentialFields = [...]`，选择合适的 Kind（text、secret、picker），并为可选字段设置 defaultValue。
4. 实现 `static func fetchSnapshot(credential: ProviderCredential) async throws -> QuotaSnapshot`：
   - 校验必填凭据。
   - 构造网络请求，设置鉴权头与超时。
   - 并行发起多个接口请求。
   - 解析 JSON，组装 QuotaSnapshot。
   - 抛出 QuotaError 的错误类型。
5. 在 `ProviderRegistry.all` 中添加 `MyProvider.descriptor`。
6. 编写单元测试，注入 URLSession 以验证网络与解析逻辑。
7. 在设置界面中测试凭据表单与「登录获取」流程（如适用）。

**章节来源**
- [ProviderRegistry.swift:6-16](file://Sources/QuotaCore/ProviderRegistry.swift#L6-L16)
- [QuotaProvider.swift:214-224](file://Sources/QuotaCore/QuotaProvider.swift#L214-L224)
- [CursorProvider.swift:48-103](file://Sources/QuotaCore/Providers/Cursor/CursorProvider.swift#L48-L103)
- [QoderProvider.swift:50-70](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift#L50-L70)
- [QwenTokenPlanProvider.swift:68-95](file://Sources/QuotaCore/Providers/QwenTokenPlan/QwenTokenPlanProvider.swift#L68-L95)