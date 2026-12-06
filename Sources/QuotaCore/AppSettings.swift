import Foundation
import Observation

/// 应用设置。凭据不在这里，见 `CredentialStore`。
///
/// 刷新节奏也不在这里配置：由 `AppEnvironment` 统一调度——窗口打开时每 1 分钟
/// 刷新一轮，回到前台且数据已过期时补一轮，缓存新鲜时直接用缓存。见 `QuotaStore`。
@MainActor
@Observable
public final class AppSettings {
    public var enabledProviderIDs: [ProviderID] {
        didSet { persist() }
    }

    private let defaults: UserDefaults
    /// 测试构造的实例不落盘：不能让用例改写真实的启用列表。
    private let persistsChanges: Bool

    private enum Key {
        static let enabledProviders = "enabledProviderIDs"
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.persistsChanges = true

        let stored = defaults.stringArray(forKey: Key.enabledProviders)
        let shared = SharedStore.loadEnabledProviderIDs()
        // 凭据文件只读一次，避免逐个来源重复读同一个文件。
        let credentials = CredentialStore.loadAllCredentials()
        let credentialed = ProviderRegistry.all
            .filter { credentials[$0.id.rawValue]?.isComplete(for: $0.credentialFields) ?? false }
            .map(\.id)
        self.enabledProviderIDs = Self.resolveInitialProviderIDs(
            stored: stored,
            shared: shared,
            credentialed: credentialed)
        // 初始化赋值不会触发 didSet，这里显式落盘一次，把共享列表补齐。
        persist()
    }

    /// 测试专用：直接给定启用列表，不读也不写本机的 UserDefaults / 共享目录。
    ///
    /// 生产初始化会把本机已有凭据的来源自动并进来；CI 上没有凭据，依赖它的用例
    /// 就会随机器状态飘。需要固定启用列表的用例走这里。
    init(enabledProviderIDs: [ProviderID]) {
        self.defaults = .standard
        self.persistsChanges = false
        self.enabledProviderIDs = enabledProviderIDs
    }

    /// 合并「共享目录里的启用列表」「UserDefaults 里的启用列表」「已有凭据的来源」。
    ///
    /// 共享列表是主应用和小组件都能读到的那一份，存在时以它为准。否则旧的
    /// UserDefaults 会在下次启动把已关闭的来源写回去，小组件又把通义千问显示出来。
    /// 共享列表不存在才是旧版本升级：用本地列表，并把已有凭据的来源并进来。
    /// 重复项和未知 id 一并清掉。
    nonisolated static func resolveInitialProviderIDs(
        stored: [String]?,
        shared: [String]?,
        credentialed: [ProviderID]
    ) -> [ProviderID] {
        let known = Set(ProviderRegistry.all.map(\.id))
        var seen = Set<ProviderID>()
        var result: [ProviderID] = []

        for raw in (shared ?? stored ?? []) {
            let id = ProviderID(rawValue: raw)
            guard known.contains(id), seen.insert(id).inserted else { continue }
            result.append(id)
        }

        if shared == nil {
            for id in credentialed where known.contains(id) && seen.insert(id).inserted {
                result.append(id)
            }
        }
        return result
    }

    /// 已启用的 Provider。
    public var activeProviders: [ProviderDescriptor] {
        enabledProviderIDs.compactMap(ProviderRegistry.descriptor(for:))
    }

    public func isEnabled(_ id: ProviderID) -> Bool {
        enabledProviderIDs.contains(id)
    }

    /// 开关只改「是否显示/抓取」，**不删凭据**。凭据删掉的话用户临时关一下
    /// 就得重新登录，代价太大；小组件现在通过共享的启用列表判断显不显示。
    public func setEnabled(_ enabled: Bool, for id: ProviderID) {
        if enabled {
            guard !enabledProviderIDs.contains(id) else { return }
            enabledProviderIDs.append(id)
        } else {
            enabledProviderIDs.removeAll { $0 == id }
        }
    }

    private func persist() {
        guard persistsChanges else { return }
        defaults.set(enabledProviderIDs.map(\.rawValue), forKey: Key.enabledProviders)
        // 不强制刷到磁盘的话，cfprefsd 可能一直留着旧的启用列表，下次启动又把已关闭的来源写回去。
        defaults.synchronize()
        SharedStore.saveEnabledProviderIDs(enabledProviderIDs.map(\.rawValue))
    }
}
