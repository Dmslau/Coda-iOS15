import Combine
import CryptoKit
import Foundation
import Security

enum MusicProvider: String, Codable, CaseIterable, Identifiable {
    case netease, qq, kugou, qishui, bodian
    var id: String { rawValue }
    var supportsFavoriteChanges: Bool { supports(.favoriteChanges) }
    /// NetEase's playlistChanges covers track edits only; renaming is wired per platform.
    var supportsPlaylistRename: Bool { self != .netease && supports(.playlistChanges) }
    var name: String {
        switch self { case .netease: return "网易云音乐"; case .qq: return "QQ 音乐"; case .kugou: return "酷狗音乐"; case .qishui: return "汽水音乐"; case .bodian: return "波点音乐" }
    }
}

/// Readable by networking code without depending on the UI's executor.
final class MusicProviderContext: @unchecked Sendable {
    static let shared = MusicProviderContext()
    private let lock = NSLock()
    private let defaults: UserDefaults
    private var provider: MusicProvider
    init(provider: MusicProvider? = nil, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.provider = provider ?? MusicProvider(rawValue: defaults.string(forKey: "music.provider") ?? "") ?? .netease
    }
    private var revision = UUID()
    /// Aggregated loading talks to several platforms at once. Work inside a scope
    /// reads its own platform as `current`; everything else keeps the active one.
    @TaskLocal static var scoped: MusicProvider?
    var current: MusicProvider { Self.scoped ?? lock.withLock { provider } }

    static func scope<T>(_ provider: MusicProvider, isolation: isolated (any Actor)? = #isolation,
                         _ operation: () async throws -> T) async rethrows -> T {
        try await $scoped.withValue(provider, operation: operation, isolation: isolation)
    }

    private var fmSource: MusicProvider?
    /// The platform whose personal FM is playing.
    var fmProvider: MusicProvider? {
        get { lock.withLock { fmSource } }
        set { lock.withLock { fmSource = newValue } }
    }
    /// The platform a request for `id` must use, or nil when it is already current.
    func route(for id: Int?) async -> MusicProvider? {
        guard let id,
              let owner = await PlatformMusicAPI.shared.provider(ofID: id), owner != current else { return nil }
        return owner
    }
    var authenticationKey: String? {
        "\(current.rawValue):\(ticket):\(current == .netease ? NeteaseClient.shared.authenticationFingerprint ?? "guest" : "platform")"
    }
    var ticket: UUID { lock.withLock { revision } }
    func activate(_ value: MusicProvider) {
        lock.withLock { provider = value; revision = UUID() }
        defaults.set(value.rawValue, forKey: "music.provider")
    }
    func requireNetease() throws {
        guard current == .netease else { throw MusicProviderError.unsupported }
    }
    func check(_ ticket: UUID) throws {
        try Task.checkCancellation()
        guard self.ticket == ticket else { throw CancellationError() }
    }
}

enum MusicProviderError: LocalizedError {
    case unsupported, missingTrack, storage(OSStatus)
    var errorDescription: String? {
        switch self {
        case .unsupported: return "当前音乐平台暂不支持此功能"
        case .missingTrack: return "歌曲来源信息已失效，请重新加载歌单或搜索"
        case .storage(let code): return "账号凭证保存失败（\(code)）"
        }
    }
}

