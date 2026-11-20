---
kind: error_handling
name: QuotaError 分类与 Provider 错误处理模式
category: error_handling
scope:
    - '**'
source_files:
    - Sources/QuotaCore/QuotaProvider.swift
    - Sources/QuotaCore/QuotaFetcher.swift
    - Sources/QuotaCore/Providers/DeepSeek/DeepSeekProvider.swift
    - Sources/QuotaCore/Providers/Qoder/QoderProvider.swift
    - Sources/QuotaCore/Providers/Cursor/CursorProvider.swift
    - Sources/QuotaCore/Providers/QwenTokenPlan/AliyunConsoleGatewayClient.swift
    - App/Views/ProviderSettingsCard.swift
---

## 1. 使用的系统/方法

仓库采用 Swift 原生 `throws` / `async throws` 异常传播机制，没有引入第三方错误库。所有额度查询错误统一收敛到 `QuotaCore` 模块中的 `QuotaError` 枚举（实现 `LocalizedError`、`Sendable`、`Equatable`），由每个 `QuotaProvider` 在解析或网络阶段抛出，再由调用方消费。

## 2. 关键文件与类型

- `Sources/QuotaCore/QuotaProvider.swift`：定义 `QuotaError` 枚举与 `QuotaProvider` 协议，是错误类型的唯一来源。
- `Sources/QuotaCore/QuotaFetcher.swift`：统一的抓取入口，负责把 Provider 抛出的 `QuotaError` 包装成 `(QuotaSnapshot?, QuotaError?)` 返回给 UI/Widget。
- `Sources/QuotaCore/Providers/{DeepSeek,Qoder,Cursor,QwenTokenPlan}/*`：各厂商 Provider 的实现，负责把底层异常映射为 `QuotaError`。
- `App/Views/ProviderSettingsCard.swift`：UI 层对 `QuotaError` 的展示分支（保存凭据失败、首次 fetch 失败等）。

## 3. 架构与约定

### 3.1 `QuotaError` 分类

```swift
public enum QuotaError: LocalizedError, Sendable, Equatable {
    case missingCredential(String)   // 用户未填写必填字段
    case sessionExpired              // Cookie/会话失效
    case invalidCredential(String)   // API Key 被拒绝（401/403）
    case network(String)             // DNS/超时/连接失败等网络层错误
    case decoding(String)            // JSON 结构不符合预期
    case api(String)                 // 网关业务侧的错误码（如阿里云 OneConsole）
}
```

六个 case 覆盖了凭据缺失、认证失败、网络故障、JSON 解析失败、服务端业务错误五类场景，并通过 `LocalizedError` 提供本地化文案。

### 3.2 Provider 层的错误映射规则

所有 Provider 遵循同一套映射策略：

| 底层现象 | 抛出的 `QuotaError` |
|---|---|
| 缺少 `credential["apiKey"]` / `credential["cookie"]` | `.missingCredential(...)` |
| `URLSession.data(for:)` 抛出异常 | `.network(error.localizedDescription)` |
| HTTP 状态码 401 / 403 | `.sessionExpired`（Cookie 类 Provider）或 `.invalidCredential(...)`（API Key 类 Provider） |
| 非 2xx 且非 401/403 | `.network("HTTP <code>")` |
| JSON 解析失败 | `.decoding("响应不是合法 JSON")` |
| 响应体含 `<html>` / `login` / `signin` | `.sessionExpired`（通过 HTML 登录页判断会话过期） |
| 阿里云网关 `success=false` 且含 `notlogined` | `.sessionExpired`；含 `notauthorised`/`forbidden`/`accessdenied` → `.invalidCredential(...)`；其他 → `.api(...)` |

该映射在 DeepSeek/Qoder/Cursor/AliyunConsoleGatewayClient 中重复出现，属于跨 Provider 的强制约定。

### 3.3 调用方消费方式

`QuotaFetcher.fetch(_:)` 是唯一的对外入口：

```swift
public static func fetch(_ provider: ProviderDescriptor) async -> (QuotaSnapshot?, QuotaError?) {
    ...
    do {
        let snapshot = try await provider.fetchSnapshot(credential: credential)
        return (snapshot, nil)
    } catch let error as QuotaError {
        return (nil, error)
    } catch {
        return (nil, .network(error.localizedDescription))
    }
}
```

它把 `QuotaError` 原样透出，而把其它未知异常兜底为 `.network`，保证上层永远只看到 `QuotaError`。

### 3.4 容错与降级

Cursor Provider 展示了最完整的容错链：

1. 主接口 `makeSnapshot` 抛 `QuotaError.decoding` 时，回退到旧版 `/api/usage?user=<id>` 接口。
2. 新旧接口都失败时，从 `WeeklyCache` / `CreditsCache` 读取上次成功的快照作为 fallback。
3. 缓存也空时才最终向上抛出 `QuotaError.decoding("响应里没有套餐用量数据")`。

这体现了「网络/解析失败不直接暴露给用户」的设计意图：优先用历史快照维持界面可用性。

### 3.5 并发请求的错误处理

Qoder 使用 `async let` 并行发起三个请求，任一失败都会让 `try await (userPayload, planPayload, creditsPayload)` 整体失败；Cursor 则用 `withTaskGroup` + `try?` 丢弃单个失败任务，取最先返回的有效结果，体现不同 Provider 对容错的差异化选择。

## 4. 观察到的约定与约束

- **所有 Provider 必须**：在 `fetchSnapshot` 上声明 `async throws`，并把底层异常映射为 `QuotaError` 的子 case，不得向外抛出任意 `Error`。
- **HTTP 401/403 一律视为会话/凭据问题**：Cookie 类 Provider 抛 `.sessionExpired`，API Key 类 Provider 抛 `.invalidCredential(...)`。
- **HTML 响应体被视为会话过期**：Qoder/Cursor/AliyunConsoleGatewayClient 都在 JSON 解析失败后检查响应文本是否包含 `<html>` / `login` / `signin`，命中即抛 `.sessionExpired`。
- **未知异常必须兜底为 `.network`**：`QuotaFetcher.fetch` 的 `catch { ... .network(...) }` 是最后防线，禁止原始异常逃逸到 UI 层。
- **UI 层不捕获具体错误类型**：`ProviderSettingsCard` 仅区分「保存凭据失败」和「首次 fetch 失败」两类，具体错误文案来自 `QuotaError.localizedDescription`。
- **无 panic/recover、无中间件**：错误传播完全基于 Swift 异常模型，不存在全局错误处理器或中间件层。