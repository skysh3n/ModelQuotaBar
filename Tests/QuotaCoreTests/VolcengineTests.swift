import Foundation
@testable import QuotaCore

enum VolcengineTests {
    static let suite = TestSuite("火山引擎 · 签名与解析", [
        ("GET 余额签名与官方算法一致", testGetSignature),
        ("POST 套餐签名与官方算法一致", testPostSignature),
        ("解析账户余额", testParseBalance),
        ("解析 Coding Plan 三个窗口并排序", testParseCodingPlan),
        ("Reclaimed 状态视为未开通", testReclaimed),
        ("余额 + 套餐 + 节省计划合并快照", testCombine),
        ("解析节省计划配置编码", testSavingsConfigurationCode),
        ("账期按北京时间切月", testBillPeriod),
        ("缺少 AK/SK 在请求前报错", testMissingCredentials),
        ("元数据与凭据字段", testMetadata),
    ])

    // MARK: - 签名

    private static let fixedDate = ISO8601DateFormatter().date(from: "2026-12-05T10:20:30Z")!

    static func testGetSignature() throws {
        let signed = VolcengineSigner.sign(
            method: "GET",
            host: "open.volcengineapi.com",
            query: [("Action", "QueryBalanceAcct"), ("Version", "2022-01-01")],
            body: "",
            accessKey: "AKTEST123",
            secretKey: "SKTEST456",
            region: "cn-beijing",
            service: "billing",
            date: fixedDate)

        try Expect.equal(
            signed.queryString,
            "Action=QueryBalanceAcct&Version=2022-01-01")
        try Expect.equal(
            signed.headers["Authorization"],
            "HMAC-SHA256 Credential=AKTEST123/20261205/cn-beijing/billing/request, " +
            "SignedHeaders=host;x-date, " +
            "Signature=816e11f210081ec25c5bbc54418bafe60dbba9029bed67d12e5a660b642a88cf")
    }

    static func testPostSignature() throws {
        let signed = VolcengineSigner.sign(
            method: "POST",
            host: "open.volcengineapi.com",
            query: [
                ("Action", "GetCodingPlanUsage"),
                ("Region", "cn-beijing"),
                ("Version", "2024-01-01"),
            ],
            body: "{}",
            accessKey: "AKTEST123",
            secretKey: "SKTEST456",
            region: "cn-beijing",
            service: "ark",
            date: fixedDate)

        // 规范查询串必须按参数名排序。
        try Expect.equal(
            signed.queryString,
            "Action=GetCodingPlanUsage&Region=cn-beijing&Version=2024-01-01")
        try Expect.equal(
            signed.headers["Authorization"],
            "HMAC-SHA256 Credential=AKTEST123/20261205/cn-beijing/ark/request, " +
            "SignedHeaders=content-type;host;x-content-sha256;x-date, " +
            "Signature=1c71e2491fdb73c3a5187188b2a9cb350ff71f7903e98fd34008e5c8e06ad1fc")
        try Expect.equal(signed.headers["X-Content-Sha256"], VolcengineSigner.sha256Hex("{}"))
        try Expect.equal(signed.headers["Content-Type"], "application/json")
    }

    // MARK: - 解析

    static func testParseBalance() throws {
        let result = try jsonObject("""
        {
          "AccountID": 21000000,
          "ArrearsBalance": "0",
          "AvailableBalance": "77.01",
          "CashBalance": "83.01",
          "CreditLimit": "0.01",
          "FreezeAmount": "5.01"
        }
        """) as? [String: Any]
        let details = try Expect.notNil(VolcengineProvider.parseBalance(try Expect.notNil(result)))
        try Expect.equal(details.available, 77.01, accuracy: 1e-9)
        try Expect.equal(try Expect.notNil(details.cash), 83.01, accuracy: 1e-9)
        try Expect.equal(try Expect.notNil(details.credit), 0.01, accuracy: 1e-9)
        try Expect.equal(try Expect.notNil(details.freeze), 5.01, accuracy: 1e-9)
    }

