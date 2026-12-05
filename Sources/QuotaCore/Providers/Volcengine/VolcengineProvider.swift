import Foundation

/// 火山引擎（方舟）额度来源。
///
/// 火山引擎控制面接口用 Access Key 签名，不认普通 API Key。这里同时查三项：
///
/// - `QueryBalanceAcct`（billing，GET）：账户可用余额；
/// - `GetCodingPlanUsage`（ark，POST）：Coding Plan 的 5 小时 / 每周 / 每月额度；
/// - `ListBillDetail`（billing，POST）：本月节省计划抵扣金额。
///
/// 三项互相独立：AK 只授予了其中一部分权限时，其余失败不影响已有数据。
/// 套餐未开通（`ResourceNotFound.Plan` 或状态为 `Reclaimed`）不算错误，只显示其余数据。
/// 节省计划没有查询剩余额度的公开接口，账单里只有「已抵扣金额」，所以只能展示本月抵扣。
///
/// 说明：`GetCodingPlanUsage` 未出现在公开文档里，社区实测可用（2026-12 复核网关
/// 已识别该 Action）。返回的 `Percent` 是 0...100 的已用百分比，
/// `ResetTimestamp` 为 epoch 秒（出现毫秒量级时按毫秒处理）。
public enum VolcengineProvider: QuotaProvider {
    public static let metadata = ProviderMetadata(
        id: ProviderID("volcengine"),
        vendor: "火山引擎",
        plan: "方舟用量",
        summary: "查询火山方舟 Coding Plan 的 5 小时 / 每周 / 每月额度，并显示账户可用余额。",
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
        try await fetchSnapshot(credential: credential, session: .shared)
    }

    /// 带 session 的版本供单测注入 URLProtocol；生产路径用 `.shared`。
    static func fetchSnapshot(
        credential: ProviderCredential,
        session: URLSession,
        now: Date = Date()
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
        // 节省计划抵扣是账单口径的附加信息，失败不影响余额与套餐。
        async let savingsOutcome = outcome {
            try await call(
                credential: credential,
                action: "ListBillDetail",
                version: billingVersion,
                service: "billing",
                method: "POST",
                body: savingsRequestBody(period: billPeriod(for: now)),
                extraQuery: [],
                session: session,
                now: now)
        }
        let (balanceResponse, planResponse, savingsResponse) =
            await (balanceOutcome, planOutcome, savingsOutcome)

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

        // 没有账单权限、接口报错、或本月没有抵扣，都只是没有这项数据。
        var savingsDeduction: Double?
        if case let .success(response) = savingsResponse,
           response.error == nil,
           let result = response.result
        {
            savingsDeduction = parseSavingsDeduction(result)
        }

        guard balance != nil || plan != nil else {
            throw balanceError ?? planError ?? QuotaError.decoding("没有拿到余额或套餐额度")
        }

        return combine(
            balance: balance,
            plan: plan,
            savingsDeduction: savingsDeduction,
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

    /// 本月节省计划抵扣金额。
    ///
    /// 费用中心没有「查节省计划实例/剩余额度」的公开接口，账单明细里只有已抵扣金额
    /// （`SavingPlanDeductionDiscountAmount`）。这里按产品汇总查询当月账期，把每行的
    /// 抵扣金额相加；没有抵扣或字段缺失时返回 nil。
    static func parseSavingsDeduction(_ result: [String: Any]) -> Double? {
        guard let rows = result["List"] as? [Any] else { return nil }
        var total = 0.0
        for row in rows {
            guard let dict = row as? [String: Any] else { continue }
            if let value = JSONSearch.number(dict["SavingPlanDeductionDiscountAmount"]) {
                total += value
            }
        }
        return total > 0 ? total : nil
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

    /// `ListBillDetail` 是 POST 接口，业务参数放在 JSON 体里。
    /// 按账期 + 产品汇总，行数等于产品数，不需要翻页。
    static func savingsRequestBody(period: String) -> String {
        #"{"BillPeriod":"\#(period)","GroupPeriod":0,"GroupTerm":2,"Limit":300,"NeedRecordNum":0,"IgnoreZero":0}"#
    }

    /// 把余额、套餐与节省计划抵扣合并成一个快照：
    /// 余额在前（没有套餐时作为主数字），节省计划抵扣作为附加行。
    ///
    /// 没有套餐时只显示余额；只有套餐、余额接口没权限时也能正常展示窗口。
    static func combine(
        balance: BalanceDetails?,
        plan: CodingPlanDetails?,
        savingsDeduction: Double? = nil,
        now: Date = Date()
    ) -> QuotaSnapshot {
        let hasPlan = !(plan?.windows.isEmpty ?? true)
        var packages: [ResourcePackageInfo] = []
        if let balance {
            packages.append(ResourcePackageInfo(
                remaining: balance.available,
                total: nil,
                unit: "CNY",
                label: "账户可用余额"))
        }
        if let savingsDeduction, savingsDeduction > 0 {
            packages.append(ResourcePackageInfo(
                remaining: savingsDeduction,
                total: nil,
                unit: "CNY",
                label: "本月节省计划抵扣"))
        }
        return QuotaSnapshot(
            planName: hasPlan ? "Coding Plan" : nil,
            // 有套餐时统一写 VALID，避免卡片右上角把正常状态标成橙色。
            status: hasPlan ? "VALID" : nil,
            isAvailable: balance.map { $0.available > 0 },
            windows: plan?.windows ?? [],
            resourcePackages: packages,
            updatedAt: now)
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
