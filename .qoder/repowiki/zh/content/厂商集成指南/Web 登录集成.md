# Web 登录集成

<cite>
**本文引用的文件**   
- [QuotaProvider.swift](file://Sources/QuotaCore/QuotaProvider.swift)
- [WebLoginSheet.swift](file://App/Views/WebLoginSheet.swift)
- [ProviderSettingsCard.swift](file://App/Views/ProviderSettingsCard.swift)
- [QwenTokenPlanProvider.swift](file://Sources/QuotaCore/Providers/QwenTokenPlan/QwenTokenPlanProvider.swift)
- [QoderProvider.swift](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift)
</cite>

## 目录
1. [简介](#简介)
2. [项目结构](#项目结构)
3. [核心组件](#核心组件)
4. [架构总览](#架构总览)
5. [详细组件分析](#详细组件分析)
6. [依赖关系分析](#依赖关系分析)
7. [性能与行为特性](#性能与行为特性)
8. [故障排查指南](#故障排查指南)
9. [结论](#结论)
10. [附录：为新 Provider 配置 Web 登录的完整步骤](#附录为新-provider-配置-web-登录的完整步骤)

## 简介
本指南面向需要在新的额度来源（Provider）中启用“内嵌网页登录”的开发者。该能力通过 App 内嵌浏览器窗口引导用户完成厂商控制台登录，自动捕获目标 Cookie，并写入当前 Provider 的凭据字段，从而避免让用户手动打开开发者工具复制 Cookie。

关键要点：
- 使用 `WebLoginSpec` 描述一次 Web 登录流程：登录页、登录后跳转页、要抓取的 Cookie 名、写入的目标字段、提示语以及可选的 Cookie 校验回调。
- 设置界面会根据 Provider 元数据中的 `webLogin` 或 `webLoginResolver` 动态显示“登录获取”按钮。
- 若未提供 `validateCookie`，则捕获到同名且非空的 Cookie 即视为成功；若提供，则必须调用该回调确认会话有效后才采纳。
- Web 登录与手动凭据输入可并存：用户既可以在弹窗里自动抓取 Cookie，也可以继续手动粘贴 Cookie。

## 项目结构
本项目围绕“额度来源 Provider”组织代码，Web 登录相关逻辑分布在以下位置：
- 核心类型定义：`WebLoginSpec`、`ProviderMetadata`、`CredentialField`、`ProviderCredential` 等位于核心库。
- UI 层：内嵌登录弹窗和状态展示在 App 视图模块。
- Provider 实现：各厂商 Provider 在各自子目录下声明静态元数据和 Web 登录规格。

```mermaid
graph TB
subgraph "核心库"
QP["QuotaProvider.swift<br/>定义 WebLoginSpec / ProviderMetadata"]
end
subgraph "应用视图"
PSC["ProviderSettingsCard.swift<br/>设置卡片与登录入口"]
WLS["WebLoginSheet.swift<br/>内嵌登录弹窗与 Cookie 轮询"]
end
subgraph "Provider 实现"
QTP["QwenTokenPlanProvider.swift<br/>按站点切换登录 URL"]
QOD["QoderProvider.swift<br/>带 validateCookie 示例"]
end
QP --> PSC
QP --> WLS
PSC --> WLS
QTP --> QP
QOD --> QP
```

**图表来源**
- [QuotaProvider.swift:111-208](file://Sources/QuotaCore/QuotaProvider.swift#L111-L208)
- [ProviderSettingsCard.swift:172-205](file://App/Views/ProviderSettingsCard.swift#L172-L205)
- [WebLoginSheet.swift:8-52](file://App/Views/WebLoginSheet.swift#L8-L52)
- [QwenTokenPlanProvider.swift:8-48](file://Sources/QuotaCore/Providers/QwenTokenPlan/QwenTokenPlanProvider.swift#L8-L48)
- [QoderProvider.swift:16-34](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift#L16-L34)

**章节来源**
- [QuotaProvider.swift:111-208](file://Sources/QuotaCore/QuotaProvider.swift#L111-L208)
- [ProviderSettingsCard.swift:172-205](file://App/Views/ProviderSettingsCard.swift#L172-L205)
- [WebLoginSheet.swift:8-52](file://App/Views/WebLoginSheet.swift#L8-L52)
- [QwenTokenPlanProvider.swift:8-48](file://Sources/QuotaCore/Providers/QwenTokenPlan/QwenTokenPlanProvider.swift#L8-L48)
- [QoderProvider.swift:16-34](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift#L16-L34)

## 核心组件
本节聚焦与 Web 登录直接相关的核心类型和行为。

### WebLoginSpec：Web 登录规格
`WebLoginSpec` 是描述一次内嵌登录流程的数据结构，包含以下属性：
- `url`：用于引导用户登录的页面地址。通常是厂商控制台的登录页。
- `postLoginURL`：登录成功后需要跳转的业务页面。某些厂商只在业务域名下才下发会话 Cookie，因此需要再访问一次业务页。
- `cookieName`：要捕获的 Cookie 名称。
- `targetFieldID`：捕获到的 Cookie 值将写入 Provider 凭据字典中的哪个字段键。
- `hint`：弹窗中向用户展示的提示语，说明登录后会发生什么。
- `validateCookie`：可选回调，用于验证候选 Cookie 是否真的能鉴权。未提供时，捕获到同名且非空 Cookie 即视为成功。

```mermaid
classDiagram
class WebLoginSpec {
+url : URL
+postLoginURL : URL?
+cookieName : String
+targetFieldID : String
+hint : String
+validateCookie(raw) async Bool?
}
```

**图表来源**
- [QuotaProvider.swift:111-152](file://Sources/QuotaCore/QuotaProvider.swift#L111-L152)

**章节来源**
- [QuotaProvider.swift:111-152](file://Sources/QuotaCore/QuotaProvider.swift#L111-L152)

### ProviderMetadata：Provider 元数据与 Web 登录入口
`ProviderMetadata` 暴露两个与 Web 登录相关的字段：
- `webLogin`：静态的 Web 登录规格。
- `webLoginResolver`：根据当前凭据动态解析 Web 登录规格。例如当登录域名随站点变化时，可用 resolver 返回不同 `WebLoginSpec`。

同时提供方法：
- `webLogin(for:)`：优先使用 resolver 计算结果，否则回退到静态 `webLogin`。

```mermaid
classDiagram
class ProviderMetadata {
+webLogin : WebLoginSpec?
+webLoginResolver(credential) WebLoginSpec?
+webLogin(for credential) WebLoginSpec?
}
```

**图表来源**
- [QuotaProvider.swift:154-208](file://Sources/QuotaCore/QuotaProvider.swift#L154-L208)

**章节来源**
- [QuotaProvider.swift:154-208](file://Sources/QuotaCore/QuotaProvider.swift#L154-L208)

### 设置卡片：登录入口与凭据保存
`ProviderSettingsCard` 负责：
- 根据 `metadata.webLogin(for: credential)` 判断是否显示“登录获取”按钮。
- 点击后弹出 `WebLoginSheet`。
- 捕获到 Cookie 后，将其写入 `credential[spec.targetFieldID]`，并补全默认字段、持久化存储，然后触发连接测试。

```mermaid
sequenceDiagram
participant User as "用户"
participant Card as "ProviderSettingsCard"
participant Sheet as "WebLoginSheet"
participant Store as "凭据存储"
User->>Card : 点击“登录获取”
Card->>Sheet : 打开内嵌登录弹窗
Sheet-->>Card : onCaptured(cookieValue)
Card->>Store : 写入 targetFieldID 对应的 Cookie
Card->>Card : 补全默认字段并持久化
Card->>Card : 运行连接测试
```

**图表来源**
- [ProviderSettingsCard.swift:172-205](file://App/Views/ProviderSettingsCard.swift#L172-L205)

**章节来源**
- [ProviderSettingsCard.swift:172-205](file://App/Views/ProviderSettingsCard.swift#L172-L205)

## 架构总览
下图展示从用户点击“登录获取”到凭据落盘、再到连接测试的完整流程。

```mermaid
sequenceDiagram
participant UI as "ProviderSettingsCard"
participant WS as "WebLoginSheet"
participant WK as "WKWebView"
participant CS as "CookieStore"
participant PS as "ProviderSettingsCard"
participant PD as "ProviderDescriptor"
UI->>WS : 打开 WebLoginSheet(spec)
WS->>WK : 加载 spec.url
WS->>CS : 注册 Cookie 观察者并开始轮询
CS-->>WS : 发现 cookieName 非空
WS->>WS : shouldCapture(value)
alt 需要校验
WS->>WS : validateCookie(value)
WS-->>WS : 返回是否有效
end
WS-->>PS : onCaptured(value)
PS->>PS : credential[targetFieldID] = value
PS->>PS : resolvingDefaults()
PS->>PD : fetchSnapshot(credential)
PD-->>PS : 返回额度快照或错误
```

**图表来源**
- [ProviderSettingsCard.swift:172-205](file://App/Views/ProviderSettingsCard.swift#L172-L205)
- [WebLoginSheet.swift:60-134](file://App/Views/WebLoginSheet.swift#L60-L134)
- [WebLoginSheet.swift:151-185](file://App/Views/WebLoginSheet.swift#L151-L185)

## 详细组件分析

### WebLoginSpec 配置方法
- `url`：填写厂商控制台登录页地址。例如通义千问百炼控制台的中国站和国际站分别对应不同的登录页。
- `postLoginURL`：如果厂商只在业务控制台域名下发会话 Cookie，则需要填写业务控制台地址，让系统登录后再跳转一次业务页。
- `cookieName`：填写要捕获的 Cookie 名称。例如阿里云百炼控制台为 `login_aliyunid_ticket`，Qoder CN 为 `qoder_session_cookie`。
- `targetFieldID`：填写 Provider 凭据字段 ID。通常与 `CredentialField.id` 一致，例如 `"cookie"`。
- `hint`：提示用户在弹窗中完成登录，并说明后续会自动取凭据。
- `validateCookie`：可选。若厂商会在登录页先下发同名但无效的 Cookie，建议提供校验回调，用最小接口确认会话有效后再采纳。

参考实现：
- 通义千问 Token Plan：按站点选择登录 URL，并在登录后跳转到控制台以拿到会话票据。
- Qoder CN：提供 `validateCookie`，调用 `/api/v1/me` 确认会话有效。

**章节来源**
- [QwenTokenPlanProvider.swift:31-48](file://Sources/QuotaCore/Providers/QwenTokenPlan/QwenTokenPlanProvider.swift#L31-L48)
- [QoderProvider.swift:27-34](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift#L27-L34)
- [QuotaProvider.swift:111-152](file://Sources/QuotaCore/QuotaProvider.swift#L111-L152)

### validateCookie 回调函数实现
`validateCookie` 是一个异步闭包，接收候选 Cookie 原始字符串，返回布尔值表示是否有效。典型实现方式：
- 使用 Provider 自己的轻量接口（如查询当前用户信息）携带该 Cookie 发起请求。
- 若返回 2xx 且响应体合法，则认为会话有效；否则认为无效。
- 注意处理网络异常、非 JSON 响应、401/403 等场景，统一视为无效。

Qoder CN 的实现思路：
- 提供一个 `validateSession(cookie:)` 方法，内部复用已有的 HTTP 请求封装。
- 调用 `/api/v1/me`，若成功则返回 true，否则 false。
- 在 `WebLoginSpec` 中将该方法作为 `validateCookie` 传入。

```mermaid
flowchart TD
Start(["收到候选 Cookie"]) --> CheckEmpty{"Cookie 是否为空?"}
CheckEmpty --> |是| ReturnFalse["返回 false"]
CheckEmpty --> |否| CallAPI["调用轻量接口<br/>携带 Cookie"]
CallAPI --> ResponseOK{"HTTP 2xx 且响应合法?"}
ResponseOK --> |是| ReturnTrue["返回 true"]
ResponseOK --> |否| ReturnFalse
```

**图表来源**
- [QoderProvider.swift:128-141](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift#L128-L141)

**章节来源**
- [QoderProvider.swift:128-141](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift#L128-L141)

### Web 登录弹窗与 Cookie 捕获流程
`WebLoginSheet` 的核心行为：
- 使用 `WKWebView` 加载 `spec.url`。
- 使用 `WKHTTPCookieStoreObserver` 监听 Cookie 变化，并结合定时器轮询。
- 记录初始 Cookie 值，区分“新下发的票”和“旧票”。
- 若检测到登录页路径（包含 login/auth），标记已见过登录页；离开登录页进入业务页后，允许捕获旧票。
- 若配置了 `postLoginURL`，则在业务页加载完成后，若尚未到达目标地址，则主动跳转到 `postLoginURL`。
- 若配置了 `validateCookie`，则在捕获前调用该回调进行服务端校验。
- 捕获成功后回调 `onCaptured`，由上层写入凭据并关闭弹窗。

```mermaid
flowchart TD
Open(["打开弹窗"]) --> LoadURL["加载 spec.url"]
LoadURL --> Watch["注册 Cookie 观察者"]
Watch --> Poll["轮询 Cookie"]
Poll --> Found{"找到 cookieName 且非空?"}
Found --> |否| Poll
Found --> |是| ShouldCap{"shouldCapture(value)"}
ShouldCap --> |否| Poll
ShouldCap --> |是| Validate{"有 validateCookie ?"}
Validate --> |否| Capture["捕获并回调 onCaptured"]
Validate --> |是| ServerCheck["调用 validateCookie(value)"]
ServerCheck --> Valid{"有效?"}
Valid --> |是| Capture
Valid --> |否| WaitNew["等待新票或提示重新登录"]
Capture --> Done(["完成"])
```

**图表来源**
- [WebLoginSheet.swift:60-134](file://App/Views/WebLoginSheet.swift#L60-L134)
- [WebLoginSheet.swift:136-185](file://App/Views/WebLoginSheet.swift#L136-L185)
- [WebLoginSheet.swift:200-228](file://App/Views/WebLoginSheet.swift#L200-L228)

**章节来源**
- [WebLoginSheet.swift:60-134](file://App/Views/WebLoginSheet.swift#L60-L134)
- [WebLoginSheet.swift:136-185](file://App/Views/WebLoginSheet.swift#L136-L185)
- [WebLoginSheet.swift:200-228](file://App/Views/WebLoginSheet.swift#L200-L228)

### 登录页面定制与 Cookie 自动捕获
- 登录页面由 `spec.url` 决定，通常为厂商控制台登录页。
- 若厂商登录后会跳转到业务控制台，应设置 `postLoginURL`，确保会话 Cookie 被正确下发。
- Cookie 自动捕获基于 `cookieName`，无需用户手动复制。
- 捕获后的值写入 `targetFieldID` 对应的凭据字段，随后由 Provider 的请求逻辑使用该 Cookie。

参考实现：
- 通义千问：根据站点选择登录 URL，并在登录后跳转到控制台。
- Qoder CN：登录后跳转到用量页，捕获 `qoder_session_cookie`。

**章节来源**
- [QwenTokenPlanProvider.swift:31-48](file://Sources/QuotaCore/Providers/QwenTokenPlan/QwenTokenPlanProvider.swift#L31-L48)
- [QoderProvider.swift:27-34](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift#L27-L34)

### Web 登录与手动凭据输入的切换逻辑
- 若 Provider 提供了 `webLogin` 或 `webLoginResolver`，设置卡片会显示“登录获取”按钮。
- 用户可选择：
  - 点击“登录获取”，在弹窗中完成登录并自动捕获 Cookie。
  - 不点击“登录获取”，直接在表单中手动粘贴 Cookie。
- 两者互不影响：Web 登录只是快速填充 `targetFieldID` 对应字段的方式之一。
- 捕获 Cookie 后，设置卡片会补全默认字段并立即运行连接测试，帮助用户确认凭据有效。

**章节来源**
- [ProviderSettingsCard.swift:172-205](file://App/Views/ProviderSettingsCard.swift#L172-L205)

## 依赖关系分析
Web 登录功能的依赖关系如下：
- `ProviderSettingsCard` 依赖 `ProviderMetadata.webLogin(for:)` 决定是否显示登录入口。
- `WebLoginSheet` 依赖 `WebLoginSpec` 提供的登录 URL、Cookie 名、目标字段和校验回调。
- Provider 实现类（如 QwenTokenPlanProvider、QoderProvider）负责提供正确的 `WebLoginSpec`。

```mermaid
graph LR
PSC["ProviderSettingsCard"] --> PM["ProviderMetadata.webLogin(for:)"]
PSC --> WLS["WebLoginSheet"]
WLS --> WLSpec["WebLoginSpec"]
QTP["QwenTokenPlanProvider"] --> WLSpec
QOD["QoderProvider"] --> WLSpec
```

**图表来源**
- [ProviderSettingsCard.swift:21-26](file://App/Views/ProviderSettingsCard.swift#L21-L26)
- [ProviderSettingsCard.swift:172-205](file://App/Views/ProviderSettingsCard.swift#L172-L205)
- [WebLoginSheet.swift:8-19](file://App/Views/WebLoginSheet.swift#L8-L19)
- [QwenTokenPlanProvider.swift:8-48](file://Sources/QuotaCore/Providers/QwenTokenPlan/QwenTokenPlanProvider.swift#L8-L48)
- [QoderProvider.swift:16-34](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift#L16-L34)

**章节来源**
- [ProviderSettingsCard.swift:21-26](file://App/Views/ProviderSettingsCard.swift#L21-L26)
- [ProviderSettingsCard.swift:172-205](file://App/Views/ProviderSettingsCard.swift#L172-L205)
- [WebLoginSheet.swift:8-19](file://App/Views/WebLoginSheet.swift#L8-L19)
- [QwenTokenPlanProvider.swift:8-48](file://Sources/QuotaCore/Providers/QwenTokenPlan/QwenTokenPlanProvider.swift#L8-L48)
- [QoderProvider.swift:16-34](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift#L16-L34)

## 性能与行为特性
- Cookie 轮询间隔约为 1 秒，避免频繁 IO。
- 使用 `WKHTTPCookieStoreObserver` 在 Cookie 变化时立即检查，减少等待时间。
- 对同一张无效 Cookie 在 30 秒内重复校验会被抑制，避免频繁调用服务端。
- 使用默认 `websiteDataStore`，使登录态在 App 内持久化，下次无需重新登录。
- 若未提供 `validateCookie`，捕获到同名且非空 Cookie 即视为成功，减少额外网络开销。

**章节来源**
- [WebLoginSheet.swift:117-134](file://App/Views/WebLoginSheet.swift#L117-L134)
- [WebLoginSheet.swift:157-176](file://App/Views/WebLoginSheet.swift#L157-L176)
- [WebLoginSheet.swift:60-74](file://App/Views/WebLoginSheet.swift#L60-L74)

## 故障排查指南
常见问题及处理建议：
- 捕获到无效 Cookie：
  - 检查是否设置了 `validateCookie`。若厂商会在登录页先下发同名匿名 Cookie，务必提供校验回调。
  - 查看提示文案，确认是否在业务页加载后才下发票据。必要时设置 `postLoginURL`。
- 登录域与站点不一致：
  - 对于多站点厂商（如中国站与国际站），使用 `webLoginResolver` 根据当前站点返回正确的登录 URL。
- 会话过期：
  - 若 API 返回 401/403 或 HTML 响应，视为会话失效。请重新执行 Web 登录或手动更新 Cookie。
- 无法捕获 Cookie：
  - 确认 `cookieName` 与厂商实际下发的 Cookie 名称一致。
  - 确认 `targetFieldID` 与 Provider 的 `CredentialField.id` 一致。

**章节来源**
- [QoderProvider.swift:95-114](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift#L95-L114)
- [QoderProvider.swift:128-141](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift#L128-L141)
- [WebLoginSheet.swift:136-185](file://App/Views/WebLoginSheet.swift#L136-L185)

## 结论
通过 `WebLoginSpec` 与 `WebLoginSheet`，项目为多个 Provider 提供了统一的内嵌网页登录体验。开发者只需在 Provider 元数据中声明登录 URL、目标 Cookie、目标字段和可选的校验回调，即可让用户在 App 内完成登录并自动捕获凭据。该方案避免了手动复制 Cookie 的繁琐操作，同时保留了手动输入的能力，兼顾易用性与灵活性。

## 附录：为新 Provider 配置 Web 登录的完整步骤
以下步骤适用于新增一个支持 Web 登录的 Provider：

1. 定义 Provider 的凭据字段：
   - 至少包含一个用于存放 Cookie 的字段，类型为敏感输入。
   - 字段 ID 应与后续 `targetFieldID` 一致。

2. 在 Provider 元数据中声明 `webLogin` 或 `webLoginResolver`：
   - 若登录 URL 固定，直接设置 `webLogin`。
   - 若登录 URL 随站点或凭据变化，使用 `webLoginResolver` 动态返回 `WebLoginSpec`。

3. 构造 `WebLoginSpec`：
   - 设置 `url` 为登录页地址。
   - 若登录后需跳转到业务控制台，设置 `postLoginURL`。
   - 设置 `cookieName` 为目标 Cookie 名称。
   - 设置 `targetFieldID` 为凭据字段 ID。
   - 设置 `hint` 为用户提示。
   - 若厂商会在登录页先下发同名无效 Cookie，提供 `validateCookie` 回调。

4. 实现 `validateCookie`（可选）：
   - 使用 Provider 的轻量接口携带 Cookie 发起请求。
   - 若返回 2xx 且响应合法，返回 true；否则返回 false。

5. 验证设置卡片行为：
   - 确认设置卡片显示“登录获取”按钮。
   - 点击后弹出内嵌登录弹窗，登录后自动捕获 Cookie 并写入凭据。
   - 捕获后自动运行连接测试，确认凭据有效。

参考实现：
- 通义千问 Token Plan：按站点切换登录 URL，并在登录后跳转到控制台。
- Qoder CN：提供 `validateCookie`，调用 `/api/v1/me` 确认会话有效。

**章节来源**
- [QwenTokenPlanProvider.swift:8-48](file://Sources/QuotaCore/Providers/QwenTokenPlan/QwenTokenPlanProvider.swift#L8-L48)
- [QoderProvider.swift:16-34](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift#L16-L34)
- [ProviderSettingsCard.swift:172-205](file://App/Views/ProviderSettingsCard.swift#L172-L205)