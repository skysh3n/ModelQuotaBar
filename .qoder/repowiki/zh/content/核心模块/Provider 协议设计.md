# Provider 协议设计

<cite>
**本文引用的文件**   
- [QuotaProvider.swift](file://Sources/QuotaCore/QuotaProvider.swift)
- [ProviderRegistry.swift](file://Sources/QuotaCore/ProviderRegistry.swift)
- [QuotaFetcher.swift](file://Sources/QuotaCore/QuotaFetcher.swift)
- [CredentialStore.swift](file://Sources/QuotaCore/Support/CredentialStore.swift)
- [FormEncoding.swift](file://Sources/QuotaCore/Support/FormEncoding.swift)
- [WebLoginSheet.swift](file://App/Views/WebLoginSheet.swift)
- [ProviderSettingsCard.swift](file://App/Views/ProviderSettingsCard.swift)
- [QwenTokenPlanProvider.swift](file://Sources/QuotaCore/Providers/QwenTokenPlan/QwenTokenPlanProvider.swift)
- [DeepSeekProvider.swift](file://Sources/QuotaCore/Providers/DeepSeek/DeepSeekProvider.swift)
- [CursorProvider.swift](file://Sources/QuotaCore/Providers/Cursor/CursorProvider.swift)
- [QoderProvider.swift](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift)
</cite>

## 目录
1. [引言](#引言)
2. [项目结构](#项目结构)
3. [核心组件](#核心组件)
4. [架构总览](#架构总览)
5. [详细组件分析](#详细组件分析)
6. [依赖关系分析](#依赖关系分析)
7. [性能与可靠性考虑](#性能与可靠性考虑)
8. [故障排查指南](#故障排查指南)
9. [结论](#结论)
10. [附录：新增 Provider 步骤](#附录新增-provider-步骤)

## 引言
本文件面向希望扩展或理解额度来源接入机制的开发者，系统性说明 Provider 协议的设计目标、数据模型、凭据字段系统、内嵌网页登录流程、错误处理规范，以及实现新 Provider 的最佳实践。文档以代码仓库中的 QuotaCore 模块为核心，结合具体 Provider 实现（通义千问、DeepSeek、Cursor、Qoder）进行对照讲解。

## 项目结构
本项目采用“协议 + 注册表 + 多 Provider 实现”的分层组织方式：
- QuotaCore 提供协议、元数据、凭据、抓取器、存储等基础设施。
- App 层负责设置界面、内嵌网页登录 UI 和交互。
- Providers 下按厂商划分独立实现，每个实现遵循同一协议。

```mermaid
graph TB
subgraph "应用层"
Settings["ProviderSettingsCard<br/>设置界面"]
WebLogin["WebLoginSheet<br/>内嵌网页登录"]
end
subgraph "核心层"
Protocol["QuotaProvider 协议<br/>ProviderMetadata / CredentialField / ProviderCredential / WebLoginSpec"]
Registry["ProviderRegistry<br/>已注册来源列表"]
Fetcher["QuotaFetcher<br/>统一抓取入口"]
Store["CredentialStore<br/>凭据持久化"]
Encoding["FormEncoding<br/>表单编码工具"]
end
subgraph "厂商实现"
Qwen["QwenTokenPlanProvider"]
Deep["DeepSeekProvider"]
Cursor["CursorProvider"]
Qoder["QoderProvider"]
end
Settings --> Protocol
WebLogin --> Protocol
Fetcher --> Registry
Fetcher --> Protocol
Settings --> Store
Qwen --> Protocol
Deep --> Protocol
Cursor --> Protocol
Qoder --> Protocol
Encoding -.-> Qwen
```

**图表来源**
- [ProviderSettingsCard.swift:1-268](file://App/Views/ProviderSettingsCard.swift#L1-L268)
- [WebLoginSheet.swift:1-247](file://App/Views/WebLoginSheet.swift#L1-L247)
- [QuotaProvider.swift:1-294](file://Sources/QuotaCore/QuotaProvider.swift#L1-L294)
- [ProviderRegistry.swift:1-17](file://Sources/QuotaCore/ProviderRegistry.swift#L1-L17)
- [QuotaFetcher.swift:1-92](file://Sources/QuotaCore/QuotaFetcher.swift#L1-L92)
- [CredentialStore.swift:1-118](file://Sources/QuotaCore/Support/CredentialStore.swift#L1-L118)
- [FormEncoding.swift:1-46](file://Sources/QuotaCore/Support/FormEncoding.swift#L1-L46)
- [QwenTokenPlanProvider.swift:1-232](file://Sources/QuotaCore/Providers/QwenTokenPlan/QwenTokenPlanProvider.swift#L1-L232)
- [DeepSeekProvider.swift:1-116](file://Sources/QuotaCore/Providers/DeepSeek/DeepSeekProvider.swift#L1-L116)
- [CursorProvider.swift:1-745](file://Sources/QuotaCore/Providers/Cursor/CursorProvider.swift#L1-L745)
- [QoderProvider.swift:1-223](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift#L1-L223)

**章节来源**
- [ProviderRegistry.swift:1-17](file://Sources/QuotaCore/ProviderRegistry.swift#L1-L17)
- [QuotaProvider.swift:1-294](file://Sources/QuotaCore/QuotaProvider.swift#L1-L294)

## 核心组件
本节聚焦 Provider 协议及其相关数据模型，解释它们如何共同构成可扩展的额度来源体系。

### ProviderID
- 作用：为每个额度来源提供稳定、可比较、可序列化的唯一标识。
- 特点：支持字符串初始化、哈希、可发送性，便于在配置、缓存、UI 中安全使用。

### CredentialField 与凭据字段系统
- 字段类型：
  - 文本：普通输入框。
  - 密码：敏感信息（如 Cookie、API Key），默认遮挡显示。
  - 下拉选择：从预定义选项中选择，适合站点、套餐档位等枚举值。
- 字段属性：
  - id：存储键名，同时作为 ProviderCredential 字典的键。
  - title/hint：用于设置界面展示和用户提示。
  - isOptional：是否必填；未填时抓取器会返回缺失凭据错误。
  - defaultValue：当用户未填写但声明了默认值时，自动补齐。
- 验证规则：
  - ProviderCredential.isComplete 会检查所有非可选字段是否已有值或存在默认值。
  - 空串会被规范化为 nil，避免误判。

### ProviderCredential
- 作用：封装用户在设置中填写的凭据集合，按字段 id 索引。
- 行为：
  - 下标访问会自动去除首尾空白，空串视为不存在。
  - resolvingDefaults 会补全默认值但不覆盖用户已有值。
  - allValues 输出持久化用的键值对，过滤空值。

### WebLoginSpec
- 作用：描述“内嵌网页登录”规格，让 App 打开厂商控制台引导用户登录，并自动捕获会话 Cookie。
- 关键字段：
  - url：登录页地址。
  - postLoginURL：登录后跳转的业务页，某些站点在此处才下发业务凭据。
  - cookieName：要抓取的 Cookie 名称。
  - targetFieldID：捕获后写入哪个凭据字段。
  - hint：对用户显示的引导文案。
  - validateCookie：可选校验器，异步判断候选 Cookie 是否真正有效，避免误把登录页下发的匿名票当成有效凭据。

### ProviderMetadata
- 作用：Provider 的静态元数据，用于列表展示、设置界面生成、控制台链接等。
- 关键字段：
  - vendor：厂商名（例如“通义千问”）。
  - plan：套餐名（例如“Token Plan”）。
  - summary：一句话说明该来源查询的内容。
  - consoleURL：控制台地址，设置界面“打开控制台”按钮指向它。
  - consoleURLResolver：根据当前凭据动态解析控制台地址（适用于站点变化场景）。
  - consoleHint：控制台用量页的操作指引，帮助用户找到 Cookie 或密钥位置。
  - webLogin：内嵌网页登录规格。
  - webLoginResolver：根据当前凭据动态解析登录规格（适用于登录域名随站点变化）。
  - displayName：组合 vendor 与 plan 的展示名。

### QuotaProvider 协议
- 职责：
  - metadata：静态元数据。
  - credentialFields：需要用户填写的凭据字段。
  - fetchSnapshot：拉取一次额度快照，抛出 QuotaError。
- 扩展：
  - descriptor：自动生成 ProviderDescriptor，便于 UI 和调度使用。

### ProviderDescriptor
- 作用：将 QuotaProvider 的类型能力包装为值类型，方便存放、比较、伪造，以及与 SwiftUI 兼容。
- 方法：fetchSnapshot 委托给底层实现。

**章节来源**
- [QuotaProvider.swift:1-294](file://Sources/QuotaCore/QuotaProvider.swift#L1-L294)

## 架构总览
下图展示从设置界面到额度快照的整体调用链，包括凭据加载、校验、网络请求、错误分类与结果回传。

```mermaid
sequenceDiagram
participant User as "用户"
participant Settings as "ProviderSettingsCard"
participant Registry as "ProviderRegistry"
participant Fetcher as "QuotaFetcher"
participant Store as "CredentialStore"
participant Provider as "QuotaProvider 实现"
participant Network as "网络层"
User->>Settings : 点击「测试连接」
Settings->>Registry : 获取 ProviderDescriptor
Settings->>Fetcher : fetch(provider)
Fetcher->>Store : loadCredential(provider.id)
Store-->>Fetcher : ProviderCredential
Fetcher->>Fetcher : resolvingDefaults + isComplete
alt 凭据不完整
Fetcher-->>Settings : QuotaError.missingCredential
else 凭据完整
Fetcher->>Provider : fetchSnapshot(credential)
Provider->>Network : 发起 API 请求
Network-->>Provider : 响应数据
Provider-->>Fetcher : QuotaSnapshot 或 QuotaError
Fetcher-->>Settings : 快照或错误
Settings->>Settings : 刷新概览与小组件
end
```

**图表来源**
- [ProviderSettingsCard.swift:244-266](file://App/Views/ProviderSettingsCard.swift#L244-L266)
- [QuotaFetcher.swift:7-25](file://Sources/QuotaCore/QuotaFetcher.swift#L7-L25)
- [CredentialStore.swift:68-78](file://Sources/QuotaCore/Support/CredentialStore.swift#L68-L78)
- [QuotaProvider.swift:214-224](file://Sources/QuotaCore/QuotaProvider.swift#L214-L224)

## 详细组件分析

### 凭据字段系统与设置界面
- 设置界面根据 provider.credentialFields 动态渲染表单，无需修改 UI 代码即可支持新字段类型。
- 字段类型映射：
  - text → TextField
  - secret → SecureField
  - picker → Picker
- 输入即保存：每次输入都会写入凭据文件，避免额外保存步骤。
- 默认值回填：加载时若字段有 defaultValue 但未写入，会自动补全并落盘。
- 可选字段标记：isOptional 为 true 时在标题旁显示“可选”。

```mermaid
flowchart TD
Start(["进入设置卡片"]) --> Load["读取已存凭据"]
Load --> Defaults["应用默认值"]
Defaults --> Render["渲染字段表单"]
Render --> Input{"用户输入"}
Input --> |文本/密码| Save["立即保存凭据"]
Input --> |下拉选择| Save
Save --> Test{"点击「测试连接」"}
Test --> |成功| ShowSuccess["显示成功摘要"]
Test --> |失败| ShowError["显示错误信息"]
```

**图表来源**
- [ProviderSettingsCard.swift:78-151](file://App/Views/ProviderSettingsCard.swift#L78-L151)
- [ProviderSettingsCard.swift:153-170](file://App/Views/ProviderSettingsCard.swift#L153-L170)
- [ProviderSettingsCard.swift:244-266](file://App/Views/ProviderSettingsCard.swift#L244-L266)

**章节来源**
- [ProviderSettingsCard.swift:1-268](file://App/Views/ProviderSettingsCard.swift#L1-L268)

### 内嵌网页登录规格与实现原理
- 触发条件：ProviderMetadata.webLogin 不为空时，设置界面显示「登录获取」按钮。
- 登录流程：
  1. 打开 WebLoginSpec.url 引导用户登录。
  2. 监听 WKHTTPCookieStore 的变化，轮询指定 cookieName。
  3. 如果定义了 validateCookie，则调用校验器确认 Cookie 有效性。
  4. 校验通过后，将 Cookie 值写入 targetFieldID 对应的凭据字段。
  5. 可选跳转到 postLoginURL，确保业务域下发最终凭据。
- 防误判机制：
  - 记录初始 Cookie 值，只有值变化或业务页加载成功才捕获。
  - 若页面仍在登录路径（含 login/auth），不认为登录完成。
  - 对无效 Cookie 做短期去重，避免频繁校验。

```mermaid
sequenceDiagram
participant UI as "ProviderSettingsCard"
participant Sheet as "WebLoginSheet"
participant WebView as "WKWebView"
participant CookieStore as "WKHTTPCookieStore"
participant Provider as "QuotaProvider"
UI->>Sheet : 打开内嵌登录弹窗
Sheet->>WebView : 加载 spec.url
WebView->>CookieStore : 监听 Cookie 变化
CookieStore-->>Sheet : 发现同名 Cookie
Sheet->>Sheet : shouldCapture(value)
alt 需要校验
Sheet->>Provider : validateCookie(value)
Provider-->>Sheet : Bool
end
alt 校验通过
Sheet->>UI : onCaptured(value)
UI->>UI : 写入 targetFieldID 并保存
else 校验失败
Sheet->>Sheet : 继续等待新票据
end
```

**图表来源**
- [WebLoginSheet.swift:102-198](file://App/Views/WebLoginSheet.swift#L102-L198)
- [WebLoginSheet.swift:200-228](file://App/Views/WebLoginSheet.swift#L200-L228)
- [ProviderSettingsCard.swift:189-204](file://App/Views/ProviderSettingsCard.swift#L189-L204)

**章节来源**
- [WebLoginSheet.swift:1-247](file://App/Views/WebLoginSheet.swift#L1-L247)
- [ProviderSettingsCard.swift:174-204](file://App/Views/ProviderSettingsCard.swift#L174-L204)

### 错误处理机制与 QuotaError
- 错误分类：
  - missingCredential：必填凭据缺失，提示用户去设置填写。
  - sessionExpired：会话失效，需重新登录。
  - invalidCredential：凭据被拒绝（如 API Key 无效）。
  - network：网络层失败。
  - decoding：服务端响应无法解析。
  - api：网关返回的业务错误。
- 使用建议：
  - Provider 实现应优先抛出语义明确的 QuotaError，而非通用异常。
  - 网络异常统一包装为 QuotaError.network，保留原始错误信息。
  - 业务逻辑错误（如缺少用量窗口）使用 QuotaError.decoding 或 QuotaError.api。

**章节来源**
- [QuotaProvider.swift:263-294](file://Sources/QuotaCore/QuotaProvider.swift#L263-L294)
- [QuotaFetcher.swift:17-24](file://Sources/QuotaCore/QuotaFetcher.swift#L17-L24)

### 典型 Provider 实现模式

#### 通义千问 Token Plan
- 元数据：
  - vendor：通义千问
  - plan：Token Plan
  - summary：查询个人版额度用量与剩余 Credits
  - consoleURL：根据 region 动态解析
  - webLogin：根据 region 切换登录域名
- 凭据字段：
  - cookie：控制台会话 Cookie（secret）
  - region：站点（picker，默认中国大陆）
- 抓取逻辑：
  - 并发调用 usage、subscription、quota-config、addonSummary 接口。
  - 解析用量窗口（5h/weekly/monthly）、套餐名、Credits 余额。
  - 缺失关键数据时抛出 QuotaError.decoding。

**章节来源**
- [QwenTokenPlanProvider.swift:7-95](file://Sources/QuotaCore/Providers/QwenTokenPlan/QwenTokenPlanProvider.swift#L7-L95)
- [QwenTokenPlanProvider.swift:109-182](file://Sources/QuotaCore/Providers/QwenTokenPlan/QwenTokenPlanProvider.swift#L109-L182)

#### DeepSeek 账户余额
- 元数据：
  - vendor：DeepSeek
  - plan：API 余额
  - summary：查询开放平台账户充值余额
  - consoleURL：platform.deepseek.com
- 凭据字段：
  - apiKey：API Key（secret）
- 抓取逻辑：
  - 调用 GET /user/balance，Bearer 鉴权。
  - 解析余额信息，优先人民币，构造 CreditBalance。
  - HTTP 401/403 抛出 QuotaError.invalidCredential。

**章节来源**
- [DeepSeekProvider.swift:9-66](file://Sources/QuotaCore/Providers/DeepSeek/DeepSeekProvider.swift#L9-L66)
- [DeepSeekProvider.swift:70-94](file://Sources/QuotaCore/Providers/DeepSeek/DeepSeekProvider.swift#L70-L94)

#### Cursor 订阅用量
- 元数据：
  - vendor：Cursor
  - plan：订阅用量
  - summary：查询当前周期每周剩余与 Account balance 剩余 Credits
  - consoleURL：cursor.com/dashboard
  - webLogin：自动捕获 WorkosCursorSessionToken
- 凭据字段：
  - cookie：会话 Cookie（secret）
- 抓取逻辑：
  - 并发调用 usage-summary、RPC、plan-info、grants、stripe 等接口。
  - 兼容新旧接口，失败时回退旧版 /api/usage。
  - 使用 WeeklyCache 与 CreditsCache 提升稳定性。
  - 401/403 或返回 HTML 时抛出 QuotaError.sessionExpired。

**章节来源**
- [CursorProvider.swift:12-103](file://Sources/QuotaCore/Providers/Cursor/CursorProvider.swift#L12-L103)
- [CursorProvider.swift:119-294](file://Sources/QuotaCore/Providers/Cursor/CursorProvider.swift#L119-L294)
- [CursorProvider.swift:340-421](file://Sources/QuotaCore/Providers/Cursor/CursorProvider.swift#L340-L421)

#### Qoder CN Credits 用量
- 元数据：
  - vendor：Qoder CN
  - plan：Credits 用量
  - summary：查询当前订阅周期的 Credits 配额与附加资源包剩余
  - consoleURL：qoder.com.cn/account/usage
  - webLogin：带 validateCookie 校验会话
- 凭据字段：
  - cookie：会话 Cookie（secret）
- 抓取逻辑：
  - 并发调用 /api/v1/me、/api/v1/me/userplan、/api/v2/me/usages/big_model_credits。
  - 解析月度配额与资源包剩余，构造 QuotaSnapshot。
  - validateSession 用轻量接口确认会话有效性。

**章节来源**
- [QoderProvider.swift:15-70](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift#L15-L70)
- [QoderProvider.swift:128-141](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift#L128-L141)
- [QoderProvider.swift:145-205](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift#L145-L205)

## 依赖关系分析
- ProviderRegistry 集中管理所有已支持的 ProviderDescriptor，新增厂商只需追加一行。
- QuotaFetcher 是统一抓取入口，负责凭据加载、完整性校验、错误分类。
- CredentialStore 负责凭据文件的读写、迁移与权限设置。
- FormEncoding 提供表单编码工具，供部分 Provider 构造请求体。
- WebLoginSheet 与 ProviderSettingsCard 协作，实现内嵌登录与凭据回填。

```mermaid
graph LR
Registry["ProviderRegistry"] --> Fetcher["QuotaFetcher"]
Fetcher --> Store["CredentialStore"]
Fetcher --> ProviderImpl["QuotaProvider 实现"]
Settings["ProviderSettingsCard"] --> Store
Settings --> WebLogin["WebLoginSheet"]
WebLogin --> ProviderImpl
Encoding["FormEncoding"] -.-> ProviderImpl
```

**图表来源**
- [ProviderRegistry.swift:1-17](file://Sources/QuotaCore/ProviderRegistry.swift#L1-L17)
- [QuotaFetcher.swift:1-92](file://Sources/QuotaCore/QuotaFetcher.swift#L1-L92)
- [CredentialStore.swift:1-118](file://Sources/QuotaCore/Support/CredentialStore.swift#L1-L118)
- [FormEncoding.swift:1-46](file://Sources/QuotaCore/Support/FormEncoding.swift#L1-L46)
- [WebLoginSheet.swift:1-247](file://App/Views/WebLoginSheet.swift#L1-L247)
- [ProviderSettingsCard.swift:1-268](file://App/Views/ProviderSettingsCard.swift#L1-L268)

**章节来源**
- [ProviderRegistry.swift:1-17](file://Sources/QuotaCore/ProviderRegistry.swift#L1-L17)
- [QuotaFetcher.swift:1-92](file://Sources/QuotaCore/QuotaFetcher.swift#L1-L92)

## 性能与可靠性考虑
- 并发请求：多个 Provider 接口并行调用，减少整体延迟。
- 缓存策略：
  - Cursor 使用 WeeklyCache 与 CreditsCache 提升弱网或接口抖动时的稳定性。
  - 缓存有效期基于重置时间或固定时长（如 7 天）。
- 错误降级：
  - 主接口失败时回退旧接口。
  - 解析失败时尝试共享缓存中的上次有效快照。
- 凭据持久化：
  - 原子写入与权限控制，避免并发写损坏。
  - 旧版本迁移逻辑，保证用户数据平滑过渡。

[本节为通用指导，不直接分析具体文件]

## 故障排查指南
- 凭据缺失：
  - 现象：提示“请先在设置中填写某字段”。
  - 处理：检查 credentialFields 中 isOptional 与 defaultValue，确保用户填写或提供默认值。
- 会话过期：
  - 现象：401/403 或返回 HTML。
  - 处理：重新执行内嵌网页登录，或手动更新 Cookie。
- 凭据无效：
  - 现象：API Key 被拒绝或业务接口返回错误。
  - 处理：检查密钥格式、权限范围，必要时重新创建。
- 网络错误：
  - 现象：超时、DNS 失败、SSL 错误。
  - 处理：检查网络环境、代理设置、证书信任。
- 解析失败：
  - 现象：响应不是合法 JSON 或缺少关键字段。
  - 处理：查看服务端响应结构，必要时调整解析逻辑或增加容错。

**章节来源**
- [QuotaProvider.swift:263-294](file://Sources/QuotaCore/QuotaProvider.swift#L263-L294)
- [QuotaFetcher.swift:7-25](file://Sources/QuotaCore/QuotaFetcher.swift#L7-L25)
- [ProviderSettingsCard.swift:244-266](file://App/Views/ProviderSettingsCard.swift#L244-L266)

## 结论
Provider 协议通过统一的元数据、凭据字段、内嵌登录规格与错误分类，实现了高度可扩展的额度来源接入机制。新增厂商只需实现 QuotaProvider 并在注册表中登记，UI 与抓取逻辑即可自动适配。现有实现覆盖了多种厂商与鉴权方式，具备良好的健壮性与用户体验。

[本节为总结性内容，不直接分析具体文件]

## 附录：新增 Provider 步骤
1. 定义 ProviderID：
   - 使用 ProviderID("your-provider-id") 作为唯一标识。
2. 定义 ProviderMetadata：
   - 填写 vendor、plan、summary、consoleURL、consoleHint。
   - 如需动态控制台地址或登录规格，提供 consoleURLResolver 与 webLoginResolver。
3. 定义 credentialFields：
   - 列出所有必填/可选字段，指定类型（text/secret/picker）。
   - 为易变字段提供 defaultValue。
4. 实现 fetchSnapshot：
   - 校验凭据，抛出 QuotaError.missingCredential 当缺失。
   - 发起网络请求，处理 HTTP 状态码与 JSON 解析。
   - 构造 QuotaSnapshot，包含 windows、balance、planName 等。
5. 注册 Provider：
   - 在 ProviderRegistry.all 中添加 provider.descriptor。
6. 编写测试：
   - 覆盖凭据缺失、网络错误、解析失败、会话过期等场景。

**章节来源**
- [QuotaProvider.swift:214-224](file://Sources/QuotaCore/QuotaProvider.swift#L214-L224)
- [ProviderRegistry.swift:6-12](file://Sources/QuotaCore/ProviderRegistry.swift#L6-L12)