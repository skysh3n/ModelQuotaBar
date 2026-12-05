import Foundation
@testable import QuotaCore

enum VolcengineTests {
    static let suite = TestSuite("火山引擎 · 签名与解析", [
        ("GET 余额签名与官方算法一致", testGetSignature),
        ("POST 套餐签名与官方算法一致", testPostSignature),
        ("解析账户余额", testParseBalance),
        ("解析 Coding Plan 三个窗口并排序", testParseCodingPlan),
        ("Reclaimed 状态视为未开通", testReclaimed),
        ("余额 + 套餐合并快照", testCombine),
        ("解析节省计划抵扣金额", testParseSavingsDeduction),
        ("账期按北京时间取月", testBillPeriod),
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
        let snapshot = VolcengineProvider.combine(
            balance: VolcengineProvider.parseBalance(try Expect.notNil(balanceResult)),
            plan: VolcengineProvider.parseCodingPlan(try Expect.notNil(planResult)),
            savingsDeduction: 576.4,
            now: fixedDate)

        try Expect.equal(snapshot.planName, "Coding Plan")
        try Expect.equal(snapshot.status, "VALID")
        try Expect.equal(snapshot.isAvailable, true)
        try Expect.equal(snapshot.windows.count, 3)
        try Expect.equal(snapshot.resourcePackages.count, 2)
        try Expect.equal(try Expect.notNil(snapshot.balance).remaining, 77.01, accuracy: 1e-9)
        try Expect.equal(try Expect.notNil(snapshot.balance).unit, "CNY")
        try Expect.equal(try Expect.notNil(snapshot.balance).label, "账户可用余额")
        let savings = try Expect.notNil(snapshot.resourcePackages.last)
        try Expect.equal(savings.label, "本月节省计划抵扣")
        try Expect.equal(savings.remaining, 576.4, accuracy: 1e-9)
        try Expect.equal(savings.unit, "CNY")

        // 只有余额时：没有窗口，卡片走余额 hero，抵扣作为第二行。
        let balanceOnly = VolcengineProvider.combine(
            balance: VolcengineProvider.parseBalance(try Expect.notNil(balanceResult)),
            plan: nil,
            savingsDeduction: 12.5,
            now: fixedDate)
        try Expect.isNil(balanceOnly.planName)
        try Expect.isTrue(balanceOnly.windows.isEmpty)
        try Expect.equal(balanceOnly.resourcePackages.count, 2)

        // 没有抵扣时只有余额一块。
        let noSavings = VolcengineProvider.combine(
            balance: VolcengineProvider.parseBalance(try Expect.notNil(balanceResult)),
            plan: nil,
            now: fixedDate)
        try Expect.equal(noSavings.resourcePackages.count, 1)
    }

    static func testParseSavingsDeduction() throws {
        let result = try jsonObject("""
        {
          "List": [
            {"Product": "ark_bd", "SavingPlanDeductionDiscountAmount": "576.400000"},
            {"Product": "Doubao-image-generation", "SavingPlanDeductionDiscountAmount": 23.6},
            {"Product": "ecs", "SavingPlanDeductionDiscountAmount": "0"}
          ],
          "Total": 3
        }
        """) as? [String: Any]
        let total = try Expect.notNil(
            VolcengineProvider.parseSavingsDeduction(try Expect.notNil(result)))
        try Expect.equal(total, 600.0, accuracy: 1e-9)

        let empty = try jsonObject(#"{"List": []}"#) as? [String: Any]
        try Expect.isNil(VolcengineProvider.parseSavingsDeduction(try Expect.notNil(empty)))

        let zero = try jsonObject(#"{"List": [{"SavingPlanDeductionDiscountAmount": "0"}]}"#) as? [String: Any]
        try Expect.isNil(VolcengineProvider.parseSavingsDeduction(try Expect.notNil(zero)))
    }

    static func testBillPeriod() throws {
        try Expect.equal(VolcengineProvider.billPeriod(for: fixedDate), "2026-12")
        // 北京时间 12 月 1 日 00:30（UTC 仍是 11 月 30 日）也算 12 月账期。
        let boundary = ISO8601DateFormatter().date(from: "2026-11-30T16:30:00Z")!
        try Expect.equal(VolcengineProvider.billPeriod(for: boundary), "2026-12")
        let november = ISO8601DateFormatter().date(from: "2026-11-30T15:59:59Z")!
        try Expect.equal(VolcengineProvider.billPeriod(for: november), "2026-11")

        // 账单查询按账期 + 产品汇总，行数等于产品数。
        try Expect.equal(
            VolcengineProvider.savingsRequestBody(period: "2026-12"),
            #"{"BillPeriod":"2026-12","GroupPeriod":0,"GroupTerm":2,"Limit":300,"NeedRecordNum":0,"IgnoreZero":0}"#)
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
        ("本月节省计划抵扣并入卡片", testSavingsDeductionShown),
        ("没有抵扣时不显示附加行", testNoSavingsRow),
        ("账单无权限时不影响其它数据", testSavingsDeniedIgnored),
        ("套餐未开通时仍显示余额", testPlanNotSubscribed),
        ("余额无权限时仍显示套餐", testBalanceDeniedStillShowsPlan),
        ("两边都鉴权失败时报凭据无效", testBothInvalidCredential),
    ])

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

    static func testSavingsDeductionShown() throws {
        defer { MockURLProtocol.handler = nil }
        MockURLProtocol.handler = { request in
            switch action(of: request) {
            case "QueryBalanceAcct":
                return response(200, balanceJSON, request)
            case "GetCodingPlanUsage":
                return response(200, planEnvelopeJSON, request)
            case "ListBillDetail":
                guard request.httpMethod == "POST" else {
                    return response(400, "{}", request)
                }
                return response(200, savingsJSON, request)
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
        try Expect.equal(snapshot.resourcePackages.count, 2)
        try Expect.equal(try Expect.notNil(snapshot.balance).label, "账户可用余额")
        let savings = try Expect.notNil(snapshot.resourcePackages.last)
        try Expect.equal(savings.label, "本月节省计划抵扣")
        try Expect.equal(savings.remaining, 576.4, accuracy: 1e-9)
        try Expect.equal(savings.unit, "CNY")
    }

    static func testNoSavingsRow() throws {
        defer { MockURLProtocol.handler = nil }
        MockURLProtocol.handler = { request in
            switch action(of: request) {
            case "QueryBalanceAcct":
                return response(200, balanceJSON, request)
            case "ListBillDetail":
                return response(200, #"{"Result":{"List":[],"Total":0}}"#, request)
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
            case "ListBillDetail":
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

    private static let savingsJSON = """
    {
      "ResponseMetadata": {"RequestId":"r3","Action":"ListBillDetail","Version":"2022-01-01","Service":"billing"},
      "Result": {
        "List": [
          {"Product": "ark_bd", "SavingPlanDeductionDiscountAmount": "500.400000"},
          {"Product": "ark_bd", "SavingPlanDeductionDiscountAmount": "76.0"}
        ],
        "Total": 2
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
