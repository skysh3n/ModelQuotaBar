import Observation
import SwiftUI
import WidgetKit

/// 全局依赖容器。视图通过 `.environment(_:)` 拿到它。
@MainActor
@Observable
final class AppEnvironment {
    let settings: AppSettings
    let store: QuotaStore

    /// 窗口打开时的自动刷新节奏。与小组件的系统调度（约 15 分钟）保持一致。
    static let autoRefreshInterval: TimeInterval = 15 * 60

    init() {
        let settings = AppSettings()
        self.settings = settings
        self.store = QuotaStore(settings: settings)

        store.onWidgetDataChanged = {
            WidgetCenter.shared.reloadAllTimelines()
        }
        // 重装/升级后系统可能还挂着旧的小组件时间线，启动时主动让 WidgetKit 重新取一次。
        WidgetCenter.shared.reloadAllTimelines()

        startAutoRefresh()
    }

    // MARK: - 刷新

    func refresh() async {
        await store.refreshAll()
    }

    /// 数据缺失或超过一个刷新周期时补一轮，否则直接用本地缓存出界面。
    /// 应用启动、窗口重新出现、回到前台都走这里。
    func refreshIfStale() async {
        guard !store.isRefreshing else { return }
        if let last = store.lastRefreshAt,
           Date().timeIntervalSince(last) < Self.autoRefreshInterval {
            return
        }
        await refresh()
    }

    /// 启用列表变化后，先让小组件丢掉已关闭的来源，再补一轮数据。
    func providersDidChange() {
        store.alignWidgetWithSettings()
        // 小组件扩展可能自己抓过已关闭的来源，缓存内容没变也要重画时间线。
        WidgetCenter.shared.reloadAllTimelines()
        Task { await refresh() }
    }

    /// 窗口开着时按固定节奏刷新。关掉窗口应用即退出，不需要处理收尾。
    private func startAutoRefresh() {
        Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(Self.autoRefreshInterval))
                guard let self, !Task.isCancelled else { return }
                if !self.store.isRefreshing {
                    await self.refresh()
                }
            }
        }
    }
}
