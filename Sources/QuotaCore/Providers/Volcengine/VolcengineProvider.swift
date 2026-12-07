import Foundation

/// 火山引擎（方舟）额度来源。
///
/// 火山引擎控制面接口用 Access Key 签名，不认普通 API Key。这里同时查三项：
///
/// - `QueryBalanceAcct`（billing，GET）：账户可用余额；
/// - `GetCodingPlanUsage`（ark，POST）：Coding Plan 的 5 小时 / 每周 / 每月额度；
/// - `ListAvailableInstances` + `ListBillDetail`（billing，POST）：节省计划的总额、
///   剩余估算与本月抵扣金额。
///
/// 各项互相独立：AK 只授予了其中一部分权限时，其余失败不影响已有数据。
/// 套餐未开通（`ResourceNotFound.Plan` 或状态为 `Reclaimed`）不算错误，只显示其余数据。
/// 节省计划没有查询剩余额度的公开接口：总额从实例的配置编码解析，剩余由总额减去
/// 账单累计抵扣估算（账单 T+1，比控制台略滞后）；估算不出来时只展示本月抵扣。
///
/// 说明：`GetCodingPlanUsage` 未出现在公开文档里，社区实测可用（2026-12 复核网关
/// 已识别该 Action）。返回的 `Percent` 是 0...100 的已用百分比，
/// `ResetTimestamp` 为 epoch 秒（出现毫秒量级时按毫秒处理）。
public enum VolcengineProvider: QuotaProvider {
    public static let metadata = ProviderMetadata(
        id: ProviderID("volcengine"),
        vendor: "火山引擎",
        plan: "方舟用量",
        summary: "查询火山方舟 Coding Plan 的 5 小时 / 每周 / 每月额度，并显示节省计划剩余与账户余额。",
        consoleURL: URL(string: "https://console.volcengine.com/ark/region:ark+cn-beijing/plan"),
        consoleHint:
            "在控制台「访问控制 → 密钥管理」创建 Access Key（建议用子账号，授予 BillingCenterReadOnlyAccess " +
            "与 ArkReadOnlyAccess 只读权限；节省计划抵扣来自账单，需要其中的账单只读权限），" +
            "把 Access Key ID 和 Secret Access Key 填进来。Secret 只在创建时显示一次。")

    public static let credentialFields: [CredentialField] = [
        CredentialField(
            id: "accessKeyId",
            title: "Access Key ID",
            hint: "火山引擎控制台「访问控制 → 密钥管理」里的 AK ID。",
            kind: .text
        ),
        CredentialField(
            id: "secretAccessKey",
            title: "Secret Access Key",
            hint: "创建 Access Key 时只显示一次，请立即保存。",
            kind: .secret
        ),
    ]

    private static let host = "open.volcengineapi.com"
    private static let region = "cn-beijing"
    private static let billingVersion = "2022-01-01"
    private static let arkVersion = "2024-01-01"

    public static func fetchSnapshot(credential: ProviderCredential) async throws -> QuotaSnapshot {
        try await fetchSnapshot(
            credential: credential,
            session: .shared,
            savingsCacheURL: defaultSavingsCacheURL)
    }

