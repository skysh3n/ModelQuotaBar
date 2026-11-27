import SwiftUI

/// 单个额度来源的设置卡片。表单由 `provider.credentialFields` 动态生成，
/// 接入新厂商时这里不需要任何改动。
struct ProviderSettingsCard: View {
    let provider: ProviderDescriptor

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.scenePhase) private var scenePhase
    @State private var credential = ProviderCredential()
    @State private var testState: TestState = .idle
    @State private var saveError: String?
    @State private var isShowingWebLogin = false
    /// 输入防抖：停止输入一小段时间后才落盘。
    @State private var pendingSave = false
    @State private var saveTask: Task<Void, Never>?

    private enum TestState: Equatable {
        case idle
        case testing
        case success(String)
        case failure(String)
    }

    private var metadata: ProviderMetadata { provider.metadata }
    private var providerID: ProviderID { metadata.id }
    private var isEnabled: Bool { environment.settings.isEnabled(providerID) }
    /// 登录/控制台地址随当前站点（credential 里的 region）变化。
    private var webLoginSpec: WebLoginSpec? { metadata.webLogin(for: credential) }
    private var consoleURL: URL? { metadata.consoleURL(for: credential) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            if isEnabled {
                Divider()
                fields
                footer
            }
        }
        .padding(14)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
        .task {
            loadCredentialApplyingDefaults()
        }
        .onDisappear {
            // 只冲刷尚未执行的防抖写入：卡片从未启用时表单是空的，
            // 无条件 persist 会把已存凭据误删。
            if pendingSave {
                persistNow()
            }
        }
        // 切走应用/关闭窗口时先把未落盘的输入写掉，兜住「输入后马上退出」的情况。
        .onChange(of: scenePhase) { _, phase in
            if phase != .active && pendingSave {
                persistNow()
            }
        }
    }

    // MARK: - 头部

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(metadata.displayName)
                    .font(.subheadline.weight(.semibold))
                Text(metadata.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Toggle("", isOn: Binding(
                get: { isEnabled },
                set: { newValue in
                    // 先取消未落盘的防抖写入：关掉来源时表单会被重置，
                    // 迟到的写入会把重置后的空表单写回文件（等于删掉凭据）。
                    cancelPendingPersist()
                    environment.settings.setEnabled(newValue, for: providerID)
                    if newValue {
                        loadCredentialApplyingDefaults()
                        testState = .idle
                    } else {
                        credential = ProviderCredential()
                    }
                    environment.providersDidChange()
                }))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .accessibilityLabel("启用 \(metadata.displayName)")
        }
    }

    // MARK: - 表单

    private var fields: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(provider.credentialFields) { field in
                fieldView(field)
            }
        }
    }

    @ViewBuilder
    private func fieldView(_ field: CredentialField) -> some View {
        switch field.kind {
        case .text:
            labeled(field) {
                TextField("", text: valueBinding(for: field.id))
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel(field.title)
            }
        case .secret:
            labeled(field) {
                SecureField("", text: valueBinding(for: field.id))
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel(field.title)
            }
        case let .picker(options):
            labeled(field) {
                Picker("", selection: valueBinding(for: field.id)) {
                    ForEach(options) { option in
                        Text(option.title).tag(option.id)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 220, alignment: .leading)
                .accessibilityLabel(field.title)
            }
        }
    }

    @ViewBuilder
    private func labeled(
        _ field: CredentialField,
        @ViewBuilder content: () -> some View
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Text(field.title)
                    .font(.caption.weight(.medium))
                if field.isOptional {
                    Text("可选")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
            content()
            if let hint = field.hint {
                Text(hint)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// 输入先更新界面状态，停止输入 400ms 后再写文件。
    ///
    /// cookie 这类凭据不适合要求用户额外点一次保存，但逐键重写整个凭据文件
    /// 也没必要；防抖让长 Cookie 粘贴/修改只落一次盘。测试连接、登录获取、
    /// 关闭卡片时都会先 flush，不会丢最后几个字符。
    private func valueBinding(for key: String) -> Binding<String> {
        Binding(
            get: { credential[key] ?? "" },
            set: { newValue in
                credential[key] = newValue
                testState = .idle
                schedulePersist()
            }
        )
    }

    private func schedulePersist() {
        saveTask?.cancel()
        pendingSave = true
        saveTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            persist()
            pendingSave = false
            saveTask = nil
        }
    }

    /// 取消待执行的防抖写入（例如开关切换、重新读文件前）。
    private func cancelPendingPersist() {
        saveTask?.cancel()
        saveTask = nil
        pendingSave = false
    }

    /// 取消防抖并立即落盘。
    private func persistNow() {
        cancelPendingPersist()
        persist()
    }

    /// 读出已存凭据，并把声明了 defaultValue 却尚未写入的字段补上后落盘。
    private func loadCredentialApplyingDefaults() {
        cancelPendingPersist()
        let stored = CredentialStore.loadCredential(for: providerID)
        let loaded = stored.resolvingDefaults(for: provider.credentialFields)
        credential = loaded
        if loaded.allValues != stored.allValues {
            persist()
        }
    }

    private func persist() {
        do {
            try CredentialStore.save(credential, for: providerID)
            saveError = nil
        } catch {
            saveError = error.localizedDescription
        }
    }

    // MARK: - 底部操作

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                if webLoginSpec != nil {
                    Button("登录获取") { isShowingWebLogin = true }
                        .buttonStyle(.borderedProminent)
                }
                Button("测试连接") { runTest() }
                    .disabled(testState == .testing)
                if hasUserCredential {
                    Button("清除凭据", role: .destructive) { clearCredential() }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.red)
                }
                if let url = consoleURL {
                    Link("打开控制台", destination: url)
                        .font(.callout)
                }
                Spacer()
            }
            .sheet(isPresented: $isShowingWebLogin) {
                // 打开弹窗后站点不再变化；spec 取当前 credential 的站点。
                if let spec = webLoginSpec {
                    WebLoginSheet(
                        spec: spec,
                        onCaptured: { value in
                            credential[spec.targetFieldID] = value
                            // 登录只写入 Cookie；补上站点等默认值，避免刷新时被当成缺凭据。
                            credential = credential.resolvingDefaults(for: provider.credentialFields)
                            persistNow()
                            isShowingWebLogin = false
                            // 测通后再刷概览；不要同时再开一轮 refresh，以免旧结果盖掉新数据。
                            runTest()
                        },
                        onCancel: { isShowingWebLogin = false })
                }
            }

            if let hint = metadata.consoleHint {
                Text(hint)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let saveError {
                Text(saveError)
                    .font(.caption2)
                    .foregroundStyle(.red)
            }
            statusView
        }
    }

    @ViewBuilder
    private var statusView: some View {
        switch testState {
        case .idle:
            EmptyView()
        case .testing:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small).scaleEffect(0.7)
                Text("正在查询…").font(.caption2).foregroundStyle(.secondary)
            }
        case let .success(message):
            Label(message, systemImage: "checkmark.circle.fill")
                .font(.caption2)
                .foregroundStyle(.green)
        case let .failure(message):
            Label(message, systemImage: "xmark.circle.fill")
                .font(.caption2)
                .foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// 是否有用户真正填过的凭据。声明了默认值的字段（如站点）不算，
    /// 否则一进设置页就会显示「清除凭据」。
    private var hasUserCredential: Bool {
        provider.credentialFields.contains { field in
            guard let value = credential[field.id] else { return false }
            return value != field.defaultValue
        }
    }

    /// 彻底删除已存凭据。
    ///
    /// 开关默认只停「显示/抓取」、保留凭据，方便临时关掉后直接恢复；
    /// 用户想注销账号、换账号时用这个按钮，删除后需要重新登录。
    private func clearCredential() {
        cancelPendingPersist()
        CredentialStore.delete(for: providerID)
        // 表单退回「只有默认值」的状态，站点下拉框不会停在空选中。
        credential = ProviderCredential().resolvingDefaults(for: provider.credentialFields)
        testState = .idle
        saveError = nil
        environment.providersDidChange()
    }

    private func runTest() {
        // 先落盘，测试的凭据与文件保持一致；也冲刷掉尚未执行的防抖写入。
        persistNow()
        testState = .testing
        Task {
            do {
                let snapshot = try await provider.fetchSnapshot(credential: credential)
                let primary = snapshot.primaryWindow
                let summary = [
                    snapshot.planName,
                    primary.map { "\($0.title)剩余 \(Int(($0.remainingRatio * 100).rounded()))%" },
                ]
                .compactMap { $0 }
                .joined(separator: " · ")
                testState = .success(summary.isEmpty ? "连接成功" : summary)

                // 测试通了就把额度概览和小组件都刷新掉。
                await environment.refresh()
            } catch let error as QuotaError {
                testState = .failure(error.errorDescription ?? "查询失败")
            } catch {
                testState = .failure(error.localizedDescription)
            }
        }
    }
}
