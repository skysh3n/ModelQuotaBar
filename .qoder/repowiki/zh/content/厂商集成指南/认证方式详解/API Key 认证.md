# API Key 认证

<cite>
**本文引用的文件**   
- [DeepSeekProvider.swift](file://Sources/QuotaCore/Providers/DeepSeek/DeepSeekProvider.swift)
- [CredentialStore.swift](file://Sources/QuotaCore/Support/CredentialStore.swift)
- [AppSettings.swift](file://Sources/QuotaCore/AppSettings.swift)
- [DeepSeekTests.swift](file://Tests/QuotaCoreTests/DeepSeekTests.swift)
</cite>

## 目录
1. [简介](#简介)
2. [项目结构](#项目结构)
3. [核心组件](#核心组件)
4. [架构总览](#架构总览)
5. [详细组件分析](#详细组件分析)
6. [依赖关系分析](#依赖关系分析)
7. [性能与可靠性](#性能与可靠性)
8. [故障排查指南](#故障排查指南)
9. [结论](#结论)
10. [附录：API Key 安全最佳实践](#附录api-key-安全最佳实践)

## 简介
本文围绕 DeepSeek 的 API Key 认证进行完整说明，包括密钥的生成、配置、使用方式，以及在 HTTP 请求头中如何设置 Authorization。文档以仓库中的 DeepSeekProvider 实现为依据，解释密钥校验、网络请求、错误处理与凭据存储机制，并给出面向生产的安全建议。

## 项目结构
本项目采用按功能域组织的方式，DeepSeek 相关的认证逻辑集中在 Provider 层，凭据持久化在 Support 层的 CredentialStore，应用级开关与启用列表由 AppSettings 管理。测试用例覆盖余额解析、缺失密钥、非法 JSON 等关键路径。

```mermaid
graph TB
subgraph "Provider 层"
DS["DeepSeekProvider<br/>Bearer 鉴权 + 余额解析"]
end
subgraph "支撑层"
CS["CredentialStore<br/>凭据文件读写"]
AS["AppSettings<br/>启用 Provider 列表"]
end
subgraph "测试"
DST["DeepSeekTests<br/>余额解析与错误分支"]
end
DS --> CS
AS --> DS
DST --> DS
```

**图表来源**
- [DeepSeekProvider.swift:9-28](file://Sources/QuotaCore/Providers/DeepSeek/DeepSeekProvider.swift#L9-L28)
- [CredentialStore.swift:13-18](file://Sources/QuotaCore/Support/CredentialStore.swift#L13-L18)
- [AppSettings.swift:10-35](file://Sources/QuotaCore/AppSettings.swift#L10-L35)
- [DeepSeekTests.swift:4-14](file://Tests/QuotaCoreTests/DeepSeekTests.swift#L4-L14)

**章节来源**
- [DeepSeekProvider.swift:1-116](file://Sources/QuotaCore/Providers/DeepSeek/DeepSeekProvider.swift#L1-L116)
- [CredentialStore.swift:1-118](file://Sources/QuotaCore/Support/CredentialStore.swift#L1-L118)
- [AppSettings.swift:1-91](file://Sources/QuotaCore/AppSettings.swift#L1-L91)
- [DeepSeekTests.swift:1-118](file://Tests/QuotaCoreTests/DeepSeekTests.swift#L1-L118)

## 核心组件
- DeepSeekProvider：定义 DeepSeek 的元数据、凭证字段、余额查询端点、Bearer 鉴权、HTTP 状态码处理与余额响应解析。
- CredentialStore：负责凭据的加载、保存、迁移与权限控制；不使用钥匙串以避免每次构建签名变化导致的系统弹窗问题。
- AppSettings：维护启用的 Provider 列表，并在初始化时合并本地、共享容器与已有凭据的来源，避免主界面与小组件显示不一致。
- DeepSeekTests：覆盖余额解析、币种优先级、is_available 透传、字符串金额解析、缺失密钥报错、非法 JSON 报错等场景。

**章节来源**
- [DeepSeekProvider.swift:9-28](file://Sources/QuotaCore/Providers/DeepSeek/DeepSeekProvider.swift#L9-L28)
- [CredentialStore.swift:13-18](file://Sources/QuotaCore/Support/CredentialStore.swift#L13-L18)
- [AppSettings.swift:10-35](file://Sources/QuotaCore/AppSettings.swift#L10-L35)
- [DeepSeekTests.swift:4-14](file://Tests/QuotaCoreTests/DeepSeekTests.swift#L4-L14)

## 架构总览
DeepSeek 的 API Key 认证流程如下：
- 用户通过控制台创建 API Key（形如 sk-…）。
- 应用将 API Key 作为 ProviderCredential 保存到共享容器的 credentials.json。
- 发起余额查询时，DeepSeekProvider 从凭据中取出 apiKey，构造 Authorization: Bearer <apiKey> 请求头。
- 根据 HTTP 状态码区分成功、鉴权失败与其他网络错误。
- 成功时解析余额响应，优先选择人民币币种，输出 QuotaSnapshot.balance。

```mermaid
sequenceDiagram
participant UI as "界面/调度器"
participant DS as "DeepSeekProvider"
participant CS as "CredentialStore"
participant Net as "URLSession"
participant API as "DeepSeek 余额接口"
UI->>CS : 读取 Provider 凭据
CS-->>UI : ProviderCredential(apiKey)
UI->>DS : fetchSnapshot(credential)
DS->>DS : 校验 apiKey 是否存在
DS->>Net : GET /user/balance<br/>Authorization : Bearer <apiKey>
Net-->>DS : HTTP 响应
DS->>DS : 状态码判断与错误映射
DS->>DS : 解析余额 JSON
DS-->>UI : QuotaSnapshot(balance, isAvailable)
```

**图表来源**
- [DeepSeekProvider.swift:29-66](file://Sources/QuotaCore/Providers/DeepSeek/DeepSeekProvider.swift#L29-L66)
- [CredentialStore.swift:68-78](file://Sources/QuotaCore/Support/CredentialStore.swift#L68-L78)

## 详细组件分析

### DeepSeekProvider：API Key 认证与余额解析
- 元数据与凭证字段：
  - 提供 ProviderID、供应商名称、计划类型、控制台链接与提示。
  - 声明一个名为 apiKey 的 secret 类型凭证字段，用于接收用户输入的 API Key。
- 端点与鉴权：
  - 目标端点为 https://api.deepseek.com/user/balance。
  - 使用 URLSession 发起 GET 请求，设置超时时间为 15 秒。
  - 在请求头中设置 Authorization: Bearer <apiKey>。
- 错误处理：
  - 缺少 apiKey 时抛出 missingCredential。
  - 401/403 返回 invalidCredential，提示检查密钥是否复制完整。
  - 其他非 2xx 状态码统一映射为 network 错误。
- 响应解析：
  - 解析 is_available 与 balance_infos。
  - 优先选择 currency 为 CNY 的记录，否则回退到唯一币种。
  - total_balance 是字符串形式，需转换为 Double。
  - 输出 QuotaSnapshot，包含 isAvailable、balance（remaining、unit）与 updatedAt。

```mermaid
flowchart TD
Start(["进入 fetchSnapshot"]) --> CheckKey["校验 apiKey 是否存在"]
CheckKey --> |不存在| ThrowMissing["抛出 missingCredential"]
CheckKey --> |存在| BuildReq["构造请求<br/>Authorization: Bearer <apiKey>"]
BuildReq --> Send["发送 HTTP GET 请求"]
Send --> Resp{"HTTP 状态码"}
Resp --> |2xx| Parse["解析 JSON 余额响应"]
Resp --> |401/403| ThrowAuth["抛出 invalidCredential"]
Resp --> |其他| ThrowNet["抛出 network 错误"]
Parse --> SelectCNY["优先选择 CNY 币种"]
SelectCNY --> BuildSnap["构建 QuotaSnapshot"]
BuildSnap --> End(["返回快照"])
```

**图表来源**
- [DeepSeekProvider.swift:29-94](file://Sources/QuotaCore/Providers/DeepSeek/DeepSeekProvider.swift#L29-L94)

**章节来源**
- [DeepSeekProvider.swift:9-28](file://Sources/QuotaCore/Providers/DeepSeek/DeepSeekProvider.swift#L9-L28)
- [DeepSeekProvider.swift:29-66](file://Sources/QuotaCore/Providers/DeepSeek/DeepSeekProvider.swift#L29-L66)
- [DeepSeekProvider.swift:70-94](file://Sources/QuotaCore/Providers/DeepSeek/DeepSeekProvider.swift#L70-L94)

### CredentialStore：凭据存储与安全
- 存储位置：
  - 使用共享容器下的 credentials.json，主应用与小组件均可访问。
  - 支持从旧版 Application Support 目录迁移，迁移成功后删除旧文件。
- 写入策略：
  - 原子写入并设置 .completeFileProtection。
  - 写完后设置 POSIX 权限为 0o600，仅属主可读写。
- 读取策略：
  - 先尝试从共享容器读取，失败则回退到旧位置并尝试迁移。
  - 若仍不可读，返回空字典，不中断进程。
- 操作接口：
  - loadAll/loadCredential/save/delete 提供按 ProviderID 维度的凭据管理。

```mermaid
classDiagram
class CredentialStore {
+loadAll(fileURL, legacyURL) [String : [String : String]]
+persist(all, fileURL) void
+loadCredential(providerID) ProviderCredential
+save(credential, providerID) void
+delete(providerID) void
}
```

**图表来源**
- [CredentialStore.swift:13-18](file://Sources/QuotaCore/Support/CredentialStore.swift#L13-L18)
- [CredentialStore.swift:34-66](file://Sources/QuotaCore/Support/CredentialStore.swift#L34-L66)
- [CredentialStore.swift:68-108](file://Sources/QuotaCore/Support/CredentialStore.swift#L68-L108)

**章节来源**
- [CredentialStore.swift:1-118](file://Sources/QuotaCore/Support/CredentialStore.swift#L1-L118)

### AppSettings：启用 Provider 与凭据完整性
- 初始化逻辑会合并 UserDefaults、共享容器与已有凭据的 Provider 列表，确保主界面与小组件一致。
- 已启用 Provider 的判定不仅看开关，还会结合 CredentialStore 中该 Provider 的凭据是否完整。
- 切换启用状态不会删除凭据，避免用户频繁重新登录。

**章节来源**
- [AppSettings.swift:10-35](file://Sources/QuotaCore/AppSettings.swift#L10-L35)
- [AppSettings.swift:43-64](file://Sources/QuotaCore/AppSettings.swift#L43-L64)
- [AppSettings.swift:75-89](file://Sources/QuotaCore/AppSettings.swift#L75-L89)

### 测试覆盖：认证与解析的关键路径
- 缺失 API Key：在发请求前即抛出 missingCredential，确保快速失败。
- 非法 JSON：解析阶段抛出 decoding 错误。
- 币种优先级：当同时存在 USD 与 CNY 时，优先展示 CNY。
- 字符串金额：total_balance 为字符串，需正确解析为 Double。
- is_available：保持原始值透传到快照。

**章节来源**
- [DeepSeekTests.swift:70-96](file://Tests/QuotaCoreTests/DeepSeekTests.swift#L70-L96)
- [DeepSeekTests.swift:16-68](file://Tests/QuotaCoreTests/DeepSeekTests.swift#L16-L68)

## 依赖关系分析
- DeepSeekProvider 依赖 Foundation 的网络与 JSON 解码能力。
- DeepSeekProvider 通过 ProviderCredential 获取 apiKey，并由 CredentialStore 提供持久化。
- AppSettings 依赖 ProviderRegistry 与 CredentialStore，决定哪些 Provider 被启用。
- 测试直接调用 DeepSeekProvider 的静态方法，验证解析与错误分支。

```mermaid
graph LR
DS["DeepSeekProvider"] --> Cred["ProviderCredential"]
DS --> Store["CredentialStore"]
AS["AppSettings"] --> DS
AS --> Store
Tests["DeepSeekTests"] --> DS
```

**图表来源**
- [DeepSeekProvider.swift:19-28](file://Sources/QuotaCore/Providers/DeepSeek/DeepSeekProvider.swift#L19-L28)
- [CredentialStore.swift:68-78](file://Sources/QuotaCore/Support/CredentialStore.swift#L68-L78)
- [AppSettings.swift:24-35](file://Sources/QuotaCore/AppSettings.swift#L24-L35)
- [DeepSeekTests.swift:70-96](file://Tests/QuotaCoreTests/DeepSeekTests.swift#L70-L96)

**章节来源**
- [DeepSeekProvider.swift:1-116](file://Sources/QuotaCore/Providers/DeepSeek/DeepSeekProvider.swift#L1-L116)
- [CredentialStore.swift:1-118](file://Sources/QuotaCore/Support/CredentialStore.swift#L1-L118)
- [AppSettings.swift:1-91](file://Sources/QuotaCore/AppSettings.swift#L1-L91)
- [DeepSeekTests.swift:1-118](file://Tests/QuotaCoreTests/DeepSeekTests.swift#L1-L118)

## 性能与可靠性
- 网络超时：请求超时设置为 15 秒，避免长时间阻塞。
- 错误分类：将鉴权失败与通用网络错误区分，便于上层提示与重试策略。
- 解析健壮性：对 total_balance 字符串进行转换，并对缺失字段进行明确报错。
- 并发与缓存：本 Provider 未实现本地缓存，刷新行为由上层调度与 AppEnvironment/QuotaStore 控制（不在本文范围）。

[本节为通用指导，不直接分析具体文件]

## 故障排查指南
- 401/403 错误：
  - 现象：API Key 被拒绝。
  - 原因：密钥无效或未复制完整。
  - 处理：检查 DeepSeek 控制台生成的 API Key，确认 Authorization 头格式为 Bearer <apiKey>。
- 缺失 API Key：
  - 现象：在发起请求前即报错。
  - 原因：ProviderCredential 中未包含 apiKey。
  - 处理：在设置界面填写 API Key 并保存至 CredentialStore。
- 非法 JSON：
  - 现象：解析阶段抛出 decoding 错误。
  - 原因：服务端返回非预期格式或网络异常导致响应体损坏。
  - 处理：检查网络连通性与服务端状态，必要时增加重试与降级逻辑。

**章节来源**
- [DeepSeekProvider.swift:38-66](file://Sources/QuotaCore/Providers/DeepSeek/DeepSeekProvider.swift#L38-L66)
- [DeepSeekTests.swift:70-96](file://Tests/QuotaCoreTests/DeepSeekTests.swift#L70-L96)

## 结论
DeepSeek 的 API Key 认证在本项目中以 Bearer Token 的形式实现，位于 DeepSeekProvider 的请求构造阶段。凭据通过 CredentialStore 持久化到共享容器，避免钥匙串因签名变化带来的交互问题。AppSettings 保证启用的 Provider 与凭据完整性一致。测试覆盖了缺失密钥、鉴权失败、非法 JSON 与币种优先级等关键路径，确保认证与解析的稳定性。

[本节为总结性内容，不直接分析具体文件]

## 附录：API Key 安全最佳实践
- 生成与获取：
  - 在 DeepSeek 平台控制台创建 API Key，形如 sk-…，仅用于查询余额，不用于模型调用。
- 配置与存储：
  - 将 API Key 保存在共享容器的 credentials.json，权限设为 0o600，仅属主可读写。
  - 避免将密钥硬编码到代码或日志中。
- 传输与请求头：
  - 使用 HTTPS 端点 https://api.deepseek.com/user/balance。
  - 在 Authorization 头中设置 Bearer <apiKey>，不要拼接在 URL 或其他头中。
- 错误处理与最小权限：
  - 对 401/403 进行明确提示，引导用户检查密钥。
  - 仅授予查询余额所需的最小权限，避免过度授权。
- 生命周期管理：
  - 定期轮换 API Key，撤销不再使用的密钥。
  - 在禁用 Provider 时保留凭据，但可从设置中删除凭据以降低泄露风险。

[本节为通用指导，不直接分析具体文件]