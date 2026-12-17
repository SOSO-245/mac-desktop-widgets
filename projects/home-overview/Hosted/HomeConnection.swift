import Foundation
import CryptoKit
import LocalAuthentication
import Security

/// The hosted app never overwrites a standalone installation's credentials.
/// Its own record contains configuration only. Credentials are selected by the
/// full saved endpoint (scheme, host, port and path), never by the current draft.
struct HomeConnection: Codable {
    let settings: Settings
    let legacy: Bool

    static var file: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("DesktopSuite/Home/connection.json")
    }

    // Called only by the explicit import action, or to recheck a confirmed legacy binding.
    static func legacySettings(original: URL = Settings.file) throws -> HomeConnection {
        let settings = try JSONDecoder().decode(Settings.self, from: Data(contentsOf: original))
        try settings.validate()
        return Self(settings: settings, legacy: true)
    }

    static func load(file: URL = file, original: URL = Settings.file) throws -> HomeConnection? {
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let saved = try JSONDecoder().decode(Self.self, from: Data(contentsOf: file))
        try saved.settings.validate()
        if saved.legacy {
            let current = try legacySettings(original: original)
            guard current.settings.address == saved.settings.address else { throw Failure.addressChanged }
        }
        return saved
    }

    static func plan(_ draft: Settings, current: Self?, replacing: Bool) throws -> Self {
        try draft.validate()
        if replacing { return Self(settings: draft, legacy: false) }
        guard let current else { throw Failure.missing }
        guard draft.address == current.settings.address else { throw Failure.addressChanged }
        return Self(settings: draft, legacy: current.legacy)
    }

    var account: String {
        if legacy { return "ha" }
        let digest = SHA256.hash(data: Data(settings.address.utf8))
        return "toolbox." + digest.map { String(format: "%02x", $0) }.joined()
    }

    // The legacy keychain account is shared by all addresses. Bind the opt-in to
    // both the saved address and the credential source, without copying either.
    private static let automaticKey = "hostedHA.autoAuthorize.v1"
    private var automaticID: String {
        let source = legacy ? "legacy" : "hosted"
        let digest = SHA256.hash(data: Data((source + "\n" + settings.address).utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    func automaticAuthorization(defaults: UserDefaults) -> Bool {
        defaults.string(forKey: Self.automaticKey) == automaticID
    }

    func setAutomaticAuthorization(_ enabled: Bool, defaults: UserDefaults) {
        if enabled {
            defaults.set(automaticID, forKey: Self.automaticKey)
        } else if automaticAuthorization(defaults: defaults) {
            defaults.removeObject(forKey: Self.automaticKey)
        }
    }

    static func reconcileAuthorization(_ saved: Self?, defaults: UserDefaults) -> Bool {
        guard let previous = defaults.string(forKey: automaticKey) else { return false }
        guard previous == saved?.automaticID else {
            defaults.removeObject(forKey: automaticKey)
            return false
        }
        return true
    }

    struct Startup {
        private var attempted = false

        mutating func allowInteraction(for saved: HomeConnection, defaults: UserDefaults) -> Bool {
            guard !attempted else { return false }
            attempted = true
            return saved.automaticAuthorization(defaults: defaults)
        }
    }

    func handleAuthorizationFailure(_ failure: Failure, defaults: UserDefaults) {
        if failure == .denied || failure == .addressChanged {
            setAutomaticAuthorization(false, defaults: defaults)
        }
    }

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: legacy ? "local.homeatlas.HomeEnergy.ha-token" : "local.homeatlas.DesktopSuite.ha-token",
         kSecAttrAccount as String: account]
    }

    enum Failure: LocalizedError {
        case missing, requiresAccess, denied, unavailable, addressChanged, save
        var errorDescription: String? {
            switch self {
            case .missing: return "未找到此地址的令牌，请填写并保存。"
            case .requiresAccess: return "需要系统授权。请在「家庭 HA」中点击「重新授权钥匙串」。"
            case .denied: return "钥匙串访问已取消或被拒绝，可点击「重新授权钥匙串」重试。"
            case .unavailable: return "暂时无法读取钥匙串，请解锁后重试。"
            case .addressChanged: return "更换 HA 地址时请重新填写对应令牌。"
            case .save: return "保存失败，未切换当前连接。请检查钥匙串和配置文件权限。"
            }
        }

        static func readStatus(_ status: OSStatus) -> Self {
            switch status {
            case errSecItemNotFound: return .missing
            case errSecInteractionNotAllowed: return .requiresAccess
            case errSecUserCanceled, errSecAuthFailed: return .denied
            default: return .unavailable
            }
        }
    }

    private static func lookup(_ request: [String: Any]) -> (OSStatus, Data?) {
        guard request[kSecReturnData as String] as? Bool == true else {
            return (SecItemCopyMatching(request as CFDictionary, nil), nil)
        }
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        return (status, result as? Data)
    }

    func read(interactive: Bool, lookup: ([String: Any]) -> (OSStatus, Data?) = lookup) throws -> String {
        let auth = LAContext()
        auth.interactionNotAllowed = !interactive
        if interactive { auth.localizedReason = "允许桌面工具箱读取已保存的家庭 HA 令牌" }
        var request = query
        request[kSecUseAuthenticationContext as String] = auth
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        // SecItem.h warns that legacy login items can prompt even with UI disabled.
        // At startup, request secret data only from the Data Protection keychain.
        request[kSecUseDataProtectionKeychain as String] = true
        var (status, bytes) = lookup(request)
        if status == errSecItemNotFound || status == errSecMissingEntitlement {
            request[kSecUseDataProtectionKeychain as String] = nil
            if !interactive {
                request[kSecReturnData as String] = nil
                let (found, _) = lookup(request)
                throw found == errSecSuccess ? Failure.requiresAccess : Failure.readStatus(found)
            }
            (status, bytes) = lookup(request)
        }
        guard status == errSecSuccess else { throw Failure.readStatus(status) }
        guard let bytes, let value = String(data: bytes, encoding: .utf8), !value.isEmpty
        else { throw Failure.missing }
        return value
    }

    func write(_ value: String) throws {
        guard !legacy, !value.isEmpty else { throw Failure.save }
        let data = Data(value.utf8)
        func store(_ target: [String: Any]) -> OSStatus {
            let status = SecItemUpdate(target as CFDictionary, [kSecValueData as String: data] as CFDictionary)
            guard status == errSecItemNotFound else { return status }
            var item = target
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            return SecItemAdd(item as CFDictionary, nil)
        }
        var protected = query
        protected[kSecUseDataProtectionKeychain as String] = true
        var status = store(protected)
        if status == errSecMissingEntitlement { status = store(query) }
        guard status == errSecSuccess else { throw Failure.save }
    }

    /// Commit the endpoint only after the correct Keychain entry is ready.
    func commit(file: URL = file) throws {
        let folder = file.deletingLastPathComponent()
        let manager = FileManager.default
        try manager.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let staged = folder.appendingPathComponent("." + UUID().uuidString)
        let bytes = try JSONEncoder().encode(self)
        guard manager.createFile(atPath: staged.path, contents: bytes, attributes: [.posixPermissions: 0o600]) else {
            throw Failure.save
        }
        guard rename(staged.path, file.path) == 0 else {
            try? manager.removeItem(at: staged)
            throw Failure.save
        }
    }
}
