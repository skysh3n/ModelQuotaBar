# Cookie 认证

<cite>
**本文引用的文件**   
- [AliyunConsoleGatewayClient.swift](file://Sources/QuotaCore/Providers/QwenTokenPlan/AliyunConsoleGatewayClient.swift)
- [QwenTokenPlanProvider.swift](file://Sources/QuotaCore/Providers/QwenTokenPlan/QwenTokenPlanProvider.swift)
- [QwenTokenPlanRegion.swift](file://Sources/QuotaCore/Providers/QwenTokenPlan/QwenTokenPlanRegion.swift)
- [WebLoginSheet.swift](file://App/Views/WebLoginSheet.swift)
- [QuotaProvider.swift](file://Sources/QuotaCore/QuotaProvider.swift)
</cite>

## 目录
1. [引言](#引言)
2. [项目结构中与 Cookie 认证相关的部分](#项目结构中与-cookie-认证相关的部分)
3. [核心组件总览](#核心组件总览)
4. [架构总览](#架构总览)
5. [详细组件分析](#详细组件分析)
6. [Cookie 生命周期、过期检测与自动刷新](#cookie-生命周期过期检测与自动刷新)
7. [完整流程示例：从登录到用量查询](#完整流程示例从登录到用量查询)
8. [依赖关系分析](#依赖关系分析)
9. [性能与健壮性考虑](#性能与健壮性考虑)
10. [故障排查指南](#故障排查指南)
11. [结论](#结论)

## 引言
本文围绕通义千问 Token Plan 个人版的额度查询，说明项目中 Cookie 认证的完整实现方式。该方案不依赖官方 OpenAPI，而是复用百炼控制台自身的「网关 + Cookie」通道，通过浏览器或应用内网页登录后提取 `login_aliyunid_ticket`，并在后续 HTTP 请求中携带该 Cookie 完成身份验证。文档会解释：
- 如何从浏览器或控制台页面提取 Cookie；
- 如何在 HTTP 请求中携带 Cookie；
- Cookie 的生命周期管理、过期检测与自动刷新机制；
- 完整的调用流程，包括登录状态检查、请求拦截、错误重试等设计思路。

## 项目结构中与 Cookie 认证相关的部分
本项目采用按功能域组织代码的方式，与 Cookie 认证直接相关的代码主要分布在以下位置：
- 通义千问 Provider 层：负责凭据定义、站点选择、用量接口调用和响应解析；
- 阿里云控制台网关客户端：负责构造表单请求体、设置 Cookie 头、处理会话过期和业务错误；
- 应用层网页登录弹窗：负责打开厂商登录页、监听 Cookie 变化并自动抓取凭据；
- 通用错误类型：统一表示会话过期、凭据无效等认证相关错误。

```mermaid
graph TB
UI["应用界面<br/>ProviderSettingsCard / DashboardView"] --> Provider["QwenTokenPlanProvider<br/>通义千问额度提供者"]
Provider --> Region["QwenTokenPlanRegion<br/>站点配置"]
Provider --> Client["AliyunConsoleGatewayClient<br/>控制台网关客户端"]
Client --> Network["URLSession<br/>HTTP 请求"]
UI --> WebLogin["WebLoginSheet<br/>网页登录弹窗"]
WebLogin --> CookieStore["WKHTTPCookieStore<br/>Cookie 存储"]
CookieStore --> Provider
```

**图表来源**
- [QwenTokenPlanProvider.swift:8-23](file://Sources/QuotaCore/Providers/QwenTokenPlan/QwenTokenPlanProvider.swift#L8-L23)
- [QwenTokenPlanRegion.swift:20-52](file://Sources/QuotaCore/Providers/QwenTokenPlan/QwenTokenPlanRegion.swift#L20-L52)
- [AliyunConsoleGatewayClient.swift:15-50](file://Sources/QuotaCore/Providers/QwenTokenPlan/AliyunConsoleGatewayClient.swift#L15-L50)
- [WebLoginSheet.swift:54-134](file://App/Views/WebLoginSheet.swift#L54-L134)

**章节来源**
- [QwenTokenPlanProvider.swift:1-23](file://Sources/QuotaCore/Providers/QwenTokenPlan/QwenTokenPlanProvider.swift#L1-L23)
- [QwenTokenPlanRegion.swift:1-83](file://Sources/QuotaCore/Providers/QwenTokenPlan/QwenTokenPlanRegion.swift#L1-L83)
- [AliyunConsoleGatewayClient.swift:1-50](file://Sources/QuotaCore/Providers/QwenTokenPlan/AliyunConsoleGatewayClient.swift#L1-L50)
- [WebLoginSheet.swift:1-52](file://App/Views/WebLoginSheet.swift#L1-L52)

## 核心组件总览
- **QwenTokenPlanProvider**：通义千问 Token Plan 的额度提供者，定义凭据字段、站点选择、登录弹窗规格，并发起用量查询。
- **AliyunConsoleGatewayClient**：封装百炼控制台网关请求，负责构造 URL、表单体、Header（尤其是 Cookie），并识别会话过期、权限不足等错误。
- **QwenTokenPlanRegion**：区分中国大陆站与国际站，提供网关地址、控制台地址、语言、region 等差异配置。
- **WebLoginSheet**：应用内网页登录弹窗，使用 WKWebView 加载登录页，轮询并捕获目标 Cookie，支持可选的 Cookie 有效性校验。
- **QuotaError**：通用错误类型，包含会话过期、凭据无效、网络错误、解码错误等。

**章节来源**
- [QwenTokenPlanProvider.swift:1-95](file://Sources/QuotaCore/Providers/QwenTokenPlan/QwenTokenPlanProvider.swift#L1-L95)
- [AliyunConsoleGatewayClient.swift:15-84](file://Sources/QuotaCore/Providers/QwenTokenPlan/AliyunConsoleGatewayClient.swift#L15-L84)
- [QwenTokenPlanRegion.swift:1-83](file://Sources/QuotaCore/Providers/QwenTokenPlan/QwenTokenPlanRegion.swift#L1-L83)
- [WebLoginSheet.swift:1-52](file://App/Views/WebLoginSheet.swift#L1-L52)
- [QuotaProvider.swift:268-284](file://Sources/QuotaCore/QuotaProvider.swift#L268-L284)

## 架构总览
通义千问 Cookie 认证的整体流程可以概括为：
1. 用户配置通义千问 Provider，选择站点并输入或获取 `login_aliyunid_ticket`；
2. 应用通过网页登录弹窗打开厂商登录页，登录后自动抓取 Cookie；
3. Provider 使用 Cookie 构造控制台网关请求；
4. 网关返回用量数据，Provider 解析为额度快照；
5. 若检测到会话过期或凭据无效，提示用户重新登录或更新 Cookie。

```mermaid
sequenceDiagram
participant User as "用户"
participant UI as "应用界面"
participant Login as "WebLoginSheet"
participant Store as "WKHTTPCookieStore"
participant Provider as "QwenTokenPlanProvider"
participant Client as "AliyunConsoleGatewayClient"
participant Gateway as "百炼控制台网关"
User->>UI : 打开通义千问设置
UI->>Login : 打开网页登录弹窗
Login->>Store : 加载登录页并监听 Cookie
Store-->>Login : 下发 login_aliyunid_ticket
Login-->>UI : 返回 Cookie 值
UI->>Provider : 保存凭据并触发用量查询
Provider->>Client : 发起用量接口调用
Client->>Gateway : POST 带 Cookie 的请求
Gateway-->>Client : 返回用量 JSON 或错误
Client-->>Provider : 解析结果或抛出错误
Provider-->>UI : 展示额度或使用错误提示
```

**图表来源**
- [WebLoginSheet.swift:54-134](file://App/Views/WebLoginSheet.swift#L54-L134)
- [QwenTokenPlanProvider.swift:68-95](file://Sources/QuotaCore/Providers/QwenTokenPlan/QwenTokenPlanProvider.swift#L68-L95)
- [AliyunConsoleGatewayClient.swift:27-84](file://Sources/QuotaCore/Providers/QwenTokenPlan/AliyunConsoleGatewayClient.swift#L27-L84)

## 详细组件分析

### QwenTokenPlanProvider：凭据、站点与用量查询
该组件是通义千问额度查询的入口，核心职责包括：
- 定义凭据字段：控制台会话 Cookie 和站点；
- 根据凭据选择站点区域；
- 构建网页登录规格，指定登录页、登录后跳转页、目标 Cookie 名称；
- 发起用量查询，并发调用多个接口，容错非关键字段缺失；
- 将网关响应解析为统一的额度快照。

关键点：
- 凭据中的 `cookie` 字段只需 `login_aliyunid_ticket` 的值；
- 站点默认为中国大陆站，但可切换国际站；
- 用量接口失败时，非关键接口允许失败，不影响整体展示；
- 解析失败时会抛出解码错误，例如缺少用量窗口。

```mermaid
classDiagram
class QwenTokenPlanProvider {
+metadata
+credentialFields
+fetchSnapshot(credential) QuotaSnapshot
-region(for credential) QwenTokenPlanRegion
-webLoginSpec(for region) WebLoginSpec
-makeSnapshot(...)
-planCode(from payload) String?
-displayName(forPlanCode code) String
-quotaTotals(from payload, planCode) (Double?, Double?, Double?)?
-addonBalance(from payload) CreditBalance?
}
class QwenTokenPlanRegion {
+chinaMainland
+international
+displayName
+quotaBaseURL
+consoleOrigin
+consoleURL
+gatewayAction
+consoleSite
+regionID
+language
+consoleHost
}
QwenTokenPlanProvider --> QwenTokenPlanRegion : "选择站点"
```

**图表来源**
- [QwenTokenPlanProvider.swift:8-66](file://Sources/QuotaCore/Providers/QwenTokenPlan/QwenTokenPlanProvider.swift#L8-L66)
- [QwenTokenPlanRegion.swift:7-83](file://Sources/QuotaCore/Providers/QwenTokenPlan/QwenTokenPlanRegion.swift#L7-L83)

**章节来源**
- [QwenTokenPlanProvider.swift:8-95](file://Sources/QuotaCore/Providers/QwenTokenPlan/QwenTokenPlanProvider.swift#L8-L95)
- [QwenTokenPlanProvider.swift:109-182](file://Sources/QuotaCore/Providers/QwenTokenPlan/QwenTokenPlanProvider.swift#L109-L182)
- [QwenTokenPlanRegion.swift:20-83](file://Sources/QuotaCore/Providers/QwenTokenPlan/QwenTokenPlanRegion.swift#L20-L83)

### AliyunConsoleGatewayClient：网关请求与会话处理
该组件封装了百炼控制台网关的 HTTP 请求，核心职责包括：
- 构造网关 URL，拼接 action、product、api、_v 等参数；
- 构造表单请求体，包含 product、action、region、language、params；
- 设置 Cookie、User-Agent、Origin、Referer、Accept-Language 等 Header；
- 发送请求并处理 HTTP 状态码；
- 解析 JSON 响应，识别业务错误；
- 将未登录、未授权等场景映射为会话过期或凭据无效错误。

关键点：
- 网关只认 `login_aliyunid_ticket` 这一个 Cookie；
- 会话过期时可能返回 HTML 登录页而非 JSON，需要特殊判断；
- 业务错误不是单纯看 HTTP 状态码，必须解析响应体；
- 对未登录、未授权等错误进行分类，便于上层提示。

```mermaid
flowchart TD
Start(["进入 call(api:)"]) --> BuildURL["构造网关 URL"]
BuildURL --> BuildRequest["构造 URLRequest<br/>设置 Method/Body/Header"]
BuildRequest --> Send["发送 HTTP 请求"]
Send --> CheckStatus{"HTTP 状态码是否成功?"}
CheckStatus --> |否| HandleHTTP["处理 401/403 为会话过期"]
CheckStatus --> |是| ParseJSON["解析 JSON 响应"]
ParseJSON --> ValidJSON{"是否为合法 JSON?"}
ValidJSON --> |否| CheckHTML{"是否返回登录页 HTML?"}
CheckHTML --> |是| SessionExpired["抛出会话过期错误"]
CheckHTML --> |否| DecodeError["抛出解码错误"]
ValidJSON --> |是| CheckBusiness["检查业务 success 字段"]
CheckBusiness --> BusinessOK{"业务是否成功?"}
BusinessOK --> |否| ClassifyError["分类为会话过期/凭据无效/未知错误"]
BusinessOK --> |是| ReturnPayload["返回解析后的数据"]
```

**图表来源**
- [AliyunConsoleGatewayClient.swift:27-84](file://Sources/QuotaCore/Providers/QwenTokenPlan/AliyunConsoleGatewayClient.swift#L27-L84)
- [AliyunConsoleGatewayClient.swift:159-208](file://Sources/QuotaCore/Providers/QwenTokenPlan/AliyunConsoleGatewayClient.swift#L159-L208)

**章节来源**
- [AliyunConsoleGatewayClient.swift:27-84](file://Sources/QuotaCore/Providers/QwenTokenPlan/AliyunConsoleGatewayClient.swift#L27-L84)
- [AliyunConsoleGatewayClient.swift:96-153](file://Sources/QuotaCore/Providers/QwenTokenPlan/AliyunConsoleGatewayClient.swift#L96-L153)
- [AliyunConsoleGatewayClient.swift:159-208](file://Sources/QuotaCore/Providers/QwenTokenPlan/AliyunConsoleGatewayClient.swift#L159-L208)

### WebLoginSheet：网页登录与 Cookie 捕获
该组件负责在应用内打开厂商登录页，并通过 WKWebView 的 Cookie 存储监听目标 Cookie 的变化。核心职责包括：
- 打开登录页，并使用持久化 Cookie 存储；
- 轮询 Cookie 存储，捕获目标 Cookie；
- 支持可选的 Cookie 有效性校验；
- 防止捕获已过期或无效的旧票；
- 登录后跳转到控制台页面，确保票据下发。

关键点：
- 使用 `WKHTTPCookieStoreObserver` 监听 Cookie 变化；
- 初始 Cookie 值用于区分新票与旧票；
- 如果 Cookie 值未变且仍在登录页，则不捕获；
- 支持服务端校验器，避免捕获匿名或无效 Cookie；
- 登录后跳转到 postLoginURL，确保业务票据下发。

```mermaid
sequenceDiagram
participant WebView as "WKWebView"
participant Coordinator as "Coordinator"
participant CookieStore as "WKHTTPCookieStore"
participant Validator as "可选 Cookie 校验器"
Coordinator->>WebView : 加载登录页
Coordinator->>CookieStore : 注册观察者
loop 轮询 Cookie
Coordinator->>CookieStore : 读取所有 Cookie
CookieStore-->>Coordinator : 返回 Cookie 列表
alt 发现目标 Cookie
Coordinator->>Validator : 可选：校验 Cookie 有效性
Validator-->>Coordinator : 有效/无效
alt 有效
Coordinator-->>Coordinator : 标记已捕获
else 无效
Coordinator->>Coordinator : 记录拒绝时间，暂不重复校验
end
end
end
Coordinator->>WebView : 跳转到 postLoginURL
```

**图表来源**
- [WebLoginSheet.swift:54-134](file://App/Views/WebLoginSheet.swift#L54-L134)
- [WebLoginSheet.swift:136-185](file://App/Views/WebLoginSheet.swift#L136-L185)
- [WebLoginSheet.swift:200-228](file://App/Views/WebLoginSheet.swift#L200-L228)

**章节来源**
- [WebLoginSheet.swift:54-134](file://App/Views/WebLoginSheet.swift#L54-L134)
- [WebLoginSheet.swift:136-185](file://App/Views/WebLoginSheet.swift#L136-L185)
- [WebLoginSheet.swift:200-228](file://App/Views/WebLoginSheet.swift#L200-L228)

### QwenTokenPlanRegion：站点差异配置
该枚举区分中国大陆站与国际站，提供：
- 用量网关 base URL；
- 控制台 origin；
- 控制台 URL；
- 网关 action；
- consoleSite；
- regionID；
- language；
- consoleHost。

这些配置直接影响网关请求的合法性，尤其是 consoleSite 和 gatewayAction 必须与原站一致。

**章节来源**
- [QwenTokenPlanRegion.swift:7-83](file://Sources/QuotaCore/Providers/QwenTokenPlan/QwenTokenPlanRegion.swift#L7-L83)

## Cookie 生命周期、过期检测与自动刷新

### Cookie 的来源与提取
通义千问 Token Plan 的个人版没有开放查询套餐用量的 OpenAPI，因此项目复用百炼控制台自身的网关通道，依赖控制台会话 Cookie。Cookie 名称为 `login_aliyunid_ticket`。

有两种获取方式：
1. **网页登录获取**：在应用内打开厂商登录页，登录后自动抓取 Cookie；
2. **手动复制**：在浏览器开发者工具中，复制控制台网关请求的 Request Headers 里的 `login_aliyunid_ticket` 值。

**章节来源**
- [QwenTokenPlanProvider.swift:15-20](file://Sources/QuotaCore/Providers/QwenTokenPlan/QwenTokenPlanProvider.swift#L15-L20)
- [QwenTokenPlanProvider.swift:50-66](file://Sources/QuotaCore/Providers/QwenTokenPlan/QwenTokenPlanProvider.swift#L50-L66)
- [AliyunConsoleGatewayClient.swift:5-14](file://Sources/QuotaCore/Providers/QwenTokenPlan/AliyunConsoleGatewayClient.swift#L5-L14)

### Cookie 的生命周期管理
- Cookie 由浏览器或应用内 WKWebView 的 Cookie 存储管理；
- 应用通过 `WKHTTPCookieStore` 轮询并捕获目标 Cookie；
- 应用不会主动删除 Cookie，而是通过比较初始值判断是否为新票；
- 如果 Cookie 值未变且业务页加载成功，则认为旧票仍有效；
- 如果 Cookie 值未变且仍在登录页，则认为旧票已失效，等待新票。

**章节来源**
- [WebLoginSheet.swift:91-100](file://App/Views/WebLoginSheet.swift#L91-L100)
- [WebLoginSheet.swift:136-145](file://App/Views/WebLoginSheet.swift#L136-L145)

### 过期检测
会话过期有多种表现形式：
- HTTP 状态码为 401 或 403；
- 响应体为空或返回登录页 HTML；
- 业务响应中 success 为 false，且错误信息包含未登录或未授权关键词；
- 业务响应中 httpStatus 不为 200。

这些情况会被统一映射为会话过期或凭据无效错误。

**章节来源**
- [AliyunConsoleGatewayClient.swift:60-80](file://Sources/QuotaCore/Providers/QwenTokenPlan/AliyunConsoleGatewayClient.swift#L60-L80)
- [AliyunConsoleGatewayClient.swift:159-208](file://Sources/QuotaCore/Providers/QwenTokenPlan/AliyunConsoleGatewayClient.swift#L159-L208)

### 自动刷新机制
应用并未实现后台自动刷新 Cookie，而是通过以下方式引导用户更新：
- 网页登录弹窗支持重新登录；
- 用户手动复制新的 Cookie；
- 当检测到会话过期时，提示用户重新登录或更新 Cookie。

**章节来源**
- [QwenTokenPlanProvider.swift:15-20](file://Sources/QuotaCore/Providers/QwenTokenPlan/QwenTokenPlanProvider.swift#L15-L20)
- [WebLoginSheet.swift:147-177](file://App/Views/WebLoginSheet.swift#L147-L177)

## 完整流程示例：从登录到用量查询

### 步骤一：配置凭据
用户在设置界面选择通义千问 Provider，并填写：
- 控制台会话 Cookie：`login_aliyunid_ticket` 的值；
- 站点：中国大陆站或国际站。

**章节来源**
- [QwenTokenPlanProvider.swift:50-66](file://Sources/QuotaCore/Providers/QwenTokenPlan/QwenTokenPlanProvider.swift#L50-L66)

### 步骤二：网页登录获取 Cookie
用户点击“登录获取”，应用打开厂商登录页，登录后自动抓取 Cookie。

**章节来源**
- [WebLoginSheet.swift:54-134](file://App/Views/WebLoginSheet.swift#L54-L134)

### 步骤三：发起用量查询
Provider 使用 Cookie 构造网关请求，并发调用用量、订阅、配额配置、附加包摘要等接口。

**章节来源**
- [QwenTokenPlanProvider.swift:68-95](file://Sources/QuotaCore/Providers/QwenTokenPlan/QwenTokenPlanProvider.swift#L68-L95)

### 步骤四：解析响应
Provider 将网关响应解析为额度快照，包含计划名称、状态、用量窗口、余额、过期时间等。

**章节来源**
- [QwenTokenPlanProvider.swift:109-182](file://Sources/QuotaCore/Providers/QwenTokenPlan/QwenTokenPlanProvider.swift#L109-L182)

### 步骤五：错误处理
如果检测到会话过期或凭据无效，应用提示用户重新登录或更新 Cookie。

**章节来源**
- [AliyunConsoleGatewayClient.swift:60-80](file://Sources/QuotaCore/Providers/QwenTokenPlan/AliyunConsoleGatewayClient.swift#L60-L80)
- [AliyunConsoleGatewayClient.swift:159-208](file://Sources/QuotaCore/Providers/QwenTokenPlan/AliyunConsoleGatewayClient.swift#L159-L208)

## 依赖关系分析

```mermaid
graph LR
QwenTokenPlanProvider --> AliyunConsoleGatewayClient
QwenTokenPlanProvider --> QwenTokenPlanRegion
AliyunConsoleGatewayClient --> Foundation_URLSession
WebLoginSheet --> WebKit_WKWebView
WebLoginSheet --> WebKit_WKHTTPCookieStore
QwenTokenPlanProvider --> QuotaError
AliyunConsoleGatewayClient --> QuotaError
```

**图表来源**
- [QwenTokenPlanProvider.swift:68-95](file://Sources/QuotaCore/Providers/QwenTokenPlan/QwenTokenPlanProvider.swift#L68-L95)
- [AliyunConsoleGatewayClient.swift:27-84](file://Sources/QuotaCore/Providers/QwenTokenPlan/AliyunConsoleGatewayClient.swift#L27-L84)
- [WebLoginSheet.swift:54-134](file://App/Views/WebLoginSheet.swift#L54-L134)
- [QuotaProvider.swift:268-284](file://Sources/QuotaCore/QuotaProvider.swift#L268-L284)

**章节来源**
- [QwenTokenPlanProvider.swift:68-95](file://Sources/QuotaCore/Providers/QwenTokenPlan/QwenTokenPlanProvider.swift#L68-L95)
- [AliyunConsoleGatewayClient.swift:27-84](file://Sources/QuotaCore/Providers/QwenTokenPlan/AliyunConsoleGatewayClient.swift#L27-L84)
- [WebLoginSheet.swift:54-134](file://App/Views/WebLoginSheet.swift#L54-L134)
- [QuotaProvider.swift:268-284](file://Sources/QuotaCore/QuotaProvider.swift#L268-L284)

## 性能与健壮性考虑
- **并发请求**：Provider 并发调用多个接口，提升整体响应速度；
- **容错设计**：非关键接口失败不影响整体展示；
- **错误分类**：将未登录、未授权等错误分类，便于上层提示；
- **Cookie 校验**：可选的 Cookie 有效性校验避免捕获无效票据；
- **防抖机制**：同一张无效 Cookie 短时间内不再重复请求。

**章节来源**
- [QwenTokenPlanProvider.swift:76-95](file://Sources/QuotaCore/Providers/QwenTokenPlan/QwenTokenPlanProvider.swift#L76-L95)
- [AliyunConsoleGatewayClient.swift:159-208](file://Sources/QuotaCore/Providers/QwenTokenPlan/AliyunConsoleGatewayClient.swift#L159-L208)
- [WebLoginSheet.swift:147-177](file://App/Views/WebLoginSheet.swift#L147-L177)

## 故障排查指南
常见问题及处理方式：
- **Cookie 无效**：确认是否复制了完整的 `login_aliyunid_ticket` 值；
- **站点不匹配**：确认选择的站点与购买套餐时的站点一致；
- **会话过期**：重新登录或复制新的 Cookie；
- **权限不足**：当前账号无权访问该套餐，需更换账号或升级套餐；
- **响应解析失败**：检查网关返回的 JSON 结构是否符合预期。

**章节来源**
- [QwenTokenPlanProvider.swift:50-66](file://Sources/QuotaCore/Providers/QwenTokenPlan/QwenTokenPlanProvider.swift#L50-L66)
- [AliyunConsoleGatewayClient.swift:60-80](file://Sources/QuotaCore/Providers/QwenTokenPlan/AliyunConsoleGatewayClient.swift#L60-L80)
- [AliyunConsoleGatewayClient.swift:159-208](file://Sources/QuotaCore/Providers/QwenTokenPlan/AliyunConsoleGatewayClient.swift#L159-L208)

## 结论
通义千问 Token Plan 的 Cookie 认证方案通过复用百炼控制台网关，实现了无需官方 OpenAPI 的额度查询。项目提供了网页登录自动抓取 Cookie 的能力，并在网关客户端中实现了完善的会话过期检测和错误分类。虽然未实现后台自动刷新 Cookie，但通过用户交互引导更新，保证了系统的健壮性和易用性。对于需要集成类似方案的开发者，可以参考本项目的 Cookie 捕获、请求构造、错误处理等实现细节。