    /// 带 session 的版本供单测注入 URLProtocol；生产路径用 `.shared`。
    ///
    /// `savingsCacheURL` 为 nil 时不读写节省计划缓存——单测默认不碰共享容器，
    /// 也就不会因为本机留着一份新鲜缓存而跳过预期的网络请求。
    static func fetchSnapshot(
        credential: ProviderCredential,
        session: URLSession,
        now: Date = Date(),
        savingsCacheURL: URL? = nil
    ) async throws -> QuotaSnapshot {
        guard credential["accessKeyId"] != nil else {
            throw QuotaError.missingCredential("Access Key ID")
        }
        guard credential["secretAccessKey"] != nil else {
            throw QuotaError.missingCredential("Secret Access Key")
        }

        // 两个接口互不依赖，并发查。余额是通用数据，套餐是可选数据；
        // 任意一边成功就出卡片，两边都失败才报错。
        async let balanceOutcome = outcome {
            try await call(
                credential: credential,
                action: "QueryBalanceAcct",
                version: billingVersion,
                service: "billing",
                method: "GET",
                body: nil,
                extraQuery: [],
                session: session,
                now: now)
        }
        async let planOutcome = outcome {
            try await call(
                credential: credential,
                action: "GetCodingPlanUsage",
                version: arkVersion,
                service: "ark",
                method: "POST",
                body: "{}",
                extraQuery: [("Region", region)],
                session: session,
                now: now)
        }
        // 节省计划信息来自订阅实例 + 账单抵扣。查不到时分两种情况：
        // 账号本来就拿不到这项数据（没权限）就照常只显示其它数据；
        // 这一轮没查成（超时、小组件扩展被挂起）则标记为部分数据，合并时保留上次的数字。
        async let savingsSummary = fetchSavingsSummary(
            credential: credential,
            session: session,
            now: now,
            cacheURL: savingsCacheURL)
        let (balanceResponse, planResponse, savings) =
            await (balanceOutcome, planOutcome, savingsSummary)

        var balance: BalanceDetails?
        var balanceError: QuotaError?
        switch balanceResponse {
        case let .success(response):
            if let error = response.error {
                balanceError = quotaError(for: error)
            } else if let result = response.result, let parsed = parseBalance(result) {
                balance = parsed
            } else {
                balanceError = .decoding("余额响应里没有 AvailableBalance")
            }
        case let .failure(error):
            balanceError = error as? QuotaError ?? .network(error.localizedDescription)
        }

        var plan: CodingPlanDetails?
        var planError: QuotaError?
        switch planResponse {
        case let .success(response):
            if let error = response.error {
                // 没买套餐是正常状态，不是故障。
                if !error.isPlanMissing {
                    planError = quotaError(for: error)
                }
            } else if let result = response.result {
                let parsed = parseCodingPlan(result)
                // Reclaimed / 没有窗口都视为「没有可用套餐」，只展示余额。
                if !parsed.isReclaimed, !parsed.windows.isEmpty {
                    plan = parsed
                }
            } else {
                planError = .decoding("套餐响应里没有 Result")
            }
        case let .failure(error):
            planError = error as? QuotaError ?? .network(error.localizedDescription)
        }

        // 没有账单权限、接口报错、或没有节省计划，都只是没有这项数据。
        guard balance != nil || plan != nil else {
            throw balanceError ?? planError ?? QuotaError.decoding("没有拿到余额或套餐额度")
        }

        // 余额这一轮没查成（而不是没权限）时，也标记部分数据，
        // 合并时保留上一次的「账户可用余额」行。
        let balanceMissingTransiently =
            balance == nil && (balanceError.map(isTransient) ?? false)
        return combine(
            balance: balance,
            plan: plan,
            savings: savings.details,
            isPartial: savings.incomplete || balanceMissingTransiently,
            now: now)
    }

    // MARK: - 请求

    struct APIError: Equatable {
        let code: String
        let message: String?

        var isPlanMissing: Bool { code == "ResourceNotFound.Plan" }
    }

    struct APIResponse {
        let result: [String: Any]?
        let error: APIError?
    }

    static func call(
        credential: ProviderCredential,
        action: String,
        version: String,
        service: String,
        method: String,
        body: String?,
        extraQuery: [(String, String)],
        session: URLSession,
        now: Date
    ) async throws -> APIResponse {
        guard let accessKey = credential["accessKeyId"] else {
            throw QuotaError.missingCredential("Access Key ID")
        }
        guard let secretKey = credential["secretAccessKey"] else {
            throw QuotaError.missingCredential("Secret Access Key")
        }

        let query = [("Action", action), ("Version", version)] + extraQuery
        let signed = VolcengineSigner.sign(
            method: method,
            host: host,
            query: query,
            body: body ?? "",
            accessKey: accessKey,
            secretKey: secretKey,
            region: region,
            service: service,
            date: now)

        var components = URLComponents()
        components.scheme = "https"
        components.host = host
        components.path = "/"
        // 规范查询串本身已经按 RFC3986 编码并对齐了签名，直接原样使用。
        components.percentEncodedQuery = signed.queryString
        guard let url = components.url else {
            throw QuotaError.network("无法构造请求地址")
        }

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 15
        for (name, value) in signed.headers {
            request.setValue(value, forHTTPHeaderField: name)
        }
        if let body {
            request.httpBody = Data(body.utf8)
            if request.value(forHTTPHeaderField: "Content-Type") == nil {
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            }
        }
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, http) = try await ProviderHTTP.send(request, session: session)
        let status = http?.statusCode

