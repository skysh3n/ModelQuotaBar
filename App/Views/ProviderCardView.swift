import SwiftUI

/// 一个额度来源的完整卡片。
struct ProviderCardView: View {
    let result: ProviderResult

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if let snapshot = result.snapshot {
                snapshotBody(snapshot)
            }
            // 错误一定要显示。会话过期时旧数据还在，如果只在「没有数据」时才报错，
            // 用户会看到一堆过期数字加一句含糊的「数据可能已过期」，却不知道要去更新 Cookie。
            if let error = result.error {
                errorBody(error)
            } else if result.snapshot == nil {
                // 未自动拉取：空闲时提示手动刷新，只有 isLoading 才转圈。
                if result.isLoading {
                    loadingBody
                } else {
                    idleBody
                }
            }
        }
        .padding(12)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(.quaternary.opacity(0.6), lineWidth: 0.5))
    }

    // MARK: - 标题

    private var header: some View {
        HStack(spacing: 6) {
            Text(result.metadata.displayName)
                .font(.subheadline.weight(.semibold))
            if let plan = result.snapshot?.planName {
                Text(plan)
                    .font(.caption2.weight(.medium))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.tint.opacity(0.15), in: Capsule())
            }
            Spacer()
            if let status = result.snapshot?.status, status.uppercased() != "VALID" {
                Text(status)
                    .font(.caption2)
                    .foregroundStyle(.orange)
            }
        }
    }

    // MARK: - 正常数据

    private func snapshotBody(_ snapshot: QuotaSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if snapshot.windows.isEmpty, let balance = snapshot.balance {
                balanceHero(balance, isAvailable: snapshot.isAvailable)
                // 多块资源包时，第一块已经在 hero 里显示，其余的单独列出。
                if snapshot.resourcePackages.count > 1 {
                    Divider().opacity(0.6)
                    resourcePackageRows(snapshot.resourcePackages.dropFirst())
                }
            } else {
                if let primary = snapshot.primaryWindow {
                    heroNumber(primary)
                }
                VStack(alignment: .leading, spacing: 9) {
                    ForEach(snapshot.windows) { window in
                        QuotaWindowRow(
                            window: window,
                            isPrimary: window.id == snapshot.primaryWindow?.id)
                    }
                }
                // 资源包列表：每块一行，显示标签、剩余/总量、到期时间。
                if !snapshot.resourcePackages.isEmpty {
                    Divider().opacity(0.6)
                    resourcePackageRows(snapshot.resourcePackages)
                }
            }
            footnote(snapshot)
        }
    }

    /// 渲染多块资源包，每块一行。
    private func resourcePackageRows(_ packages: some RandomAccessCollection<ResourcePackageInfo>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(packages), id: \.self) { package in
                ResourcePackageRow(package: package)
            }
        }
    }

    private func heroNumber(_ window: QuotaWindow) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(String(format: "%.1f%%", window.remainingRatio * 100))
                .font(.system(size: 28, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(QuotaPalette.color(remainingRatio: window.remainingRatio))
            Text("\(window.title)剩余")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
        }
    }

    private func balanceHero(_ balance: CreditBalance, isAvailable: Bool?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let total = balance.total, total > 0 {
                packageHero(balance, total: total)
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(CurrencySymbol.format(balance.remaining, unit: balance.unit))
                        .font(.system(size: 28, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(isAvailable == false ? Color.orange : Color.primary)
                    // 优先使用资源包自带的 label；否则按单位兜底。
                    Text(balance.label ?? balanceLabel(for: balance.unit))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
            }
            if isAvailable == false {
                Text("余额不足，API 调用会被拒绝")
                    .font(.caption2)
                    .foregroundStyle(.orange)
            }
        }
    }

    /// 有总量时的大号展示：小标题 + 剩余 / 总额 + 百分比胶囊 + 进度条 + 到期信息。
    /// 节省计划用这一套（「有多少、剩多少」一眼可见）。
    private func packageHero(_ balance: CreditBalance, total: Double) -> some View {
        let ratio = min(1, max(0, balance.remaining / total))
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Text(balance.label ?? balanceLabel(for: balance.unit))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .help("剩余按总量减去账单累计抵扣估算，账单 T+1 更新，可能比控制台略滞后。")
                Spacer()
                percentBadge(ratio)
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(CurrencySymbol.format(balance.remaining, unit: balance.unit))
                    .font(.system(size: 32, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(QuotaPalette.color(remainingRatio: ratio))
                    .contentTransition(.numericText())
                Text("/ 共 \(CurrencySymbol.format(total, unit: balance.unit))")
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Spacer()
            }
            QuotaProgressBar(remainingRatio: ratio, height: 6)
            if let expiresAt = balance.expiresAt {
                Text("\(Format.day(expiresAt)) 到期")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.tertiary)
            }
        }
        // 刷新后数字与进度条平滑过渡，不是整块闪一下。
        .animation(.easeOut(duration: 0.4), value: balance.remaining)
    }

    /// 剩余百分比胶囊，颜色跟随剩余比例（低额度变橙 / 红）。
    private func percentBadge(_ ratio: Double) -> some View {
        let color = QuotaPalette.color(remainingRatio: ratio)
        return Text("剩 \(Int((ratio * 100).rounded()))%")
            .font(.caption2.weight(.semibold).monospacedDigit())
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(color.opacity(0.12), in: Capsule())
    }

    /// 按单位推断兜底标签：Credits →「用量包剩余」，其他 →「账户余额」。
    private func balanceLabel(for unit: String) -> String {
        if unit.caseInsensitiveCompare("Credits") == .orderedSame {
            return "用量包剩余"
        }
        return "账户余额"
    }

    @ViewBuilder
    private func footnote(_ snapshot: QuotaSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            // Credits 单位的资源包已经在 resourcePackageRows 里显示，不再重复。
            // 这里只保留套餐剩余天数 / 到期时间。
            if let days = snapshot.remainingDays {
                Text("套餐剩余 \(days) 天")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            } else if let expiresAt = snapshot.expiresAt {
                Text("套餐 \(Format.absolute(expiresAt)) 到期")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    // MARK: - 异常状态

    private func errorBody(_ error: QuotaError) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Text(error.errorDescription ?? "查询失败")
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if case .sessionExpired = error {
                Text("在下方「额度来源」里点「登录获取」重新登录，或粘贴新的凭据。")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var loadingBody: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small).scaleEffect(0.7)
            Text("正在查询…")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var idleBody: some View {
        Text("点右上角「刷新」获取额度")
            .font(.caption)
            .foregroundStyle(.secondary)
    }
}

// MARK: - 资源包行

/// 一块资源包的展示行：标签 + 剩余/总量 + 进度条 + 到期时间。
private struct ResourcePackageRow: View {
    let package: ResourcePackageInfo

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(displayLabel)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(valueText)
                    .font(.caption.weight(.medium).monospacedDigit())
                    .foregroundStyle(.primary)
            }
            if let total = package.total, total > 0 {
                QuotaProgressBar(
                    remainingRatio: min(1, max(0, package.remaining / total)),
                    height: 3)
            }
            if let expiresAt = package.expiresAt {
                Text("\(Format.day(expiresAt)) 到期")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    /// Credits 按整数展示；金额（CNY/USD 等）带币种符号保留两位小数。
    private var valueText: String {
        if package.unit.caseInsensitiveCompare("Credits") == .orderedSame {
            if let total = package.total, total > 0 {
                return "\(Format.credits(package.remaining)) / \(Format.credits(total)) \(package.unit)"
            }
            return "\(Format.credits(package.remaining)) \(package.unit)"
        }
        let remaining = CurrencySymbol.format(package.remaining, unit: package.unit)
        guard let total = package.total else { return remaining }
        return "\(remaining) / \(CurrencySymbol.format(total, unit: package.unit))"
    }

    /// 展示标签：优先资源包自带的 label，否则按单位兜底。
    ///
    /// 兜底逻辑只按单位区分：Credits →「用量包剩余」，其他（CNY/USD 等）→「账户余额」。
    /// 展示层不再猜测具体币种；具体文案由各 Provider 在构造时通过 label 传入。
    private var displayLabel: String {
        if let label = package.label, !label.isEmpty {
            return label
        }
        // 按单位兜底：Credits 是套餐外用量的单位，其他（CNY/USD/EUR 等）是充值余额。
        if package.unit.caseInsensitiveCompare("Credits") == .orderedSame {
            return "用量包剩余"
        }
        return "账户余额"
    }
}

// MARK: - 进度条

/// 剩余比例进度条，填充的是「还剩多少」，与卡片上的文案同向。
private struct QuotaProgressBar: View {
    let remainingRatio: Double
    var height: CGFloat = 5

    private var color: Color {
        QuotaPalette.color(remainingRatio: remainingRatio)
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [color, color.opacity(0.55)],
                            startPoint: .leading,
                            endPoint: .trailing))
                    .frame(width: max(0, geometry.size.width * remainingRatio))
                    .animation(.easeOut(duration: 0.45), value: remainingRatio)
            }
        }
        .frame(height: height)
    }
}
