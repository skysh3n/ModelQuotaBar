import Foundation
import SwiftUI

/// 额度数字与时间的展示格式。
enum Format {
    private static let decimal: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.maximumFractionDigits = 0
        return formatter
    }()

    /// 把 Credits 数量格式化成 `45,000`。
    static func credits(_ value: Double) -> String {
        decimal.string(from: NSNumber(value: value.rounded())) ?? String(Int(value.rounded()))
    }

    /// 把一个窗口的剩余 Credits 算出来；缺少总量时返回 nil。
    static func remainingCredits(of window: QuotaWindow) -> Double? {
        guard let total = window.totalQuota else { return nil }
        return total * window.remainingRatio
    }

    private static let relativeResetFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.unitsStyle = .short
        return formatter
    }()

    private static let absoluteFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日 HH:mm"
        return formatter
    }()

    /// `3 小时后重置` 这类相对时间。
    static func relativeReset(_ date: Date?, now: Date = Date()) -> String? {
        guard let date else { return nil }
        if date <= now { return "即将重置" }
        // 格式化结果本身已经带了「后」（如「3小时后」），这里只补动词。
        return relativeResetFormatter.localizedString(for: date, relativeTo: now) + "重置"
    }

    /// `2026年10月11日 21:30` 这类绝对时间，用于「上次更新」。
    static func absolute(_ date: Date) -> String {
        absoluteFormatter.string(from: date)
    }

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日"
        return formatter
    }()

    private static let dayWithYearFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy年M月d日"
        return formatter
    }()

    /// `1月5日` / `2027年1月5日` 这类只到天的日期，用于资源包到期。
    ///
    /// 到期时间通常不关心时分（控制台也只给日期），保留时分反而显得精确得可疑；
    /// 只有跨年时才带年份，避免「1月5日」分不清是哪一年。
    static func day(_ date: Date, now: Date = Date()) -> String {
        let calendar = Calendar(identifier: .gregorian)
        let sameYear =
            calendar.component(.year, from: date) == calendar.component(.year, from: now)
        return (sameYear ? dayFormatter : dayWithYearFormatter).string(from: date)
    }
}

/// 剩余额度对应的警示色。
enum QuotaPalette {
    static func color(remainingRatio: Double) -> Color {
        switch remainingRatio {
        case ..<0.1: .red
        case ..<0.25: .orange
        default: .accentColor
        }
    }
}