        let object: Any
        do {
            object = try ProviderHTTP.jsonObject(from: data)
        } catch {
            if let status, !(200..<300).contains(status) {
                throw QuotaError.network("HTTP \(status)")
            }
            throw error
        }
        guard let root = object as? [String: Any] else {
            throw QuotaError.decoding("火山引擎响应不是 JSON 对象")
        }

        let response = makeResponse(from: root)
        if let status {
            if status == 401 || status == 403, response.error == nil {
                throw QuotaError.invalidCredential("火山引擎拒绝了 Access Key（HTTP \(status)）")
            }
            if !(200..<300).contains(status), response.error == nil {
                throw QuotaError.network("HTTP \(status)")
            }
        }
        return response
    }

    static func makeResponse(from root: [String: Any]) -> APIResponse {
        if let meta = root["ResponseMetadata"] as? [String: Any],
           let error = meta["Error"] as? [String: Any],
           let code = JSONSearch.string(error["Code"])
        {
            return APIResponse(
                result: nil,
                error: APIError(code: code, message: JSONSearch.string(error["Message"])))
        }
        // 网关层错误（例如没带 Authorization）信封不一样。
        if let error = root["error"] as? [String: Any],
           let code = JSONSearch.string(error["code"]) ?? JSONSearch.string(error["Code"])
        {
            return APIResponse(
                result: nil,
                error: APIError(
                    code: code,
                    message: JSONSearch.string(error["message"]) ?? JSONSearch.string(error["Message"])))
        }
        return APIResponse(result: root["Result"] as? [String: Any], error: nil)
    }

    static func quotaError(for error: APIError) -> QuotaError {
        switch error.code {
        case "InvalidCredential", "InvalidAccessKey", "SignatureDoesNotMatch",
             "InvalidAuthorization", "InvalidSecurityToken":
            return .invalidCredential("Access Key ID / Secret Access Key 校验失败（\(error.code)）")
        case "AccessDenied", "NoPermission", "UnauthorizedOperation", "AccessDeniedException":
            return .invalidCredential("当前 AK 没有查询权限（\(error.code)），请授予费用中心 / 方舟的只读权限")
        default:
            let message = error.message ?? ""
            return .api("\(error.code)" + (message.isEmpty ? "" : "：\(message)"))
        }
    }

    // MARK: - 解析

    struct BalanceDetails: Equatable {
        let available: Double
        let cash: Double?
        let credit: Double?
        let freeze: Double?
        let arrears: Double?
    }

    static func parseBalance(_ result: [String: Any]) -> BalanceDetails? {
        guard let available = JSONSearch.number(result["AvailableBalance"]) else { return nil }
        return BalanceDetails(
            available: available,
            cash: JSONSearch.number(result["CashBalance"]),
            credit: JSONSearch.number(result["CreditLimit"]),
            freeze: JSONSearch.number(result["FreezeAmount"]),
            arrears: JSONSearch.number(result["ArrearsBalance"]))
    }

    struct CodingPlanDetails: Equatable {
        let status: String
        let windows: [QuotaWindow]

        /// 套餐已回收 / 未开通。不是故障，只是没有额度窗口。
        var isReclaimed: Bool {
            let normalized = status.lowercased()
            return normalized.contains("reclaim")
                || normalized.contains("expire")
                || normalized.contains("inactive")
                || normalized.contains("terminated")
                || normalized.contains("notfound")
        }
    }

    static func parseCodingPlan(_ result: [String: Any]) -> CodingPlanDetails {
        let status = JSONSearch.string(result["Status"]) ?? ""
        let raw = (result["QuotaUsage"] as? [Any])
            ?? (result["Usages"] as? [Any])
            ?? (result["Details"] as? [Any])
            ?? []

        var items: [(rank: Int, window: QuotaWindow)] = []
        var seen = Set<String>()

        for entry in raw {
            guard let dict = entry as? [String: Any] else { continue }
            let level = JSONSearch.string(dict["Level"])
                ?? JSONSearch.string(dict["Type"])
                ?? JSONSearch.string(dict["Period"])
                ?? ""
            guard let percent = JSONSearch.number(dict["Percent"])
                ?? JSONSearch.number(dict["UsedPercent"])
                ?? JSONSearch.number(dict["UsagePercent"])
            else { continue }

            let identity = windowIdentity(level)
            guard seen.insert(identity.id).inserted else { continue }

            items.append((
                identity.rank,
                QuotaWindow(
                    id: identity.id,
                    title: identity.title,
                    usedRatio: percent / 100,
                    resetsAt: JSONSearch.date(dict["ResetTime"])
                        ?? JSONSearch.date(dict["ResetTimestamp"]))))
        }

        items.sort { $0.rank < $1.rank }
        return CodingPlanDetails(status: status, windows: items.map(\.window))
    }

    private static func windowIdentity(_ level: String) -> (id: String, title: String, rank: Int) {
        let normalized = level.lowercased().replacingOccurrences(of: "_", with: "-")
        if normalized.contains("session") || normalized.contains("5-hour") || normalized == "5h" {
            return ("5h", "每 5 小时", 0)
        }
        if normalized.contains("week") {
            return ("weekly", "每周", 1)
        }
        if normalized.contains("month") {
            return ("monthly", "每月", 2)
        }
        if level.isEmpty {
            return ("quota", "额度", 3)
        }
        return (level, level, 3)
    }

    // MARK: - 节省计划

    struct SavingsPlanDetails: Codable, Equatable {
        let total: Double?
        let remaining: Double?
        let deductedThisMonth: Double?
        let expiresAt: Date?
    }

    /// 节省计划的获取结果。
    ///
    /// `incomplete` 表示这一轮没查全（超时、连接中断等）：这类快照不能整份覆盖缓存，
    /// 否则上次的「节省计划剩余」会被本轮的账户余额顶掉，界面上只剩一个 ¥0.00。
    struct SavingsFetchOutcome: Equatable {
        var details: SavingsPlanDetails?
        var incomplete: Bool
    }

    /// 这一轮没查成、下次可能成功（超时、连接中断、5xx）才值得保留上次的数字。
    /// 权限、参数、响应结构这类问题说明账号本来就拿不到这项数据，照常降级即可。
    static func isTransient(_ error: QuotaError) -> Bool {
        switch error {
        case .missingCredential, .invalidCredential, .sessionExpired, .decoding:
            return false
        case let .network(message):
            // call() 对没有错误信封的 HTTP 4xx 会抛「HTTP 404」这类文案。
            return !message.hasPrefix("HTTP 4")
        case .api:
            return true
        }
    }

    // MARK: - 节省计划缓存

    /// 节省计划结果的本地缓存。
    ///
    /// 控制台「精简模式」的接口一次就能返回剩余/总额，正常路径不需要缓存。
    /// 这份缓存只用于接口暂时失败时顶上：总比把卡片上的「节省计划剩余」洗掉、
    /// 或者退回逐页翻账单要好。
    struct SavingsPlanCache: Codable, Equatable {
        var details: SavingsPlanDetails?
        var fetchedAt: Date
        /// 缓存属于哪个账号。AK ID 的散列，不落原文；换账号后旧节省计划不能继续显示。
        var credentialTag: String?
    }

    /// 缓存文件位置。与小组件共用容器，主应用和扩展都能读写。
    static var defaultSavingsCacheURL: URL? {
        SharedStore.containerURL?.appendingPathComponent("volcengine-savings.json")
    }

    /// 用来判断缓存属于哪个账号。只存散列，不把 AK ID 原文写进缓存文件。
    static func savingsCredentialTag(_ credential: ProviderCredential) -> String? {
        credential["accessKeyId"].map(VolcengineSigner.sha256Hex)
    }

    static func loadSavingsCache(from url: URL?) -> SavingsPlanCache? {
        guard let url, let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(SavingsPlanCache.self, from: data)
    }

    static func saveSavingsCache(_ cache: SavingsPlanCache, to url: URL?) {
        guard let url else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(cache) else { return }
        try? data.write(to: url, options: .atomic)
    }

    /// 查询节省计划。
    ///
    /// 优先用控制台订阅页「精简模式」的同一个接口：一次请求直接返回
    /// `AvailableAmount` / `TotalAmount`，不用逐页翻账单，点击刷新也能秒回。
    /// 接口失败时退回上次缓存；连缓存都没有才走旧的账单估算（慢，但能出数）。
    static func fetchSavingsSummary(
        credential: ProviderCredential,
        session: URLSession,
        now: Date,
        cacheURL: URL? = nil
    ) async -> SavingsFetchOutcome {
        let credentialTag = savingsCredentialTag(credential)
        do {
            let details = try await fetchSavingPlansFromConsole(
                credential: credential,
                session: session,
                now: now)
            saveSavingsCache(
                SavingsPlanCache(
                    details: details,
                    fetchedAt: now,
                    credentialTag: credentialTag),
                to: cacheURL)
            return SavingsFetchOutcome(details: details, incomplete: false)
        } catch {
            // 控制台接口这次没查成：有缓存就用上次的数字，别让刷新变慢或把行洗掉。
            if let cache = loadSavingsCache(from: cacheURL),
               cache.credentialTag == credentialTag
            {
                return SavingsFetchOutcome(details: cache.details, incomplete: false)
            }
            // 连缓存都没有才退回逐页账单估算（旧实现）。
            let outcome = await fetchSavingsSummaryFromNetwork(
                credential: credential,
                session: session,
                now: now)
            if !outcome.incomplete {
                saveSavingsCache(
                    SavingsPlanCache(
                        details: outcome.details,
                        fetchedAt: now,
                        credentialTag: credentialTag),
                    to: cacheURL)
            }
            return outcome
        }
    }

    // MARK: - 控制台节省计划接口

    /// 控制台订阅页「精简模式」背后的接口。
    ///
    /// 服务名/版本取自费用中心前端的真实请求（`bill_volcano_engine` /
    /// `2020-01-01`），请求体必须是表单编码。返回的 `AvailableAmount` 就是
    /// 控制台上 `¥19.06 / ¥80.00` 里的剩余金额，`TotalAmount` 是总额。
    static func fetchSavingPlansFromConsole(
        credential: ProviderCredential,
        session: URLSession,
        now: Date
    ) async throws -> SavingsPlanDetails? {
        var plans: [SavingPlanSummary] = []
        var offset = 0
        for _ in 0..<10 {
            let response = try await callConsoleAPI(
                credential: credential,
                action: "ListSavingPlanConsoleAPI",
                version: "2020-01-01",
                service: "bill_volcano_engine",
                form: [("Offset", String(offset)), ("Limit", "10")],
                session: session,
                now: now)
            if let apiError = response.error {
                throw quotaError(for: apiError)
            }
            guard let result = response.result else {
                throw QuotaError.decoding("节省计划响应里没有 Result")
            }
            let rows = result["List"] as? [Any] ?? []
            plans += rows.compactMap(savingPlanSummary(from:))
            let total = Int(JSONSearch.number(result["Total"]) ?? 0)
            offset += rows.count
            if rows.isEmpty || offset >= total { break }
        }
        return combineSavingPlans(plans, now: now)
    }

    struct SavingPlanSummary: Equatable {
        var total: Double
        var available: Double
        var expiresAt: Date?
    }

    static func savingPlanSummary(from row: Any) -> SavingPlanSummary? {
        guard let dict = row as? [String: Any],
              (JSONSearch.string(dict["Product"]) ?? "")
                  .caseInsensitiveCompare("AI-SavingsPlans") == .orderedSame,
              let available = JSONSearch.number(dict["AvailableAmount"]),
              let total = JSONSearch.number(dict["TotalAmount"])
                  ?? JSONSearch.number(dict["PromiseAmount"])
        else { return nil }
        let expiresAt: Date?
        if let end = JSONSearch.number(dict["EndTime"]), end > 0 {
            expiresAt = Date(timeIntervalSince1970: end)
        } else {
            expiresAt = nil
        }
        return SavingPlanSummary(total: total, available: available, expiresAt: expiresAt)
    }

    /// 多个节省计划合并成一块（界面只画一行）。过期的不计入总额和剩余。
    static func combineSavingPlans(
        _ plans: [SavingPlanSummary],
        now: Date
    ) -> SavingsPlanDetails? {
        let active = plans.filter { $0.expiresAt.map { $0 > now } ?? true }
        guard !active.isEmpty else { return nil }
        return SavingsPlanDetails(
            total: active.reduce(0) { $0 + $1.total },
            remaining: active.reduce(0) { $0 + $1.available },
            deductedThisMonth: nil,
            expiresAt: active.compactMap(\.expiresAt).min())
    }

    /// 调控制台接口：表单编码的 POST，签名里也要用同样的 content-type。
    static func callConsoleAPI(
        credential: ProviderCredential,
        action: String,
        version: String,
        service: String,
        form: [(String, String)],
        session: URLSession,
        now: Date
    ) async throws -> APIResponse {
        guard let accessKey = credential["accessKeyId"] else {
            throw QuotaError.missingCredential("Access Key ID")
        }
        guard let secretKey = credential["secretAccessKey"] else {
            throw QuotaError.missingCredential("Secret Access Key")
        }

        let contentType = "application/x-www-form-urlencoded"
        let bodyData = FormEncoding.body(form)
        let body = String(decoding: bodyData, as: UTF8.self)
        let signed = VolcengineSigner.sign(
            method: "POST",
            host: host,
            query: [("Action", action), ("Version", version)],
            body: body,
            accessKey: accessKey,
            secretKey: secretKey,
            region: region,
            service: service,
            contentType: contentType,
            date: now)

        var components = URLComponents()
        components.scheme = "https"
        components.host = host
        components.path = "/"
        components.percentEncodedQuery = signed.queryString
        guard let url = components.url else {
            throw QuotaError.network("无法构造请求地址")
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        for (name, value) in signed.headers {
            request.setValue(value, forHTTPHeaderField: name)
        }
        request.httpBody = bodyData
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, http) = try await ProviderHTTP.send(request, session: session)
        let status = http?.statusCode

        let object: Any
        do {
            object = try ProviderHTTP.jsonObject(from: data)
        } catch {
            if let status, !(200..<300).contains(status) {
                throw QuotaError.network("HTTP \(status)")
            }
            throw error
        }
        guard let root = object as? [String: Any] else {
            throw QuotaError.decoding("火山引擎响应不是 JSON 对象")
        }

        let response = makeResponse(from: root)
        if let status {
            if status == 401 || status == 403, response.error == nil {
                throw QuotaError.invalidCredential("火山引擎拒绝了 Access Key（HTTP \(status)）")
            }
            if !(200..<300).contains(status), response.error == nil {
                throw QuotaError.network("HTTP \(status)")
            }
        }
        return response
    }

    /// 旧的节省计划估算（实例列表 + 逐月账单），只作为控制台接口不可用时的兜底。
    ///
    /// 费用中心没有「查节省计划剩余额度」的公开接口：
    /// - 实例接口（`ListAvailableInstances`）给出配置编码，例如
    ///   `AI_SavingsPlans_pack_80_1m`，从中解析总额（80 元）；
    /// - 抵扣金额只在账单明细口径（`GroupPeriod=2`）里有值，汇总口径全是空串，
    ///   所以必须按账期逐页累加 `SavingPlanDeductionDiscountAmount`。
    ///
    /// 剩余 = 总额 − 生效期内账单累计抵扣。账单是 T+1 的，结果会比控制台略滞后。
    /// 某一个环节这次没查成时退回能拿到的部分，并把 `incomplete` 标出来，
    /// 由调用方决定不要用这份残缺数据覆盖上次的成功结果。
    static func fetchSavingsSummaryFromNetwork(
        credential: ProviderCredential,
        session: URLSession,
        now: Date
    ) async -> SavingsFetchOutcome {
        let instanceResponse: APIResponse
        do {
            instanceResponse = try await call(
                credential: credential,
                action: "ListAvailableInstances",
                version: billingVersion,
                service: "billing",
                method: "POST",
                body: #"{"MaxResults":100}"#,
                extraQuery: [],
                session: session,
                now: now)
        } catch {
            let quotaError = error as? QuotaError ?? .network(error.localizedDescription)
            return SavingsFetchOutcome(details: nil, incomplete: isTransient(quotaError))
        }
        if let apiError = instanceResponse.error {
            // 没有账单权限是常态，不算「没查成」。
            return SavingsFetchOutcome(
                details: nil,
                incomplete: isTransient(quotaError(for: apiError)))
        }
        guard let instanceResult = instanceResponse.result else {
            return SavingsFetchOutcome(details: nil, incomplete: true)
        }

        struct Plan {
            let id: String
            let total: Double?
            let begin: Date?
            let expiresAt: Date?
            let status: String
        }

        let rows = instanceResult["InstanceList"] as? [Any] ?? []
        let plans: [Plan] = rows.compactMap { row in
            guard let dict = row as? [String: Any],
                  let product = JSONSearch.string(dict["Product"]),
                  product.caseInsensitiveCompare("AI-SavingsPlans") == .orderedSame,
                  let id = JSONSearch.string(dict["InstanceID"])
            else { return nil }
            return Plan(
                id: id,
                total: totalFromConfigurationCode(
                    JSONSearch.string(dict["ConfigurationCode"]) ?? ""),
                begin: parseInstanceDate(JSONSearch.string(dict["BeginTime"])),
                expiresAt: parseInstanceDate(JSONSearch.string(dict["ExpiredTime"])),
                status: JSONSearch.string(dict["Status"]) ?? "")
        }
        let running = plans.filter { $0.status.lowercased() == "running" }
        let active = running.isEmpty ? plans : running
        guard !active.isEmpty else {
            return SavingsFetchOutcome(details: nil, incomplete: false)
        }

        let currentMonth = billPeriod(for: now)
        var months = Set<String>([currentMonth])
        for plan in active {
            guard let begin = plan.begin else { continue }
            let end = min(now, plan.expiresAt ?? now)
            months.formUnion(billPeriods(from: begin, to: end))
        }
        let sortedMonths = months.sorted()
        // 计划跨度太长时逐月翻账单太贵，只保留本月抵扣，不估算剩余。
        let canEstimateRemaining = sortedMonths.count <= 6

        var deductionsByPlan: [String: Double] = [:]
        var deductedThisMonth: Double?
        var failed = false
        var transientFailure = false
        var hasUnattributedDeduction = false

        for month in sortedMonths {
            let monthResult: MonthDeductions
            switch await deductionTotals(
                month: month,
                credential: credential,
                session: session,
                now: now)
            {
            case let .success(result):
                monthResult = result
            case let .failure(error):
                failed = true
                transientFailure = transientFailure || isTransient(error)
                continue
            }
            for (planID, value) in monthResult.byPlan {
                deductionsByPlan[planID, default: 0] += value
            }
            hasUnattributedDeduction = hasUnattributedDeduction || monthResult.hasUnattributed
            if month == currentMonth {
                deductedThisMonth = monthResult.all
            }
        }

        let hasAllTotals = active.allSatisfy { $0.total != nil }
        let total = hasAllTotals
            ? active.compactMap(\.total).reduce(0, +)
            : nil

        var remaining: Double?
        if canEstimateRemaining,
           !failed,
           !hasUnattributedDeduction,
           let total
        {
            let consumed = active.reduce(0.0) { partial, plan in
                partial + (deductionsByPlan[plan.id] ?? 0)
            }
            remaining = max(0, total - consumed)
        }

        let incomplete = transientFailure && remaining == nil
        guard total != nil || remaining != nil || (deductedThisMonth ?? 0) > 0 else {
            return SavingsFetchOutcome(details: nil, incomplete: incomplete)
        }
        return SavingsFetchOutcome(
            details: SavingsPlanDetails(
                total: total,
                remaining: remaining,
                deductedThisMonth: deductedThisMonth,
                expiresAt: active.compactMap(\.expiresAt).min()),
            incomplete: incomplete)
    }

    /// 从 `AI_SavingsPlans_pack_80_1m` 这样的配置编码里解析总额（80）。
    static func totalFromConfigurationCode(_ code: String) -> Double? {
        let parts = code.split(separator: "_")
        guard let index = parts.firstIndex(of: "pack"), parts.count > index + 1 else {
            return nil
        }
        return Double(parts[index + 1])
    }

    static func parseInstanceDate(_ text: String?) -> Date? {
        guard let text, !text.isEmpty else { return nil }
        let formatter = ISO8601DateFormatter()
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: text)
    }

    /// 北京时间下从 `start` 到 `end`（含两端）覆盖的账期列表，最多 24 个。
    static func billPeriods(from start: Date, to end: Date) -> [String] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        guard let startMonth = calendar.date(
                from: calendar.dateComponents([.year, .month], from: start)),
              let endMonth = calendar.date(
                from: calendar.dateComponents([.year, .month], from: end))
        else { return [] }

        var periods: [String] = []
        var cursor = startMonth
        while cursor <= endMonth, periods.count < 24 {
            let parts = calendar.dateComponents([.year, .month], from: cursor)
            periods.append(String(format: "%04d-%02d", parts.year ?? 1970, parts.month ?? 1))
            guard let next = calendar.date(byAdding: .month, value: 1, to: cursor) else {
                break
            }
            cursor = next
        }
        return periods
    }

    struct MonthDeductions {
        var all: Double = 0
        var byPlan: [String: Double] = [:]
        /// 有抵扣金额但没带节省计划实例 ID 的行。出现时剩余金额不再可信。
        var hasUnattributed = false
    }

    /// 一个月账单明细里的节省计划抵扣合计。
    /// 失败或超过 3000 行未翻完时返回失败，并带上原因，供调用方区分「没权限」和「这次没查成」。
    static func deductionTotals(
        month: String,
        credential: ProviderCredential,
        session: URLSession,
        now: Date
    ) async -> Result<MonthDeductions, QuotaError> {
        var result = MonthDeductions()
        var offset = 0
        var pages = 0
        while pages < 10 {
            let body = "{\"BillPeriod\":\"\(month)\",\"GroupPeriod\":2," +
                "\"GroupTerm\":0,\"Limit\":300,\"Offset\":\(offset)," +
                "\"NeedRecordNum\":1,\"IgnoreZero\":0}"
            let response: APIResponse
            do {
                response = try await call(
                    credential: credential,
                    action: "ListBillDetail",
                    version: billingVersion,
                    service: "billing",
                    method: "POST",
                    body: body,
                    extraQuery: [],
                    session: session,
                    now: now)
            } catch {
                return .failure(error as? QuotaError ?? .network(error.localizedDescription))
            }
            if let apiError = response.error {
                return .failure(quotaError(for: apiError))
            }
            guard let listResult = response.result else {
                return .failure(.decoding("账单明细响应里没有 Result"))
            }

            let rows = listResult["List"] as? [Any] ?? []
            for row in rows {
                guard let dict = row as? [String: Any],
                      let value = JSONSearch.number(
                        dict["SavingPlanDeductionDiscountAmount"]),
                      value != 0
                else { continue }
                result.all += value
                if let planID = JSONSearch.string(dict["SavingPlanDeductionSpID"]) {
                    result.byPlan[planID, default: 0] += value
                } else {
                    result.hasUnattributed = true
                }
            }

            pages += 1
            offset += 300
            let total = Int(JSONSearch.number(listResult["Total"]) ?? -1)
            if rows.count < 300 { return .success(result) }
            if total >= 0, offset >= total { return .success(result) }
        }
        return .failure(.network("账单明细超过 3000 行未翻完"))
    }

    /// 费用中心按北京时间切账期，格式 `yyyy-MM`。
    static func billPeriod(for date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        let parts = calendar.dateComponents([.year, .month], from: date)
        return String(
            format: "%04d-%02d",
            parts.year ?? 1970,
            parts.month ?? 1)
    }

    /// 把余额、套餐与节省计划合并成一个快照。
    ///
    /// 有节省计划时它排在第一块（没有套餐窗口时作为卡片主数字），最后是账户余额。
    /// 剩余金额能算出来时不再单列本月抵扣：它是「总额 − 剩余」，卡片上再放一遍
    /// 只是重复数字；只有剩余算不出来时，抵扣行才作为兜底信息保留。
    static func combine(
        balance: BalanceDetails?,
        plan: CodingPlanDetails?,
        savings: SavingsPlanDetails? = nil,
        isPartial: Bool = false,
        now: Date = Date()
    ) -> QuotaSnapshot {
        let hasPlan = !(plan?.windows.isEmpty ?? true)
        var packages: [ResourcePackageInfo] = []
        var hasSavingsRemaining = false
        if let savings, let remaining = savings.remaining, let total = savings.total {
            hasSavingsRemaining = true
            packages.append(ResourcePackageInfo(
                remaining: remaining,
                total: total,
                unit: "CNY",
                label: "节省计划剩余",
                expiresAt: savings.expiresAt))
        }
        if !hasSavingsRemaining,
           let deducted = savings?.deductedThisMonth,
           deducted > 0
        {
            packages.append(ResourcePackageInfo(
                remaining: deducted,
                total: nil,
                unit: "CNY",
                label: "本月节省计划抵扣"))
        }
        if let balance {
            packages.append(ResourcePackageInfo(
                remaining: balance.available,
                total: nil,
                unit: "CNY",
                label: "账户可用余额"))
        }
        let savingsAvailable = (savings?.remaining ?? 0) > 0
        return QuotaSnapshot(
            planName: hasPlan ? "Coding Plan" : nil,
            // 有套餐时统一写 VALID，避免卡片右上角把正常状态标成橙色。
            status: hasPlan ? "VALID" : nil,
            isAvailable: balance.map { $0.available > 0 || savingsAvailable },
            windows: plan?.windows ?? [],
            resourcePackages: packages,
            updatedAt: now,
            isPartial: isPartial)
    }

    // MARK: - 并发兜底

    private static func outcome(
        _ operation: @escaping @Sendable () async throws -> APIResponse
    ) async -> Result<APIResponse, Error> {
        do {
            return .success(try await operation())
        } catch let error as QuotaError {
            return .failure(error)
        } catch {
            return .failure(QuotaError.network(error.localizedDescription))
        }
    }
}
