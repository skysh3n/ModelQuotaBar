import CryptoKit
import Foundation

/// 火山引擎 OpenAPI 的 AK/SK 签名（HMAC-SHA256）。
///
/// 官方要求把 `Action` / `Version`（以及部分接口的 `Region`）放在查询串里，
/// 并参与签名：
///
/// ```
/// Authorization: HMAC-SHA256 Credential={AK}/{date}/{region}/{service}/request,
///                SignedHeaders={headers}, Signature={sig}
/// ```
///
/// GET 只签 `host;x-date`；POST 额外签 `content-type` 与 `x-content-sha256`。
/// 签名里的 host 必须和实际请求域名一致，因此这里由调用方传入。
enum VolcengineSigner {
    struct SignedRequest: Equatable {
        let queryString: String
        let headers: [String: String]
    }

    static func sign(
        method: String,
        host: String,
        query: [(String, String)],
        body: String,
        accessKey: String,
        secretKey: String,
        region: String,
        service: String,
        contentType: String = "application/json",
        date: Date
    ) -> SignedRequest {
        let shortDate = formatter("yyyyMMdd").string(from: date)
        let longDate = formatter("yyyyMMdd'T'HHmmss'Z'").string(from: date)

        let canonicalQuery = query
            .sorted { $0.0 < $1.0 }
            .map { "\(percentEncode($0.0))=\(percentEncode($0.1))" }
            .joined(separator: "&")

        let payloadHash = sha256Hex(body)
        let isPost = method.uppercased() == "POST"

        let canonicalHeaders: String
        let signedHeaders: String
        if isPost {
            canonicalHeaders =
                "content-type:\(contentType)\n" +
                "host:\(host)\n" +
                "x-content-sha256:\(payloadHash)\n" +
                "x-date:\(longDate)\n"
            signedHeaders = "content-type;host;x-content-sha256;x-date"
        } else {
            canonicalHeaders = "host:\(host)\nx-date:\(longDate)\n"
            signedHeaders = "host;x-date"
        }

        let canonicalRequest = [
            method.uppercased(),
            "/",
            canonicalQuery,
            canonicalHeaders,
            signedHeaders,
            payloadHash,
        ].joined(separator: "\n")

        let scope = "\(shortDate)/\(region)/\(service)/request"
        let stringToSign = [
            "HMAC-SHA256",
            longDate,
            scope,
            sha256Hex(canonicalRequest),
        ].joined(separator: "\n")

        var key = Data(secretKey.utf8)
        key = hmac(key: key, data: shortDate)
        key = hmac(key: key, data: region)
        key = hmac(key: key, data: service)
        key = hmac(key: key, data: "request")

        let signature = hex(hmac(key: key, data: stringToSign))
        let authorization =
            "HMAC-SHA256 Credential=\(accessKey)/\(scope), " +
            "SignedHeaders=\(signedHeaders), Signature=\(signature)"

        var headers = [
            "Authorization": authorization,
            "X-Date": longDate,
        ]
        if isPost {
            headers["Content-Type"] = contentType
            headers["X-Content-Sha256"] = payloadHash
        }

        return SignedRequest(queryString: canonicalQuery, headers: headers)
    }

    // MARK: - 编码与哈希

    private static let unreserved = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.~")

    static func percentEncode(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: unreserved) ?? text
    }

    static func sha256Hex(_ text: String) -> String {
        hex(Data(SHA256.hash(data: Data(text.utf8))))
    }

    private static func hmac(key: Data, data: String) -> Data {
        let code = HMAC<SHA256>.authenticationCode(
            for: Data(data.utf8),
            using: SymmetricKey(data: key))
        return Data(code)
    }

    private static func hex(_ data: Data) -> String {
        data.map { String(format: "%02x", $0) }.joined()
    }

    private static func formatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = format
        return formatter
    }
}
