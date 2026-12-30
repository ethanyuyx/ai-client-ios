import Foundation
#if !os(macOS)
import Security
#endif

enum KeychainStore {
    private static let lock = NSLock()
    private static var memoryCache: [String: String] = [:]
    private static var didLoadDisk = false

    #if os(macOS)
    /// macOS 本地编译使用 ad-hoc 签名（每次重编 CDHash 都会变化），若走传统 login.keychain-db
    /// 会导致每次重编后系统都弹出 Keychain 密码授权框（即使点 Always Allow 也只对单次构建哈希生效）。
    /// 因此 macOS 端改用 0700 目录 + 0600 权限的 Application Support 本地凭据文件（与 ~/.ai-pier 同级安全模型）。
    private static var tokenFileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: (NSHomeDirectory() as NSString).appendingPathComponent("Library/Application Support"))
        let folderName = Bundle.main.bundleIdentifier ?? "app.pier.mac"
        let dir = base.appendingPathComponent(folderName, isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(
                at: dir,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
        }
        return dir.appendingPathComponent("tokens.json", isDirectory: false)
    }

    private static func ensureDiskLoadedLocked() {
        guard !didLoadDisk else { return }
        didLoadDisk = true
        let url = tokenFileURL
        guard let data = try? Data(contentsOf: url),
              let dict = try? JSONDecoder().decode([String: String].self, from: data) else {
            return
        }
        memoryCache = dict
    }

    private static func persistLocked() {
        let url = tokenFileURL
        guard let data = try? JSONEncoder().encode(memoryCache) else { return }
        try? data.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    static func saveToken(_ token: String, forNodeId nodeId: String) {
        lock.lock()
        defer { lock.unlock() }
        ensureDiskLoadedLocked()
        memoryCache[nodeId] = token
        persistLocked()
    }

    static func loadToken(forNodeId nodeId: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        ensureDiskLoadedLocked()
        return memoryCache[nodeId]
    }

    static func deleteToken(forNodeId nodeId: String) {
        lock.lock()
        defer { lock.unlock() }
        ensureDiskLoadedLocked()
        memoryCache.removeValue(forKey: nodeId)
        persistLocked()
    }
    #else
    private static let service = "app.pier.tokens"

    static func saveToken(_ token: String, forNodeId nodeId: String) {
        lock.lock()
        memoryCache[nodeId] = token
        lock.unlock()

        let data = Data(token.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: nodeId
        ]
        SecItemDelete(query as CFDictionary)

        var insert = query
        insert[kSecValueData as String] = data
        insert[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(insert as CFDictionary, nil)
    }

    static func loadToken(forNodeId nodeId: String) -> String? {
        lock.lock()
        if let cached = memoryCache[nodeId] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: nodeId,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data,
              let token = String(data: data, encoding: .utf8) else { return nil }
        lock.lock()
        memoryCache[nodeId] = token
        lock.unlock()
        return token
    }

    static func deleteToken(forNodeId nodeId: String) {
        lock.lock()
        memoryCache.removeValue(forKey: nodeId)
        lock.unlock()

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: nodeId
        ]
        SecItemDelete(query as CFDictionary)
    }
    #endif
}