/// Adapter persistence and saved account sessions live in this app's keychain.
/// No cookies or tokens are written to UserDefaults or logs.
final class ProviderCredentialDefaults {
    static let shared = ProviderCredentialDefaults()
    private let service = CodaIdentity.keychainService("music-accounts")
    private var query: [String: Any] { [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service] }
    private(set) var lastError: OSStatus?
    private let fallbackLock = NSLock()
    private lazy var fallbackDirectory: URL = CodaDirectories.applicationSupport("Credentials")
    #if os(macOS)
    // Providers repeatedly read their defaults during request signing. Ask for
    // each credential once per process, including after cancelled authorization.
    // Successful writes replace this cache so a new login takes effect at once.
    private let credentialLock = NSRecursiveLock()
    private var cachedCredentials: [String: Data] = [:]
    private var attemptedReads: Set<String> = []
    #endif
    func data(forKey key: String) -> Data? {
        #if os(macOS)
        credentialLock.lock()
        defer { credentialLock.unlock() }
        if attemptedReads.contains(key) { return cachedCredentials[key] }
        #endif
        var q = query
        q[kSecAttrAccount as String] = key
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &result)
        if status == errSecSuccess, let data = result as? Data {
            lastError = nil
            #if os(macOS)
            attemptedReads.insert(key)
            cachedCredentials[key] = data
            #endif
            return data
        }
        // Keychain is unavailable on some iOS 15 environments (securityd not
        // running). Fall back to the app's sandbox file written by `set`.
        if let fallback = readFallback(forKey: key) {
            lastError = nil
            #if os(macOS)
            attemptedReads.insert(key)
            cachedCredentials[key] = fallback
            #endif
            return fallback
        }
        lastError = status == errSecSuccess ? nil : status
        #if os(macOS)
        attemptedReads.insert(key)
        cachedCredentials[key] = nil
        #endif
        return nil
    }
    func dictionary(forKey key: String) -> [String: Any]? {
        guard let data = data(forKey: key) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }
    func string(forKey key: String) -> String? { data(forKey: key).flatMap { String(data: $0, encoding: .utf8) } }
    @discardableResult func set(_ value: Any, forKey key: String) -> Bool {
        #if os(macOS)
        credentialLock.lock()
        defer { credentialLock.unlock() }
        #endif
        let data: Data?
        if let bytes = value as? Data { data = bytes }
        else if let text = value as? String { data = Data(text.utf8) }
        else { data = try? JSONSerialization.data(withJSONObject: value) }
        guard let data else { return false }
        var q = query
        q[kSecAttrAccount as String] = key
        let attributes = [kSecValueData as String: data]
        var status = SecItemUpdate(q as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            q[kSecValueData as String] = data
            q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            status = SecItemAdd(q as CFDictionary, nil)
        }
        if status == errSecSuccess {
            lastError = nil
            removeFallback(forKey: key)
            #if os(macOS)
            attemptedReads.insert(key)
            cachedCredentials[key] = data
            #endif
            return true
        }
        if writeFallback(data, forKey: key) {
            lastError = nil
            #if os(macOS)
            attemptedReads.insert(key)
            cachedCredentials[key] = data
            #endif
            return true
        }
        lastError = status
        return false
    }
    func removeObject(forKey key: String) {
        #if os(macOS)
        credentialLock.lock()
        defer { credentialLock.unlock() }
        #endif
        var q = query; q[kSecAttrAccount as String] = key
        let status = SecItemDelete(q as CFDictionary)
        removeFallback(forKey: key)
        lastError = (status == errSecSuccess || status == errSecItemNotFound) ? nil : status
        #if os(macOS)
        if status == errSecSuccess || status == errSecItemNotFound {
            attemptedReads.insert(key)
            cachedCredentials[key] = nil
        }
        #endif
    }

    // MARK: - Keychain-less fallback

    private func fallbackURL(forKey key: String) -> URL {
        let digest = SHA256.hash(data: Data(key.utf8))
            .map { String(format: "%02x", $0) }.joined()
        return fallbackDirectory.appendingPathComponent(digest)
    }

    private func readFallback(forKey key: String) -> Data? {
        fallbackLock.lock()
        defer { fallbackLock.unlock() }
        return try? Data(contentsOf: fallbackURL(forKey: key))
    }

    private func writeFallback(_ data: Data, forKey key: String) -> Bool {
        fallbackLock.lock()
        defer { fallbackLock.unlock() }
        let url = fallbackURL(forKey: key)
        do {
            try FileManager.default.createDirectory(at: fallbackDirectory, withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    private func removeFallback(forKey key: String) {
        fallbackLock.lock()
        defer { fallbackLock.unlock() }
        try? FileManager.default.removeItem(at: fallbackURL(forKey: key))
    }
}

extension Notification.Name {
    static let qqLoginDidUpdate = Notification.Name("coda.qqLoginDidUpdate")
    static let kugouLoginDidUpdate = Notification.Name("coda.kugouLoginDidUpdate")
}

extension Data {
    func md5Hex() -> String { Insecure.MD5.hash(data: self).map { String(format: "%02x", $0) }.joined() }
}
func providerLocalized(_ chinese: String, _ english: String) -> String {
    Locale.preferredLanguages.first?.hasPrefix("zh") == true ? chinese : english
}
