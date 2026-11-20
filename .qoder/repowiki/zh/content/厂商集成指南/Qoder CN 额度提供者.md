# Qoder CN 额度提供者

<cite>
**本文引用的文件**   
- [README.md](file://README.md)
- [QoderProvider.swift](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift)
- [QuotaProvider.swift](file://Sources/QuotaCore/QuotaProvider.swift)
- [QuotaFetcher.swift](file://Sources/QuotaCore/QuotaFetcher.swift)
- [ProviderRegistry.swift](file://Sources/QuotaCore/ProviderRegistry.swift)
- [ProviderCardView.swift](file://App/Views/ProviderCardView.swift)
- [ProviderSettingsCard.swift](file://App/Views/ProviderSettingsCard.swift)
- [QoderTests.swift](file://Tests/QuotaCoreTests/QoderTests.swift)
</cite>

## 目录
1. [简介](#简介)
2. [项目结构定位](#项目结构定位)
3. [核心组件总览](#核心组件总览)
4. [架构概览](#架构概览)
5. [Qoder CN 提供者详解](#qoder-cn-提供者详解)
6. [依赖关系分析](#依赖关系分析)
7. [性能与刷新特性](#性能与刷新特性)
8. [故障排查指南](#故障排查指南)
9. [结论](#结论)

## 简介
本文件聚焦于仓库中的 **Qoder CN 额度提供者**，说明它如何接入多厂商额度体系、如何获取凭据、如何调用内部接口、如何解析配额与余额，以及主应用和小组件如何使用该提供者。文档同时给出架构图、序列图、流程图和测试要点，帮助读者从整体到细节理解 Qoder CN 在系统中的位置和行为。

## 项目结构定位
Qoder CN 提供者属于 `Sources/QuotaCore` 下的多厂商 Provider 之一，位于 `Providers/Qoder/QoderProvider.swift`；它在注册表里与其他来源并列，由统一抓取器调度，并在设置界面和额度卡片中复用同一套 UI 逻辑。

```mermaid
graph TB
subgraph "核心模块"
Registry["ProviderRegistry<br/>所有额度来源"]
Fetcher["QuotaFetcher<br/>统一抓取器"]
Protocol["QuotaProvider<br/>Provider 协议"]
Qoder["QoderProvider<br/>Qoder CN 实现"]
end
subgraph "应用界面"
Settings["ProviderSettingsCard<br/>设置表单"]
Card["ProviderCardView<br/>额度卡片"]
end
Registry --> Fetcher
Fetcher --> Protocol
Protocol --> Qoder
Settings --> Protocol
Card --> Protocol
```

**图表来源**
- [ProviderRegistry.swift:6-12](file://Sources/QuotaCore/ProviderRegistry.swift#L6-L12)
- [QuotaFetcher.swift:5-25](file://Sources/QuotaCore/QuotaFetcher.swift#L5-L25)
- [QuotaProvider.swift:210-224](file://Sources/QuotaCore/QuotaProvider.swift#L210-L224)
- [QoderProvider.swift:15-43](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift#L15-L43)

**章节来源**
- [README.md:228-239](file://README.md#L228-L239)
- [ProviderRegistry.swift:6-12](file://Sources/QuotaCore/ProviderRegistry.swift#L6-L12)

## 核心组件总览
- `QuotaProvider`：定义所有额度来源的统一协议，包括元数据、凭据字段、快照抓取方法，以及错误类型。
- `ProviderDescriptor`：把 Provider 的静态能力包装成可传递的值类型，避免 existential metatype 问题。
- `ProviderRegistry`：集中声明已支持的 Provider，新增厂商只需追加一行。
- `QuotaFetcher`：负责加载凭据、校验完整性、并发抓取并产出小组件快照。
- `QoderProvider`：Qoder CN 的具体实现，处理 Cookie 鉴权、三个内部接口请求、配额与余额解析。
- `ProviderSettingsCard`：根据 `credentialFields` 动态生成设置表单，支持“登录获取”“测试连接”“打开控制台”。
- `ProviderCardView`：渲染额度窗口、主数字、余额、到期提示和错误信息。

**章节来源**
- [QuotaProvider.swift:3-14](file://Sources/QuotaCore/QuotaProvider.swift#L3-L14)
- [QuotaProvider.swift:16-62](file://Sources/QuotaCore/QuotaProvider.swift#L16-L62)
- [QuotaProvider.swift:64-109](file://Sources/QuotaCore/QuotaProvider.swift#L64-L109)
- [QuotaProvider.swift:111-152](file://Sources/QuotaCore/QuotaProvider.swift#L111-L152)
- [QuotaProvider.swift:154-208](file://Sources/QuotaCore/QuotaProvider.swift#L154-L208)
- [QuotaProvider.swift:210-261](file://Sources/QuotaCore/QuotaProvider.swift#L210-L261)
- [QuotaProvider.swift:263-294](file://Sources/QuotaCore/QuotaProvider.swift#L263-L294)
- [ProviderRegistry.swift:6-12](file://Sources/QuotaCore/ProviderRegistry.swift#L6-L12)
- [QuotaFetcher.swift:5-25](file://Sources/QuotaCore/QuotaFetcher.swift#L5-L25)
- [ProviderSettingsCard.swift:3-42](file://App/Views/ProviderSettingsCard.swift#L3-L42)
- [ProviderCardView.swift:3-28](file://App/Views/ProviderCardView.swift#L3-L28)

## 架构概览
Qoder CN 提供者遵循仓库的多厂商设计：Provider 只关心“凭据 → 网络请求 → 解析 → `QuotaSnapshot`”，UI 层不关心具体厂商差异。

```mermaid
sequenceDiagram
participant User as "用户"
participant Settings as "ProviderSettingsCard"
participant Fetcher as "QuotaFetcher"
participant Registry as "ProviderRegistry"
participant Qoder as "QoderProvider"
participant API as "qoder.com.cn 内部接口"
User->>Settings : 填写会话 Cookie / 点击“测试连接”
Settings->>Fetcher : fetch(provider)
Fetcher->>Registry : 读取 all 列表
Fetcher->>Qoder : fetchSnapshot(credential)
Qoder->>API : GET /api/v1/me
Qoder->>API : GET /api/v1/me/userplan
Qoder->>API : GET /api/v2/me/usages/big_model_credits
API-->>Qoder : JSON 响应
Qoder-->>Fetcher : QuotaSnapshot
Fetcher-->>Settings : 成功或错误
Settings-->>User : 显示测试结果或错误提示
```

**图表来源**
- [ProviderSettingsCard.swift:244-266](file://App/Views/ProviderSettingsCard.swift#L244-L266)
- [QuotaFetcher.swift:7-25](file://Sources/QuotaCore/QuotaFetcher.swift#L7-L25)
- [ProviderRegistry.swift:7-12](file://Sources/QuotaCore/ProviderRegistry.swift#L7-L12)
- [QoderProvider.swift:50-70](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift#L50-L70)

## Qoder CN 提供者详解

### 提供者元数据与凭据
Qoder CN 通过 `metadata` 暴露：
- 唯一 ID：`qoder`
- 厂商名：`Qoder CN`
- 套餐名：`Credits 用量`
- 控制台地址：用量页面
- 控制台提示：说明“登录获取”和手动粘贴两种方式
- 网页登录规格：指定登录页、登录后跳转页、Cookie 名、目标字段、提示语和会话校验函数

凭据字段只有一个 `cookie`，类型为敏感输入，用于承载 `qoder_session_cookie` 的值。

**章节来源**
- [QoderProvider.swift:15-43](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift#L15-L43)
- [QuotaProvider.swift:154-208](file://Sources/QuotaCore/QuotaProvider.swift#L154-L208)

### 抓取流程与并发请求
`fetchSnapshot` 会：
1. 校验凭据中是否存在 `cookie`，缺失则直接抛出 `missingCredential`。
2. 归一化 Cookie，允许用户只粘贴值。
3. 并发发起三个请求：
   - `/api/v1/me`：用户基本信息
   - `/api/v1/me/userplan`：当前订阅套餐、重置时间、到期时间
   - `/api/v2/me/usages/big_model_credits`：月度配额与附加资源包余额
4. 等待全部结果后交给 `makeSnapshot` 解析。

```mermaid
flowchart TD
Start(["进入 fetchSnapshot"]) --> CheckCookie["检查 cookie 是否为空"]
CheckCookie --> |为空| MissingErr["抛出 missingCredential"]
CheckCookie --> |存在| Normalize["归一化 Cookie"]
Normalize --> Parallel["并发请求用户信息、套餐、Credits"]
Parallel --> Parse["makeSnapshot 解析响应"]
Parse --> Snapshot["返回 QuotaSnapshot"]
MissingErr --> End(["结束"])
Snapshot --> End
```

**图表来源**
- [QoderProvider.swift:50-70](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift#L50-L70)
- [QoderProvider.swift:119-126](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift#L119-L126)
- [QoderProvider.swift:145-205](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift#L145-L205)

**章节来源**
- [QoderProvider.swift:50-70](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift#L50-L70)

### HTTP 请求与错误映射
Qoder CN 的请求使用 `URLSession.shared`，设置：
- 超时：20 秒
- Header：`Cookie`、`Accept`、`User-Agent`、`Origin`、`Referer`
- 状态码：
  - 2xx 正常
  - 401/403 视为会话失效
  - 其他 HTTP 状态转为网络错误
- JSON 解析失败时，如果响应体包含 HTML，也视为会话失效；否则报解码错误。

```mermaid
flowchart TD
Build["构造 URL 与 URLRequest"] --> Send["发送请求"]
Send --> Resp{"HTTP 状态码"}
Resp --> |2xx| Decode["解析 JSON"]
Resp --> |401/403| SessionExpired["抛出 sessionExpired"]
Resp --> |其他| NetworkErr["抛出 network"]
Decode --> ValidJSON{"是否合法 JSON"}
ValidJSON --> |是| Return["返回 Any"]
ValidJSON --> |否| IsHTML{"响应体是否 HTML"}
IsHTML --> |是| SessionExpired
IsHTML --> |否| DecodingErr["抛出 decoding"]
```

**图表来源**
- [QoderProvider.swift:74-115](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift#L74-L115)

**章节来源**
- [QoderProvider.swift:74-115](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift#L74-L115)

### 会话校验与 Cookie 归一化
- `validateSession` 用 `/api/v1/me` 验证 Cookie 是否真正有效，避免登录页提前下发的匿名 Cookie 被误判为登录成功。
- `normalizedCookie` 自动补全键名，用户只粘贴值也能工作。

**章节来源**
- [QoderProvider.swift:119-141](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift#L119-L141)

### 配额与余额解析
`makeSnapshot` 主要做三件事：
1. 从用户信息提取账户标签（昵称优先，邮箱兜底）。
2. 从套餐信息提取套餐档位名称、下次重置时间、到期时间。
3. 从 Credits 响应中提取：
   - 月度配额窗口：`plan_quota.quota_summary.used_value` 与 `limit_value`
   - 附加资源包余额：`resource_package_quota.quota_summary.remaining_value` 与 `limit_value`

若两者都为空，则抛出解码错误。最终产出 `QuotaSnapshot`，包含账户标签、套餐名、窗口列表、余额、到期时间和更新时间。

```mermaid
flowchart TD
Input["user / plan / credits"] --> Account["提取账户标签"]
Input --> Plan["提取套餐档位、重置时间、到期时间"]
Input --> Monthly["解析 plan_quota 月度窗口"]
Input --> Addon["解析 resource_package_quota 余额"]
Monthly --> Windows["构建 QuotaWindow"]
Addon --> Balance["构建 CreditBalance"]
Windows --> Check{"是否有窗口或余额"}
Check --> |否| Error["抛出 decoding"]
Check --> |是| Snapshot["组装 QuotaSnapshot"]
```

**图表来源**
- [QoderProvider.swift:145-205](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift#L145-L205)

**章节来源**
- [QoderProvider.swift:145-205](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift#L145-L205)

### 套餐档位显示名称
`displayName(forPlanTier:)` 将后端档位映射为中文展示名，例如社区版、专业版、高级版、旗舰版；未知档位会去掉前缀并首字母大写。

**章节来源**
- [QoderProvider.swift:207-221](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift#L207-L221)

### 在 Provider 体系中的位置
Qoder CN 通过 `ProviderRegistry.all` 注册，与其他 Provider 并列。抓取器会遍历注册表，按凭据完整性和启用状态筛选 Provider，再并发抓取。

```mermaid
classDiagram
class ProviderRegistry {
+all : [ProviderDescriptor]
+descriptor(for)
}
class ProviderDescriptor {
+metadata
+credentialFields
+id
+fetchSnapshot()
}
class QoderProvider {
+metadata
+credentialFields
+fetchSnapshot()
+validateSession()
+normalizedCookie()
+makeSnapshot()
+displayName()
}
ProviderRegistry --> ProviderDescriptor : "持有"
ProviderDescriptor --> QoderProvider : "封装 fetch"
```

**图表来源**
- [ProviderRegistry.swift:6-16](file://Sources/QuotaCore/ProviderRegistry.swift#L6-L16)
- [QuotaProvider.swift:226-261](file://Sources/QuotaCore/QuotaProvider.swift#L226-L261)
- [QoderProvider.swift:15-43](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift#L15-L43)

**章节来源**
- [ProviderRegistry.swift:6-16](file://Sources/QuotaCore/ProviderRegistry.swift#L6-L16)
- [QuotaProvider.swift:226-261](file://Sources/QuotaCore/QuotaProvider.swift#L226-L261)

## 依赖关系分析
Qoder CN 提供者的依赖链如下：
- 上层 UI：`ProviderSettingsCard`、`ProviderCardView`
- 核心协议：`QuotaProvider`、`ProviderMetadata`、`CredentialField`、`ProviderCredential`、`WebLoginSpec`、`QuotaError`
- 调度层：`QuotaFetcher`、`ProviderRegistry`
- 外部系统：`qoder.com.cn` 的内部接口

```mermaid
graph LR
Settings["ProviderSettingsCard"] --> Fetcher["QuotaFetcher"]
Card["ProviderCardView"] --> Fetcher
Fetcher --> Registry["ProviderRegistry"]
Registry --> Qoder["QoderProvider"]
Qoder --> API["qoder.com.cn 内部接口"]
Qoder --> Errors["QuotaError"]
```

**图表来源**
- [ProviderSettingsCard.swift:244-266](file://App/Views/ProviderSettingsCard.swift#L244-L266)
- [ProviderCardView.swift:3-28](file://App/Views/ProviderCardView.swift#L3-L28)
- [QuotaFetcher.swift:7-25](file://Sources/QuotaCore/QuotaFetcher.swift#L7-L25)
- [ProviderRegistry.swift:7-12](file://Sources/QuotaCore/ProviderRegistry.swift#L7-L12)
- [QoderProvider.swift:50-70](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift#L50-L70)

**章节来源**
- [ProviderSettingsCard.swift:3-42](file://App/Views/ProviderSettingsCard.swift#L3-L42)
- [ProviderCardView.swift:3-28](file://App/Views/ProviderCardView.swift#L3-L28)
- [QuotaFetcher.swift:5-25](file://Sources/QuotaCore/QuotaFetcher.swift#L5-L25)
- [ProviderRegistry.swift:6-12](file://Sources/QuotaCore/ProviderRegistry.swift#L6-L12)
- [QoderProvider.swift:15-43](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift#L15-L43)

## 性能与刷新特性
- Qoder CN 在一次快照抓取中并发请求三个接口，减少串行等待。
- 请求超时设为 20 秒，适合桌面工具场景。
- 会话失效时不会继续解析无效响应，而是尽早抛出明确错误。
- 主应用和小组件共用 `QuotaFetcher`，小组件不需要主应用运行即可刷新。
- 仓库 README 指出小组件刷新受系统调度限制，通常约 15 分钟一次；交互式刷新按钮不计入系统刷新预算。

**章节来源**
- [QoderProvider.swift:74-115](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift#L74-L115)
- [QuotaFetcher.swift:3-25](file://Sources/QuotaCore/QuotaFetcher.swift#L3-L25)
- [README.md:146-159](file://README.md#L146-L159)

## 故障排查指南

### 常见错误与含义
- `missingCredential`：未填写会话 Cookie。
- `sessionExpired`：401/403、返回 HTML 或 `/api/v1/me` 校验失败。
- `network`：网络异常或 HTTP 非 2xx。
- `decoding`：响应不是合法 JSON，或没有配额数据。
- `invalidCredential` / `api`：由协议定义的扩展错误类型，面向不同业务语义。

**章节来源**
- [QoderProvider.swift:58-60](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift#L58-L60)
- [QoderProvider.swift:95-114](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift#L95-L114)
- [QoderProvider.swift:194-196](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift#L194-L196)
- [QuotaProvider.swift:263-294](file://Sources/QuotaCore/QuotaProvider.swift#L263-L294)

### 会话失效时的处理建议
1. 在主应用设置卡片中点击“登录获取”，重新登录 Qoder CN。
2. 如果内嵌登录不可用，手动复制 `qoder_session_cookie` 的值并粘贴。
3. 点击“测试连接”，确认连接成功后再刷新额度概览。
4. 小组件会保留上次成功数据并显示更新时间；具体原因可在主应用卡片中看到。

**章节来源**
- [ProviderSettingsCard.swift:174-205](file://App/Views/ProviderSettingsCard.swift#L174-L205)
- [ProviderSettingsCard.swift:244-266](file://App/Views/ProviderSettingsCard.swift#L244-L266)
- [ProviderCardView.swift:142-160](file://App/Views/ProviderCardView.swift#L142-L160)
- [README.md:159-165](file://README.md#L159-L165)

### Cookie 粘贴问题
- 如果只粘贴值，`normalizedCookie` 会自动补上键名。
- 如果粘贴的是登录页匿名 Cookie，`validateSession` 会通过 `/api/v1/me` 拒绝。
- 如果服务端返回 HTML 而不是 JSON，会被当作会话失效。

**章节来源**
- [QoderProvider.swift:119-141](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift#L119-L141)
- [QoderProvider.swift:106-114](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift#L106-L114)

### 单元测试覆盖点
Qoder 测试覆盖了以下关键行为：
- 解析套餐配额与附加资源包
- 附加包余额进入小组件快照
- 套餐档位显示名称映射
- 缺少配额数据时报解码错误
- Cookie 归一化
- 缺少 Cookie 时在发请求前报错

**章节来源**
- [QoderTests.swift:4-12](file://Tests/QuotaCoreTests/QoderTests.swift#L4-L12)
- [QoderTests.swift:14-35](file://Tests/QuotaCoreTests/QoderTests.swift#L14-L35)
- [QoderTests.swift:37-46](file://Tests/QuotaCoreTests/QoderTests.swift#L37-L46)
- [QoderTests.swift:48-54](file://Tests/QuotaCoreTests/QoderTests.swift#L48-L54)
- [QoderTests.swift:56-70](file://Tests/QuotaCoreTests/QoderTests.swift#L56-L70)
- [QoderTests.swift:72-81](file://Tests/QuotaCoreTests/QoderTests.swift#L72-L81)
- [QoderTests.swift:83-99](file://Tests/QuotaCoreTests/QoderTests.swift#L83-L99)

## 结论
Qoder CN 额度提供者以统一的 `QuotaProvider` 协议接入系统，通过会话 Cookie 鉴权，并发拉取用户信息、套餐信息和 Credits 用量，最终输出标准化的 `QuotaSnapshot`。其优势在于：
- 与仓库多厂商架构一致，新增厂商无需改动 UI。
- 支持内嵌网页登录和手动粘贴两种凭据方式。
- 错误分类清晰，便于用户理解下一步操作。
- 测试覆盖解析、归一化、错误路径等关键分支。

对于使用者而言，只要正确配置 `qoder_session_cookie`，就能在主应用和小组件中看到 Qoder CN 的月度配额剩余、附加资源包余额、套餐档位和到期时间。