# 工厂模式 - ProviderRegistry

<cite>
**本文引用的文件**   
- [ProviderRegistry.swift](file://Sources/QuotaCore/ProviderRegistry.swift)
- [QuotaProvider.swift](file://Sources/QuotaCore/QuotaProvider.swift)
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
7. [性能与生命周期特性](#性能与生命周期特性)
8. [注册新 Provider 的最佳实践](#注册新-provider-的最佳实践)
9. [常见问题与排错](#常见问题与排错)
10. [结论](#结论)

## 引言
本文围绕 ModelQuotaBar 中的工厂模式实现展开，重点解释 `ProviderRegistry` 如何作为工厂类统一管理并创建各类额度来源（Provider）实例。文档将说明：
- 工厂模式的设计原理：静态注册、描述符封装、类型安全的查找。
- 实例生命周期管理：通过值类型的 `ProviderDescriptor` 避免不必要的对象创建。
- 依赖注入点：各 Provider 的凭据字段、网页登录规格、控制台地址等元数据集中声明。
- 如何在 `ProviderRegistry.all` 中注册新的 Provider 类型。
- 工厂模式带来的优势：集中管理、简化创建逻辑、支持动态扩展。
- 注册最佳实践与常见问题解决方案。

## 项目结构
与工厂模式直接相关的代码集中在 QuotaCore 模块：
- `ProviderRegistry.swift`：工厂入口，维护已支持的 Provider 列表并提供按 ID 查找能力。
- `QuotaProvider.swift`：定义 Provider 协议、元数据模型、凭据模型、描述符以及错误类型。
- 具体 Provider 实现位于 `Providers/...` 子目录，每个厂商一个枚举，统一实现 `QuotaProvider`。

```mermaid
graph TB
Registry["ProviderRegistry<br/>工厂入口"] --> AllList["all<br/>ProviderDescriptor 数组"]
AllList --> Qwen["QwenTokenPlanProvider"]
AllList --> Deep["DeepSeekProvider"]
AllList --> Cursor["CursorProvider"]
AllList --> Qoder["QoderProvider"]
Qwen --> Protocol["QuotaProvider 协议"]
Deep --> Protocol
Cursor --> Protocol
Qoder --> Protocol
Protocol --> Descriptor["ProviderDescriptor<br/>值类型描述符"]
```

**图表来源**
- [ProviderRegistry.swift:6-16](file://Sources/QuotaCore/ProviderRegistry.swift#L6-L16)
- [QuotaProvider.swift:214-260](file://Sources/QuotaCore/QuotaProvider.swift#L214-L260)
- [QwenTokenPlanProvider.swift:7-23](file://Sources/QuotaCore/Providers/QwenTokenPlan/QwenTokenPlanProvider.swift#L7-L23)
- [DeepSeekProvider.swift:9-17](file://Sources/QuotaCore/Providers/DeepSeek/DeepSeekProvider.swift#L9-L17)
- [CursorProvider.swift:12-31](file://Sources/QuotaCore/Providers/Cursor/CursorProvider.swift#L12-L31)
- [QoderProvider.swift:15-34](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift#L15-L34)

**章节来源**
- [ProviderRegistry.swift:1-17](file://Sources/QuotaCore/ProviderRegistry.swift#L1-L17)
- [QuotaProvider.swift:1-294](file://Sources/QuotaCore/QuotaProvider.swift#L1-L294)

## 核心组件
本节聚焦工厂模式的核心抽象与协作方式。

### ProviderRegistry：静态工厂
`ProviderRegistry` 是一个简单的静态枚举，承担以下职责：
- 维护所有已支持的 Provider 描述符数组 `all`。
- 提供按 `ProviderID` 查找对应 `ProviderDescriptor` 的方法 `descriptor(for:)`。

它不持有状态，也不负责复杂构造逻辑；真正的“工厂行为”体现在：
- 新增 Provider 时只需在 `all` 追加一行。
- UI 和刷新逻辑通过 `ProviderDescriptor` 获取元数据和拉取方法，无需关心具体类型。

**章节来源**
- [ProviderRegistry.swift:3-16](file://Sources/QuotaCore/ProviderRegistry.swift#L3-L16)

### QuotaProvider：Provider 协议
`QuotaProvider` 是所有额度来源的统一接口，要求实现：
- `metadata`：静态元数据，用于列表展示、设置界面生成、控制台链接等。
- `credentialFields`：需要用户填写的凭据字段，UI 据此自动生成表单。
- `fetchSnapshot(credential:)`：异步拉取一次额度快照。

该协议还通过扩展提供 `descriptor`，自动把类型属性包装为值类型的 `ProviderDescriptor`，从而让 SwiftUI 列表、测试伪造、比较等操作更简单。

**章节来源**
- [QuotaProvider.swift:210-260](file://Sources/QuotaCore/QuotaProvider.swift#L210-L260)

### ProviderDescriptor：值类型描述符
`ProviderDescriptor` 是工厂产出的“可分发对象”，包含：
- `metadata`：Provider 的静态元信息。
- `credentialFields`：凭据字段定义。
- `fetchSnapshot(credential:)`：调用具体 Provider 的拉取逻辑。

使用值类型而非 existential metatype 的原因包括：
- 更容易存放、比较和伪造。
- 避免 SwiftUI `ForEach` 处理元类型时的编译器问题。
- 让工厂返回的对象具备稳定标识 `id`，便于列表渲染。

**章节来源**
- [QuotaProvider.swift:226-250](file://Sources/QuotaCore/QuotaProvider.swift#L226-L250)

### ProviderMetadata：Provider 元数据
`ProviderMetadata` 描述一个 Provider 的展示与配置信息：
- `id`：唯一标识。
- `vendor`、`plan`、`summary`：面向用户的名称与说明。
- `consoleURL`、`consoleHint`：控制台地址与帮助文案。
- `webLogin`、`webLoginResolver`：内嵌网页登录规格及按凭据解析逻辑。
- `consoleURLResolver`：按当前凭据动态解析控制台地址。

这些元数据由具体 Provider 提供，并被 `ProviderDescriptor` 携带，最终被 UI 层消费。

**章节来源**
- [QuotaProvider.swift:154-208](file://Sources/QuotaCore/QuotaProvider.swift#L154-L208)

### ProviderCredential 与 CredentialField：凭据模型
- `CredentialField`：定义单个凭据字段的标题、提示、类型、是否可选、默认值等。
- `ProviderCredential`：用户填写的凭据字典，提供取值、完整性校验、默认值填充等方法。

这些模型让设置界面可以自动生成表单，而不需要为每个 Provider 写独立 UI。

**章节来源**
- [QuotaProvider.swift:16-109](file://Sources/QuotaCore/QuotaProvider.swift#L16-L109)

### WebLoginSpec：内嵌网页登录规格
部分 Provider 无法仅靠 API Key 完成鉴权，需要通过浏览器登录态 Cookie 访问控制台内部接口。`WebLoginSpec` 描述：
- 登录页 URL。
- 登录后跳转的业务页面。
- 要抓取的 Cookie 名。
- 目标凭据字段 ID。
- 用户提示语。
- 可选的 Cookie 校验器，防止误把未登录的占位 Cookie 当成有效会话。

**章节来源**
- [QuotaProvider.swift:111-152](file://Sources/QuotaCore/QuotaProvider.swift#L111-L152)

## 架构总览
下图展示了工厂模式在系统中的整体协作关系：

```mermaid
classDiagram
class ProviderRegistry {
+all : [ProviderDescriptor]
+descriptor(id) ProviderDescriptor?
}
class QuotaProvider {
<<protocol>>
+metadata : ProviderMetadata
+credentialFields : [CredentialField]
+fetchSnapshot(credential) async throws -> QuotaSnapshot
+descriptor : ProviderDescriptor
}
class ProviderDescriptor {
+id : ProviderID
+metadata : ProviderMetadata
+credentialFields : [CredentialField]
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
+webLoginResolver : (ProviderCredential)->WebLoginSpec?
+consoleURLResolver : (ProviderCredential)->URL?
}
class QwenTokenPlanProvider
class DeepSeekProvider
class CursorProvider
class QoderProvider
ProviderRegistry --> ProviderDescriptor : "维护 all"
ProviderDescriptor --> ProviderMetadata : "包含"
QwenTokenPlanProvider ..|> QuotaProvider
DeepSeekProvider ..|> QuotaProvider
CursorProvider ..|> QuotaProvider
QoderProvider ..|> QuotaProvider
QuotaProvider --> ProviderDescriptor : "descriptor 扩展"
```

**图表来源**
- [ProviderRegistry.swift:6-16](file://Sources/QuotaCore/ProviderRegistry.swift#L6-L16)
- [QuotaProvider.swift:214-260](file://Sources/QuotaCore/QuotaProvider.swift#L214-L260)
- [QwenTokenPlanProvider.swift:7-23](file://Sources/QuotaCore/Providers/QwenTokenPlan/QwenTokenPlanProvider.swift#L7-L23)
- [DeepSeekProvider.swift:9-17](file://Sources/QuotaCore/Providers/DeepSeek/DeepSeekProvider.swift#L9-L17)
- [CursorProvider.swift:12-31](file://Sources/QuotaCore/Providers/Cursor/CursorProvider.swift#L12-L31)
- [QoderProvider.swift:15-34](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift#L15-L34)

## 详细组件分析

### ProviderRegistry 工厂行为
`ProviderRegistry` 的核心价值在于“集中注册 + 按 ID 查找”。它不关心 Provider 的内部实现，只暴露：
- `all`：所有已注册的 Provider 描述符。
- `descriptor(for:)`：根据 `ProviderID` 返回对应的 `ProviderDescriptor`。

这种设计让上层模块只需要知道 ID，就能拿到描述符并调用 `fetchSnapshot`，而无需 switch 或 if-else 判断具体类型。

```mermaid
sequenceDiagram
participant Caller as "调用方"
participant Registry as "ProviderRegistry"
participant Desc as "ProviderDescriptor"
participant Provider as "具体 Provider"
Caller->>Registry : descriptor(for : id)
Registry-->>Caller : ProviderDescriptor?
alt 找到描述符
Caller->>Desc : fetchSnapshot(credential)
Desc->>Provider : fetchSnapshot(credential)
Provider-->>Desc : QuotaSnapshot
Desc-->>Caller : QuotaSnapshot
else 未找到
Caller-->>Caller : 处理未注册 ID
end
```

**图表来源**
- [ProviderRegistry.swift:14-16](file://Sources/QuotaCore/ProviderRegistry.swift#L14-L16)
- [QuotaProvider.swift:247-249](file://Sources/QuotaCore/QuotaProvider.swift#L247-L249)

**章节来源**
- [ProviderRegistry.swift:6-16](file://Sources/QuotaCore/ProviderRegistry.swift#L6-L16)

### 具体 Provider 实现与注册位置
目前已有四个 Provider 实现，它们都遵循相同模式：
- 定义 `metadata` 和 `credentialFields`。
- 实现 `fetchSnapshot(credential:)`。
- 通过协议扩展获得 `descriptor`。
- 在 `ProviderRegistry.all` 中注册。

#### QwenTokenPlanProvider
- 使用百炼控制台网关通道查询 Token Plan 个人版用量。
- 支持站点选择与中国大陆/国际站的内嵌登录。
- 在 `ProviderRegistry.all` 中排在首位。

**章节来源**
- [QwenTokenPlanProvider.swift:7-23](file://Sources/QuotaCore/Providers/QwenTokenPlan/QwenTokenPlanProvider.swift#L7-L23)
- [ProviderRegistry.swift:7-12](file://Sources/QuotaCore/ProviderRegistry.swift#L7-L12)

#### DeepSeekProvider
- 使用公开余额接口查询账户充值余额。
- 凭据为 API Key。
- 在 `ProviderRegistry.all` 中紧随千问之后。

**章节来源**
- [DeepSeekProvider.swift:9-17](file://Sources/QuotaCore/Providers/DeepSeek/DeepSeekProvider.swift#L9-L17)
- [ProviderRegistry.swift:7-12](file://Sources/QuotaCore/ProviderRegistry.swift#L7-L12)

#### CursorProvider
- 复用 cursor.com 控制台内部接口，通过会话 Cookie 鉴权。
- 支持内嵌网页登录获取 Cookie。
- 在 `ProviderRegistry.all` 中排在第三位。

**章节来源**
- [CursorProvider.swift:12-31](file://Sources/QuotaCore/Providers/Cursor/CursorProvider.swift#L12-L31)
- [ProviderRegistry.swift:7-12](file://Sources/QuotaCore/ProviderRegistry.swift#L7-L12)

#### QoderProvider
- 复用 qoder.com.cn 控制台内部接口，通过阿里云 SSO 下发的会话 Cookie 鉴权。
- 支持内嵌网页登录与会话校验。
- 在 `ProviderRegistry.all` 中排在第四位。

**章节来源**
- [QoderProvider.swift:15-34](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift#L15-L34)
- [ProviderRegistry.swift:7-12](file://Sources/QuotaCore/ProviderRegistry.swift#L7-L12)

### 工厂模式的优点在本项目中的体现
- **集中管理**：所有 Provider 的元数据、凭据字段、拉取逻辑都通过 `ProviderDescriptor` 统一暴露，`ProviderRegistry.all` 是唯一注册点。
- **简化创建逻辑**：上层不需要 switch 具体类型，只需通过 ID 获取描述符并调用 `fetchSnapshot`。
- **支持动态扩展**：新增 Provider 只需实现协议并在 `all` 中注册，UI 和刷新逻辑自动适配。
- **类型安全与可测试性**：`ProviderDescriptor` 是值类型，便于测试伪造、比较和缓存。

[本节为概念性总结，不直接分析具体代码片段，因此不附加章节来源]

## 依赖关系分析
从依赖角度看，`ProviderRegistry` 依赖 `QuotaProvider` 协议及其衍生类型；具体 Provider 实现依赖网络请求、JSON 解析、凭据模型等基础设施。

```mermaid
graph LR
Registry["ProviderRegistry"] --> Protocol["QuotaProvider"]
Protocol --> Metadata["ProviderMetadata"]
Protocol --> Credential["ProviderCredential / CredentialField"]
Protocol --> Descriptor["ProviderDescriptor"]
Qwen["QwenTokenPlanProvider"] --> Protocol
Deep["DeepSeekProvider"] --> Protocol
Cursor["CursorProvider"] --> Protocol
Qoder["QoderProvider"] --> Protocol
```

**图表来源**
- [ProviderRegistry.swift:6-16](file://Sources/QuotaCore/ProviderRegistry.swift#L6-L16)
- [QuotaProvider.swift:16-109](file://Sources/QuotaCore/QuotaProvider.swift#L16-L109)
- [QuotaProvider.swift:154-260](file://Sources/QuotaCore/QuotaProvider.swift#L154-L260)
- [QwenTokenPlanProvider.swift:7-23](file://Sources/QuotaCore/Providers/QwenTokenPlan/QwenTokenPlanProvider.swift#L7-L23)
- [DeepSeekProvider.swift:9-17](file://Sources/QuotaCore/Providers/DeepSeek/DeepSeekProvider.swift#L9-L17)
- [CursorProvider.swift:12-31](file://Sources/QuotaCore/Providers/Cursor/CursorProvider.swift#L12-L31)
- [QoderProvider.swift:15-34](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift#L15-L34)

**章节来源**
- [ProviderRegistry.swift:1-17](file://Sources/QuotaCore/ProviderRegistry.swift#L1-L17)
- [QuotaProvider.swift:1-294](file://Sources/QuotaCore/QuotaProvider.swift#L1-L294)

## 性能与生命周期特性
- **无状态工厂**：`ProviderRegistry` 不持有实例，只维护静态数组，内存开销极低。
- **值类型描述符**：`ProviderDescriptor` 是值类型，避免 existential metatype 的性能与兼容性问题。
- **按需拉取**：`fetchSnapshot` 仅在需要时调用，不会在启动阶段批量创建大量对象。
- **并发与容错**：部分 Provider（如 Cursor、Qwen）在拉取过程中并行发起多个接口请求，并对失败做降级处理，提高可用性。

[本节为通用性能讨论，不直接分析具体代码片段，因此不附加章节来源]

## 注册新 Provider 的最佳实践
新增一个 Provider 应遵循以下步骤：

1. **实现 QuotaProvider 协议**
   - 定义 `metadata`：包含 `id`、`vendor`、`plan`、`summary`、控制台地址与帮助文案。
   - 定义 `credentialFields`：列出需要用户填写的凭据字段，必要时提供默认值。
   - 实现 `fetchSnapshot(credential:)`：根据凭据发起网络请求并返回 `QuotaSnapshot`。

2. **在 ProviderRegistry.all 中注册**
   - 在 `ProviderRegistry.all` 数组末尾追加 `YourProvider.descriptor`。
   - 确保 `id` 唯一且语义清晰。

3. **补充测试**
   - 为新的 Provider 编写单元测试，覆盖凭据缺失、网络错误、解析失败等场景。
   - 如需注入 URLSession，参考现有 Provider 提供的带 session 参数的版本。

4. **考虑内嵌网页登录**
   - 如果凭据是 Cookie，优先使用 `WebLoginSpec` 提供登录流程。
   - 对于可能产生无效 Cookie 的场景，提供 `validateCookie` 校验器。

5. **保持元数据准确**
   - `consoleURL` 和 `consoleHint` 要帮助用户快速定位 Cookie 或密钥位置。
   - 如果控制台地址随凭据变化，使用 `consoleURLResolver`。

**章节来源**
- [QuotaProvider.swift:210-260](file://Sources/QuotaCore/QuotaProvider.swift#L210-L260)
- [ProviderRegistry.swift:7-12](file://Sources/QuotaCore/ProviderRegistry.swift#L7-L12)
- [QwenTokenPlanProvider.swift:50-66](file://Sources/QuotaCore/Providers/QwenTokenPlan/QwenTokenPlanProvider.swift#L50-L66)
- [CursorProvider.swift:24-31](file://Sources/QuotaCore/Providers/Cursor/CursorProvider.swift#L24-L31)
- [QoderProvider.swift:27-34](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift#L27-L34)

## 常见问题与排错
- **新增 Provider 后列表不显示**
  - 检查是否在 `ProviderRegistry.all` 中追加了 `YourProvider.descriptor`。
  - 确认 `metadata.id` 唯一且未被其他 Provider 占用。

- **设置界面没有表单字段**
  - 检查 `credentialFields` 是否正确定义。
  - 确认字段 `id` 与 `fetchSnapshot` 中读取的键一致。

- **凭据校验失败或会话过期**
  - 检查 Provider 是否正确抛出 `QuotaError.sessionExpired` 或 `QuotaError.invalidCredential`。
  - 对于 Cookie 类凭据，确认 `WebLoginSpec.cookieName` 与后端期望一致。
  - 对于可能误判的 Cookie，提供 `validateCookie` 校验器。

- **解析响应失败**
  - 检查 `fetchSnapshot` 中对 JSON 结构的解析逻辑。
  - 对空壳响应做降级处理，避免把“没数据”误判为“余额为零”。

- **控制台地址不正确**
  - 如果使用动态站点，确保 `consoleURLResolver` 能根据凭据返回正确地址。
  - 更新 `consoleHint` 帮助用户找到正确的 Cookie 或密钥位置。

**章节来源**
- [QuotaProvider.swift:263-294](file://Sources/QuotaCore/QuotaProvider.swift#L263-L294)
- [DeepSeekProvider.swift:38-66](file://Sources/QuotaCore/Providers/DeepSeek/DeepSeekProvider.swift#L38-L66)
- [CursorProvider.swift:48-103](file://Sources/QuotaCore/Providers/Cursor/CursorProvider.swift#L48-L103)
- [QoderProvider.swift:50-70](file://Sources/QuotaCore/Providers/Qoder/QoderProvider.swift#L50-L70)
- [QwenTokenPlanProvider.swift:68-95](file://Sources/QuotaCore/Providers/QwenTokenPlan/QwenTokenPlanProvider.swift#L68-L95)

## 结论
`ProviderRegistry` 以极简的静态工厂形式，配合 `QuotaProvider` 协议与 `ProviderDescriptor` 值类型描述符，实现了高度可扩展的 Provider 管理机制。其优势在于：
- 新增 Provider 只需实现协议并注册，UI 与刷新逻辑自动适配。
- 元数据集中声明，减少重复代码与 UI 分支。
- 值类型描述符提升可测试性与稳定性。
- 通过凭据模型与网页登录规格，统一处理敏感凭据与复杂鉴权流程。

在实际使用中，建议严格遵循注册最佳实践，完善测试覆盖，并保持元数据与错误处理的准确性，以确保工厂模式在项目中的长期可维护性与扩展性。