    static func testParseCodingPlan() throws {
        let result = try jsonObject(codingPlanJSON) as? [String: Any]
        let plan = VolcengineProvider.parseCodingPlan(try Expect.notNil(result))

        try Expect.equal(plan.status, "Active")
        try Expect.equal(plan.windows.map(\.id), ["5h", "weekly", "monthly"])
        try Expect.equal(try Expect.notNil(plan.windows.first).usedRatio, 0.44, accuracy: 1e-9)
        try Expect.equal(try Expect.notNil(plan.windows.dropFirst().first).usedRatio, 0.53, accuracy: 1e-9)
        _ = try Expect.notNil(try Expect.notNil(plan.windows.first).resetsAt)
    }

    static func testReclaimed() throws {
        let result = try jsonObject(#"{"Status":"Reclaimed","QuotaUsage":[]}"#) as? [String: Any]
        let plan = VolcengineProvider.parseCodingPlan(try Expect.notNil(result))
        try Expect.isTrue(plan.isReclaimed)
        try Expect.isTrue(plan.windows.isEmpty)
    }

    static func testCombine() throws {
        let balanceResult = try jsonObject(#"{"AvailableBalance":"77.01","CashBalance":"83.01"}"#) as? [String: Any]
        let planResult = try jsonObject(codingPlanJSON) as? [String: Any]
        let savings = VolcengineProvider.SavingsPlanDetails(
            total: 800,
            remaining: 576.4,
            deductedThisMonth: 12.5,
            expiresAt: fixedDate)
        let snapshot = VolcengineProvider.combine(
            balance: VolcengineProvider.parseBalance(try Expect.notNil(balanceResult)),
            plan: VolcengineProvider.parseCodingPlan(try Expect.notNil(planResult)),
            savings: savings,
            now: fixedDate)

        try Expect.equal(snapshot.planName, "Coding Plan")
        try Expect.equal(snapshot.status, "VALID")
        try Expect.equal(snapshot.isAvailable, true)
        try Expect.equal(snapshot.windows.count, 3)
        // 节省计划在最前（无套餐时当主数字）；剩余能算出来时不再单列本月抵扣。
        try Expect.equal(snapshot.resourcePackages.map(\.label), ["节省计划剩余", "账户可用余额"])
        let planPackage = try Expect.notNil(snapshot.resourcePackages.first)
        try Expect.equal(planPackage.remaining, 576.4, accuracy: 1e-9)
        try Expect.equal(try Expect.notNil(planPackage.total), 800, accuracy: 1e-9)
        try Expect.equal(planPackage.expiresAt, fixedDate)
        let balance = try Expect.notNil(snapshot.resourcePackages.last)
        try Expect.equal(balance.label, "账户可用余额")
        try Expect.equal(balance.remaining, 77.01, accuracy: 1e-9)
        try Expect.equal(balance.unit, "CNY")

        // 只有余额时：没有窗口，卡片走余额 hero；有节省计划时它排第一。
        let balanceOnly = VolcengineProvider.combine(
            balance: VolcengineProvider.parseBalance(try Expect.notNil(balanceResult)),
            plan: nil,
            savings: savings,
            now: fixedDate)
        try Expect.isNil(balanceOnly.planName)
        try Expect.isTrue(balanceOnly.windows.isEmpty)
        try Expect.equal(balanceOnly.resourcePackages.count, 2)
        try Expect.equal(balanceOnly.resourcePackages.first?.label, "节省计划剩余")

        // 没有节省计划时只有余额一块。
        let noSavings = VolcengineProvider.combine(
            balance: VolcengineProvider.parseBalance(try Expect.notNil(balanceResult)),
            plan: nil,
            now: fixedDate)
        try Expect.equal(noSavings.resourcePackages.count, 1)
    }

    static func testSavingsConfigurationCode() throws {
        try Expect.equal(
            VolcengineProvider.totalFromConfigurationCode("AI_SavingsPlans_pack_80_1m"),
            80)
        try Expect.equal(
            VolcengineProvider.totalFromConfigurationCode("AI_SavingsPlans_pack_800.50_12m"),
            800.5)
        try Expect.isNil(VolcengineProvider.totalFromConfigurationCode("AI_SavingsPlans"))
    }

    static func testBillPeriod() throws {
        try Expect.equal(VolcengineProvider.billPeriod(for: fixedDate), "2026-12")
        // 北京时间 12 月 1 日 00:30（UTC 仍是 11 月 30 日）也算 12 月账期。
        let boundary = ISO8601DateFormatter().date(from: "2026-11-30T16:30:00Z")!
        try Expect.equal(VolcengineProvider.billPeriod(for: boundary), "2026-12")
        let november = ISO8601DateFormatter().date(from: "2026-11-30T15:59:59Z")!
        try Expect.equal(VolcengineProvider.billPeriod(for: november), "2026-11")

        // 跨月计划要覆盖生效月到失效月的每个账期。
        let start = ISO8601DateFormatter().date(from: "2026-12-05T16:34:36+08:00")!
        let end = ISO8601DateFormatter().date(from: "2027-01-05T15:59:59+08:00")!
        try Expect.equal(
            VolcengineProvider.billPeriods(from: start, to: end),
            ["2026-12", "2027-01"])
    }

    static func testMissingCredentials() throws {
        for credential in [
            ProviderCredential(),
            ProviderCredential(["accessKeyId": "ak-only"]),
        ] {
            let semaphore = DispatchSemaphore(value: 0)
            var captured: Error?
            Task {
                do {
                    _ = try await VolcengineProvider.fetchSnapshot(credential: credential)
                } catch {
                    captured = error
                }
                semaphore.signal()
            }
            _ = semaphore.wait(timeout: .now() + 5)

            let error = try Expect.notNil(captured, "应当抛出 missingCredential")
            guard case QuotaError.missingCredential = error else {
                throw AssertionFailure(
                    message: "应为 missingCredential，实际 \(error)",
                    file: #filePath, line: #line)
            }
        }
    }

    static func testMetadata() throws {
        let descriptor = try Expect.notNil(
            ProviderRegistry.descriptor(for: ProviderID("volcengine")))
        try Expect.equal(descriptor.metadata.vendor, "火山引擎")
        try Expect.equal(descriptor.credentialFields.map(\.id), ["accessKeyId", "secretAccessKey"])
        try Expect.equal(descriptor.credentialFields.last?.kind, .secret)
        _ = try Expect.notNil(descriptor.metadata.consoleURL)
    }

    static let codingPlanJSON = """
    {
      "Status": "Active",
      "QuotaUsage": [
        {"Level": "weekly", "Percent": 53, "ResetTimestamp": 1798672800},
        {"Level": "session", "Percent": 44, "ResetTimestamp": 1798620000},
        {"Level": "monthly", "Percent": 12, "ResetTimestamp": 1801351200}
      ]
    }
    """
}

// MARK: - 网络

enum VolcengineNetworkTests {
    static let suite = TestSuite("火山引擎 · 网络请求", [
        ("并发查余额与套餐并合并", testSuccessCombines),
        ("节省计划走控制台精简接口", testSavingPlanUsesConsoleAPI),
        ("控制台接口失败时用缓存顶上", testSavingsFallsBackToCache),
        ("节省计划剩余按实例与账单算出", testSavingsPlanTotalAndRemaining),
        ("账单明细超时时标记部分数据", testSavingsDetailTimeoutMarksPartial),
        ("账单明细无权限时不标记部分数据", testSavingsDetailDeniedNotPartial),
        ("抵扣行缺少实例 ID 时只显示本月抵扣", testSavingsRemainingUnavailable),
        ("没有节省计划时不显示附加行", testNoSavingsRow),
        ("账单无权限时不影响其它数据", testSavingsDeniedIgnored),
        ("套餐未开通时仍显示余额", testPlanNotSubscribed),
        ("余额无权限时仍显示套餐", testBalanceDeniedStillShowsPlan),
        ("两边都鉴权失败时报凭据无效", testBothInvalidCredential),
    ])

    /// 控制台「精简模式」的接口一次返回剩余/总额，不应该再去翻账单明细。
    static func testSavingPlanUsesConsoleAPI() throws {
        defer { MockURLProtocol.handler = nil }
        var consoleContentType: String?
        var requestedBillDetail = false
        MockURLProtocol.handler = { request in
            switch action(of: request) {
            case "QueryBalanceAcct":
                return response(200, balanceJSON, request)
            case "GetCodingPlanUsage":
                return response(200, planEnvelopeJSON, request)
            case "ListSavingPlanConsoleAPI":
                consoleContentType = request.value(forHTTPHeaderField: "Content-Type")
                guard request.httpMethod == "POST" else {
                    return response(400, "{}", request)
                }
                return response(200, savingPlanConsoleJSON, request)
            case "ListBillDetail":
                requestedBillDetail = true
                return response(500, "{}", request)
            default:
                return response(404, "{}", request)
            }
        }

        let snapshot = try runAsync {
            try await VolcengineProvider.fetchSnapshot(
                credential: testCredential,
                session: mockSession(),
                now: fixedDate)
        }
        try Expect.equal(
            consoleContentType,
            "application/x-www-form-urlencoded",
            "控制台接口要求表单编码")
        try Expect.isTrue(!requestedBillDetail, "不该再逐页翻账单")
        try Expect.equal(
            snapshot.resourcePackages.map(\.label),
            ["节省计划剩余", "账户可用余额"])
        let plan = try Expect.notNil(snapshot.resourcePackages.first)
        try Expect.equal(plan.remaining, 19.061209, accuracy: 1e-9)
        try Expect.equal(try Expect.notNil(plan.total), 80, accuracy: 1e-9)
        try Expect.equal(
            plan.expiresAt,
            Date(timeIntervalSince1970: 1799135999))
    }

    /// 控制台接口失败时用上次缓存顶上：刷新仍然快，也不会把节省计划行洗掉。
    static func testSavingsFallsBackToCache() throws {
        defer { MockURLProtocol.handler = nil }
        let cacheURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("volcengine-savings-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: cacheURL) }
        let cached = VolcengineProvider.SavingsPlanDetails(
            total: 80,
            remaining: 12.34,
            deductedThisMonth: nil,
            expiresAt: nil)
        VolcengineProvider.saveSavingsCache(
            VolcengineProvider.SavingsPlanCache(
                details: cached,
                fetchedAt: fixedDate,
                credentialTag: VolcengineProvider.savingsCredentialTag(testCredential)),
            to: cacheURL)

        var requestedBillDetail = false
        MockURLProtocol.handler = { request in
            switch action(of: request) {
            case "QueryBalanceAcct":
                return response(200, balanceJSON, request)
            case "GetCodingPlanUsage":
                return response(200, planEnvelopeJSON, request)
            case "ListSavingPlanConsoleAPI":
                return response(500, "{}", request)
            case "ListBillDetail":
                requestedBillDetail = true
                return response(500, "{}", request)
            default:
                return response(404, "{}", request)
            }
        }

        let snapshot = try runAsync {
            try await VolcengineProvider.fetchSnapshot(
                credential: testCredential,
                session: mockSession(),
                now: fixedDate,
                savingsCacheURL: cacheURL)
        }
        try Expect.isTrue(!requestedBillDetail, "有缓存时不该退回账单估算")
        let plan = try Expect.notNil(
            snapshot.resourcePackages.first { $0.label == "节省计划剩余" })
        try Expect.equal(plan.remaining, 12.34, accuracy: 1e-9)
        try Expect.equal(try Expect.notNil(plan.total), 80, accuracy: 1e-9)
    }

    static func testSuccessCombines() throws {
        defer { MockURLProtocol.handler = nil }
        MockURLProtocol.handler = { request in
            switch action(of: request) {
            case "QueryBalanceAcct":
                return response(200, balanceJSON, request)
            case "GetCodingPlanUsage":
                return response(200, planEnvelopeJSON, request)
            default:
                return response(404, "{}", request)
            }
        }

        let snapshot = try runAsync {
            try await VolcengineProvider.fetchSnapshot(
                credential: testCredential,
                session: mockSession(),
                now: fixedDate)
        }
        try Expect.equal(snapshot.windows.map(\.id), ["5h", "weekly", "monthly"])
        try Expect.equal(try Expect.notNil(snapshot.balance).remaining, 77.01, accuracy: 1e-9)
        try Expect.equal(snapshot.planName, "Coding Plan")
        try Expect.equal(snapshot.isAvailable, true)
    }

    static func testSavingsPlanTotalAndRemaining() throws {
        defer { MockURLProtocol.handler = nil }
        MockURLProtocol.handler = { request in
            switch action(of: request) {
            case "QueryBalanceAcct":
                return response(200, balanceJSON, request)
            case "GetCodingPlanUsage":
                return response(200, planEnvelopeJSON, request)
            case "ListAvailableInstances":
                guard request.httpMethod == "POST" else {
                    return response(400, "{}", request)
                }
                return response(200, savingsInstanceJSON, request)
            case "ListBillDetail":
                guard request.httpMethod == "POST" else {
                    return response(400, "{}", request)
                }
                return response(200, savingsDetailJSON, request)
            default:
                return response(404, "{}", request)
            }
        }

        let snapshot = try runAsync {
            try await VolcengineProvider.fetchSnapshot(
                credential: testCredential,
                session: mockSession(),
                now: fixedDate)
        }
        try Expect.equal(snapshot.windows.count, 3)
        try Expect.equal(
            snapshot.resourcePackages.map(\.label),
            ["节省计划剩余", "账户可用余额"])
        let plan = try Expect.notNil(snapshot.resourcePackages.first)
        try Expect.equal(plan.remaining, 74, accuracy: 1e-9)
        try Expect.equal(try Expect.notNil(plan.total), 80, accuracy: 1e-9)
        try Expect.equal(plan.unit, "CNY")
        _ = try Expect.notNil(plan.expiresAt)
        // 完整查到时不能标成部分数据，否则合并会一直保留旧数字。
        try Expect.isTrue(!snapshot.isPartial)
    }

    /// 账单明细超时（网络/5xx）时这一轮只剩账户余额，必须标记 isPartial，
    /// 合并时才能用缓存里上次算出的「节省计划剩余」顶上，而不是显示 ¥0.00。
    static func testSavingsDetailTimeoutMarksPartial() throws {
        defer { MockURLProtocol.handler = nil }
        MockURLProtocol.handler = { request in
            switch action(of: request) {
            case "QueryBalanceAcct":
                return response(200, balanceJSON, request)
            case "GetCodingPlanUsage":
                return response(200, planEnvelopeJSON, request)
            case "ListAvailableInstances":
                return response(200, savingsInstanceJSON, request)
            default:
                return response(503, "{}", request)
            }
        }

        let snapshot = try runAsync {
            try await VolcengineProvider.fetchSnapshot(
                credential: testCredential,
                session: mockSession(),
                now: fixedDate)
        }
        try Expect.isTrue(snapshot.isPartial)
        try Expect.equal(snapshot.resourcePackages.map(\.label), ["账户可用余额"])
    }

    /// 账单明细没有权限是账号本身的状态，不是这一轮没查成：
    /// 标成部分数据会让已经拿不到的行永远留在界面上。
    static func testSavingsDetailDeniedNotPartial() throws {
        defer { MockURLProtocol.handler = nil }
        MockURLProtocol.handler = { request in
            switch action(of: request) {
            case "QueryBalanceAcct":
                return response(200, balanceJSON, request)
            case "GetCodingPlanUsage":
                return response(200, planEnvelopeJSON, request)
            case "ListAvailableInstances":
                return response(200, savingsInstanceJSON, request)
            default:
                return response(403, """
                {"ResponseMetadata":{"Error":{"Code":"AccessDenied","Message":"no bill detail permission"}}}
                """, request)
            }
        }

        let snapshot = try runAsync {
            try await VolcengineProvider.fetchSnapshot(
                credential: testCredential,
                session: mockSession(),
                now: fixedDate)
        }
        try Expect.isTrue(!snapshot.isPartial)
        try Expect.equal(snapshot.resourcePackages.map(\.label), ["账户可用余额"])
    }

    static func testSavingsRemainingUnavailable() throws {
        defer { MockURLProtocol.handler = nil }
        MockURLProtocol.handler = { request in
            switch action(of: request) {
            case "QueryBalanceAcct":
                return response(200, balanceJSON, request)
            case "ListAvailableInstances":
                return response(200, savingsInstanceJSON, request)
            case "ListBillDetail":
                return response(200, """
                {
                  "Result": {
                    "List": [
                      {"SavingPlanDeductionDiscountAmount": "6.000000"}
                    ],
                    "Total": 1
                  }
                }
                """, request)
            default:
                return response(404, "{}", request)
            }
        }

        let snapshot = try runAsync {
            try await VolcengineProvider.fetchSnapshot(
                credential: testCredential,
                session: mockSession(),
                now: fixedDate)
        }
        // 抵扣行没带 SpID，无法归到具体计划上，剩余金额不硬算。
        try Expect.equal(
            snapshot.resourcePackages.map(\.label),
            ["本月节省计划抵扣", "账户可用余额"])
        try Expect.equal(
            try Expect.notNil(snapshot.resourcePackages.first).remaining,
            6,
            accuracy: 1e-9)
    }

    static func testNoSavingsRow() throws {
        defer { MockURLProtocol.handler = nil }
        MockURLProtocol.handler = { request in
            switch action(of: request) {
            case "QueryBalanceAcct":
                return response(200, balanceJSON, request)
            case "ListAvailableInstances":
                return response(200, #"{"Result":{"InstanceList":[]}}"#, request)
            default:
                return response(404, "{}", request)
            }
        }

        let snapshot = try runAsync {
            try await VolcengineProvider.fetchSnapshot(
                credential: testCredential,
                session: mockSession(),
                now: fixedDate)
        }
        try Expect.equal(snapshot.resourcePackages.count, 1)
        try Expect.isTrue(snapshot.resourcePackages.allSatisfy { $0.label != "本月节省计划抵扣" })
    }

    static func testSavingsDeniedIgnored() throws {
        defer { MockURLProtocol.handler = nil }
        MockURLProtocol.handler = { request in
            switch action(of: request) {
            case "QueryBalanceAcct":
                return response(200, balanceJSON, request)
            case "ListAvailableInstances":
                return response(403, """
                {"ResponseMetadata":{"Error":{"Code":"AccessDenied","Message":"no bill permission"}}}
                """, request)
            default:
                return response(404, "{}", request)
            }
        }

        let snapshot = try runAsync {
            try await VolcengineProvider.fetchSnapshot(
                credential: testCredential,
                session: mockSession(),
                now: fixedDate)
        }
        try Expect.equal(snapshot.resourcePackages.count, 1)
        try Expect.equal(try Expect.notNil(snapshot.balance).remaining, 77.01, accuracy: 1e-9)
    }

    static func testPlanNotSubscribed() throws {
        defer { MockURLProtocol.handler = nil }
        MockURLProtocol.handler = { request in
            switch action(of: request) {
            case "QueryBalanceAcct":
                return response(200, balanceJSON, request)
            default:
                return response(404, """
                {"ResponseMetadata":{"Error":{"Code":"ResourceNotFound.Plan","Message":"plan not found"}}}
                """, request)
            }
        }

        let snapshot = try runAsync {
            try await VolcengineProvider.fetchSnapshot(
                credential: testCredential,
                session: mockSession(),
                now: fixedDate)
        }
        try Expect.isTrue(snapshot.windows.isEmpty)
        try Expect.isNil(snapshot.planName)
        _ = try Expect.notNil(snapshot.balance)
    }

    static func testBalanceDeniedStillShowsPlan() throws {
        defer { MockURLProtocol.handler = nil }
        MockURLProtocol.handler = { request in
            switch action(of: request) {
            case "QueryBalanceAcct":
                return response(403, """
                {"ResponseMetadata":{"Error":{"Code":"AccessDenied","Message":"no billing permission"}}}
                """, request)
            default:
                return response(200, planEnvelopeJSON, request)
            }
        }

        let snapshot = try runAsync {
            try await VolcengineProvider.fetchSnapshot(
                credential: testCredential,
                session: mockSession(),
                now: fixedDate)
        }
        try Expect.equal(snapshot.windows.count, 3)
        try Expect.isNil(snapshot.balance)
        try Expect.isNil(snapshot.isAvailable)
    }

    static func testBothInvalidCredential() throws {
        defer { MockURLProtocol.handler = nil }
        MockURLProtocol.handler = { request in
            response(401, """
            {"ResponseMetadata":{"Error":{"Code":"InvalidCredential","Message":"Invalid credential"}}}
            """, request)
        }

        try Expect.throwsError(try runAsync {
            try await VolcengineProvider.fetchSnapshot(
                credential: testCredential,
                session: mockSession(),
                now: fixedDate)
        }) { error in
            guard case QuotaError.invalidCredential = error else {
                throw AssertionFailure(
                    message: "应为 invalidCredential，实际 \(error)",
                    file: #filePath, line: #line)
            }
        }
    }

    // MARK: - 工具

    private static let fixedDate = ISO8601DateFormatter().date(from: "2026-12-05T10:20:30Z")!
    private static let testCredential = ProviderCredential([
        "accessKeyId": "AKTEST123",
        "secretAccessKey": "SKTEST456",
    ])

    private static let balanceJSON = """
    {
      "ResponseMetadata": {"RequestId":"r1","Action":"QueryBalanceAcct","Version":"2022-01-01","Service":"billing"},
      "Result": {
        "AccountID": 21000000,
        "ArrearsBalance": "0",
        "AvailableBalance": "77.01",
        "CashBalance": "83.01",
        "CreditLimit": "0.01",
        "FreezeAmount": "5.01"
      }
    }
    """

    private static let planEnvelopeJSON = """
    {
      "ResponseMetadata": {"RequestId":"r2","Action":"GetCodingPlanUsage","Version":"2024-01-01","Service":"ark"},
      "Result": {
        "Status": "Active",
        "QuotaUsage": [
          {"Level": "weekly", "Percent": 53, "ResetTimestamp": 1798672800},
          {"Level": "session", "Percent": 44, "ResetTimestamp": 1798620000},
          {"Level": "monthly", "Percent": 12, "ResetTimestamp": 1801351200}
        ]
      }
    }
    """

    private static let savingsInstanceJSON = """
    {
      "ResponseMetadata": {"RequestId":"r3","Action":"ListAvailableInstances","Version":"2022-01-01","Service":"billing"},
      "Result": {
        "InstanceList": [
          {
            "InstanceID": "Spn-TEST",
            "Product": "AI-SavingsPlans",
            "ConfigurationCode": "AI_SavingsPlans_pack_80_1m",
            "BeginTime": "2026-12-05T16:34:36+08:00",
            "ExpiredTime": "2027-01-05T15:59:59+08:00",
            "Status": "Running"
          },
          {
            "InstanceID": "i-other",
            "Product": "ECS",
            "ConfigurationCode": "ecs.g7.large",
            "Status": "Running"
          }
        ]
      }
    }
    """

    /// 控制台「精简模式」接口的真实响应结构（金额是字符串，EndTime 是秒级时间戳）。
    private static let savingPlanConsoleJSON = """
    {
      "ResponseMetadata": {"RequestId":"r5","Action":"ListSavingPlanConsoleAPI","Version":"2020-01-01","Service":"bill_volcano_engine","Region":"cn-beijing"},
      "Result": {
        "Limit": 10,
        "Offset": 0,
        "Total": 1,
        "List": [
          {
            "Product": "AI-SavingsPlans",
            "InstanceNo": "Spn-TEST",
            "ConfigurationCode": "AI_SavingsPlans_pack_80_1m",
            "ConfigurationName": "AI节省计划-递减型-80元-1个月",
            "PromiseAmount": "80.00",
            "AvailableAmount": "19.061209",
            "TotalAmount": "80.000000",
            "Status": 1,
            "BeginTime": 1796459676,
            "EndTime": 1799135999
          }
        ]
      }
    }
    """

    private static let savingsDetailJSON = """
    {
      "ResponseMetadata": {"RequestId":"r4","Action":"ListBillDetail","Version":"2022-01-01","Service":"billing"},
      "Result": {
        "List": [
          {"Product": "ark_bd", "SavingPlanDeductionDiscountAmount": "2.000000", "SavingPlanDeductionSpID": "Spn-TEST"},
          {"Product": "ark_bd", "SavingPlanDeductionDiscountAmount": 4.0, "SavingPlanDeductionSpID": "Spn-TEST"},
          {"Product": "ark_bd", "SavingPlanDeductionDiscountAmount": "0", "SavingPlanDeductionSpID": "Spn-TEST"},
          {"Product": "ecs"}
        ],
        "Total": 4
      }
    }
    """

    private static func action(of request: URLRequest) -> String? {
        guard let url = request.url,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { return nil }
        return components.queryItems?.first { $0.name == "Action" }?.value
    }

    private static func mockSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        return URLSession(configuration: configuration)
    }

    private static func response(
        _ status: Int,
        _ body: String,
        _ request: URLRequest
    ) -> (HTTPURLResponse, Data) {
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: status,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"])!
        return (response, Data(body.utf8))
    }

    private static func runAsync<T>(_ operation: @escaping () async throws -> T) throws -> T {
        let semaphore = DispatchSemaphore(value: 0)
        var result: Result<T, Error>?
        Task {
            do {
                result = .success(try await operation())
            } catch {
                result = .failure(error)
            }
            semaphore.signal()
        }
        _ = semaphore.wait(timeout: .now() + 10)
        return try Expect.notNil(result, "异步调用超时").get()
    }
}
