#if UNIFIED_DESK
import SwiftUI
import Security

enum APIProvider: String, CaseIterable {
    case openai, deepseek, google, silicon

    var name: String {
        switch self {
        case .openai: return "OpenAI"
        case .deepseek: return "DeepSeek"
        case .google: return "Gemini 监测"
        case .silicon: return "硅基流动"
        }
    }

    // Each preference permits an interactive read of this account only.
    var resumeKey: String {
        switch self {
        case .openai: return "hostedOpenAIReadOnLaunch"
        case .deepseek: return "hostedDeepSeekReadOnLaunch"
        case .google: return "hostedGoogleReadOnLaunch"
        case .silicon: return "hostedSiliconReadOnLaunch"
        }
    }

    @MainActor var account: String {
        switch self {
        case .google: return GoogleConnection.account
        case .silicon: return SiliconWebLogin.account
        default: return rawValue
        }
    }
}

enum ConnectionAccess: String, Sendable {
    case checking = "正在检查"
    case missing = "未配置"
    case locked = "需要授权"
    case denied = "已拒绝或取消授权"
    case ready = "已读取"
    case paused = "已暂停读取"
    case invalid = "原连接已失效"
    case unavailable = "钥匙串暂不可用"

    var retry: Bool { self == .locked || self == .denied || self == .unavailable }
}

enum ConnectionRead: Sendable {
    case data(String)
    case state(ConnectionAccess)

    static func failure(_ code: OSStatus, interactive: Bool) -> Self {
        switch code {
        case errSecItemNotFound: return .state(.missing)
        case errSecUserCanceled, errSecAuthFailed: return .state(interactive ? .denied : .locked)
        case errSecInteractionNotAllowed, errSecInteractionRequired: return .state(.locked)
        default: return .state(.unavailable)
        }
    }
}

struct ConnectionAccessPanel: View {
    @ObservedObject var store: Store
    var body: some View {
        GroupBox("本机已保存的连接") {
            VStack(alignment: .leading, spacing: 9) {
                ForEach(APIProvider.allCases, id: \.self) { provider in
                    let access = store.access[provider] ?? .checking
                    let needsLogin = provider == .silicon && store.siliconNeedsLogin
                    HStack {
                        Text(provider.name)
                        Spacer()
                        if provider == .google, let block = store.googleBlock {
                            Text(block.rawValue).foregroundStyle(.orange)
                        } else {
                            Text(access.rawValue).foregroundStyle(access.retry ? Color.orange : Color.secondary)
                        }
                        if needsLogin {
                            Button("重新网页登录") { SiliconWebLogin.shared.show() }
                                .help("完成官网登录后选择“保存登录”或“仅本次使用”")
                        } else if access.retry {
                            Button("重新授权") { store.reauthorize(provider) }
                                .accessibilityLabel("重新授权" + provider.name)
                                .disabled(store.checkingAccess || (provider != .google && store.refreshing) || store.googleAuthorizing)
                        }
                        if provider == .silicon && store.temporarySilicon != nil {
                            Text("仅本次").foregroundStyle(.secondary)
                        } else {
                            RestoreToggle(provider: provider, access: access, defaults: store.defaults)
                        }
                    }
                }
                Text("“启动时恢复”允许卡片在启动时请求读取该服务已保存的钥匙串项目。读取失败或拒绝后会关闭该项并保留缓存。硅基流动网页登录失效时保留开关，可选“仅本次使用”临时恢复同步。")
                    .font(.caption).foregroundStyle(.secondary)
            }.padding(10)
        }
    }
}

private struct RestoreToggle: View {
    let provider: APIProvider
    let access: ConnectionAccess
    @AppStorage private var enabled: Bool

    init(provider: APIProvider, access: ConnectionAccess, defaults: UserDefaults) {
        self.provider = provider
        self.access = access
        _enabled = AppStorage(wrappedValue: false, provider.resumeKey, store: defaults)
    }

    var body: some View {
        Toggle("启动时恢复", isOn: $enabled)
            .accessibilityLabel("启动时恢复" + provider.name)
            .disabled(!enabled && access != .ready && access != .paused && !access.retry)
    }
}
#endif
