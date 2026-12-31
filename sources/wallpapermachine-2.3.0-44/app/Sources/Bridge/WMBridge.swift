import Foundation
import Security
import os.log

// MARK: - AppLog (compatible with ported Mac WallpaperMachine Steam & Workshop services)

enum AppLog {
    private static let logger = Logger(subsystem: "com.tony.wallpapermachine", category: "app")
    private static let queue = DispatchQueue(label: "com.tony.wallpapermachine.log")
    private static let logURL = URL(fileURLWithPath: "/var/mobile/Library/Logs/wallpapermachine-app.log")
    private static let maxBytes: UInt64 = 512 * 1024

    static func debug(_ message: String) {
        logger.debug("\(message, privacy: .public)")
    }

    static func info(_ message: String) {
        logger.info("\(message, privacy: .public)")
        append("[INFO] \(message)")
    }

    static func warn(_ message: String) {
        logger.warning("\(message, privacy: .public)")
        append("[WARN] \(message)")
    }

    static func error(_ message: String) {
        logger.error("\(message, privacy: .public)")
        append("[ERR ] \(message)")
    }

    private static func append(_ line: String) {
        let stamp = ISO8601DateFormatter().string(from: Date())
        let entry = "\(stamp) \(line)\n"
        queue.async {
            let fm = FileManager.default
            if let attrs = try? fm.attributesOfItem(atPath: logURL.path),
               let size = attrs[.size] as? UInt64, size > maxBytes {
                try? fm.removeItem(at: logURL)
            }
            if !fm.fileExists(atPath: logURL.path) {
                fm.createFile(atPath: logURL.path, contents: Data(entry.utf8))
            } else if let handle = try? FileHandle(forWritingTo: logURL) {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: Data(entry.utf8))
            }
        }
    }
}

// MARK: - Native Engine & Steam Decompressor Bridge

enum WMBridge {
    struct DecompressError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    static func decompressSteamContent(_ data: Data) throws -> Data {
        var outPtr: UnsafeMutablePointer<UInt8>?
        var outLen: Int = 0
        var errBuf = [UInt8](repeating: 0, count: 512)

        let rc: Int32 = data.withUnsafeBytes { raw in
            let base = raw.bindMemory(to: UInt8.self).baseAddress
            return wm_decompress_steam_content(base, data.count, &outPtr, &outLen, &errBuf, errBuf.count)
        }

        guard rc == 0 else {
            let msg = errBuf.withUnsafeBufferPointer { buf -> String in
                if let p = buf.baseAddress {
                    return String(cString: p)
                }
                return "Steam content decompression failed (\(rc))"
            }
            throw DecompressError(message: msg.isEmpty ? "Steam content decompression failed (\(rc))" : msg)
        }

        guard let ptr = outPtr else { return Data() }
        defer { wm_steam_free(ptr, outLen) }
        return Data(bytes: ptr, count: outLen)
    }

    static func systemFreeSpace(at url: URL) -> Int64? {
        let keys: Set<URLResourceKey> = [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey]
        guard let values = try? url.resourceValues(forKeys: keys) else { return nil }
        if let important = values.volumeAvailableCapacityForImportantUsage, important > 0 {
            return important
        }
        return values.volumeAvailableCapacity.map(Int64.init)
    }

    static func requiredFreeBytes(expected: Int64, alreadyStaged: Int64, installingAssets: Bool) -> Int64? {
        let margin: Int64 = installingAssets ? 256 * 1024 * 1024 : 64 * 1024 * 1024
        let remaining = max(0, expected - alreadyStaged)
        return remaining + margin
    }
}

// MARK: - Keychain / Secure Credential Store (matches Mac KeychainGenericPassword contract)

protocol KeychainItemCalls: Sendable {
    func copyMatching(_ query: CFDictionary, _ result: UnsafeMutablePointer<CFTypeRef?>?) -> OSStatus
    func add(_ query: CFDictionary) -> OSStatus
    func update(_ query: CFDictionary, _ attributes: CFDictionary) -> OSStatus
    func delete(_ query: CFDictionary) -> OSStatus
}

struct SystemKeychain: KeychainItemCalls {
    func copyMatching(_ query: CFDictionary, _ result: UnsafeMutablePointer<CFTypeRef?>?) -> OSStatus {
        SecItemCopyMatching(query, result)
    }
    func add(_ query: CFDictionary) -> OSStatus {
        SecItemAdd(query, nil)
    }
    func update(_ query: CFDictionary, _ attributes: CFDictionary) -> OSStatus {
        SecItemUpdate(query, attributes)
    }
    func delete(_ query: CFDictionary) -> OSStatus {
        SecItemDelete(query)
    }
}

struct KeychainGenericPassword: Sendable {
    struct Error: LocalizedError {
        let status: OSStatus
        var errorDescription: String? { "Keychain error (\(status))" }
    }

    let service: String
    let account: String
    let label: String
    let calls: any KeychainItemCalls

    private var fallbackURL: URL {
        let dir = URL(fileURLWithPath: "/var/mobile/Library/Preferences/com.tony.wallpapermachine.secrets", isDirectory: true)
        let safe = "\(service)_\(account)".replacingOccurrences(of: "/", with: "_")
        return dir.appendingPathComponent("\(safe).dat")
    }

    func read() throws -> Data? {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        let status = calls.copyMatching(query as CFDictionary, &result)
        if status == errSecSuccess, let data = result as? Data, !data.isEmpty {
            return data
        }
        // Fallback for jailbroken unsigned/rootless environments where Keychain entitlement is restricted
        if let data = try? Data(contentsOf: fallbackURL), !data.isEmpty {
            return data
        }
        if status == errSecItemNotFound || status == errSecMissingEntitlement {
            return nil
        }
        query.removeAll()
        return nil
    }

    func write(_ data: Data) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let attrs: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrLabel as String: label,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        var status = calls.update(query as CFDictionary, attrs as CFDictionary)
        if status == errSecItemNotFound {
            var addQuery = query
            for (k, v) in attrs { addQuery[k] = v }
            status = calls.add(addQuery as CFDictionary)
        }
        // Also mirror to protected 0600 local fallback so rootless launch never loses Steam login
        let dir = fallbackURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try data.write(to: fallbackURL, options: [.atomic])
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fallbackURL.path)
        if status != errSecSuccess && status != errSecMissingEntitlement {
            AppLog.warn("Keychain write status=\(status), persisted via protected fallback")
        }
    }

    func remove() throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        _ = calls.delete(query as CFDictionary)
        if FileManager.default.fileExists(atPath: fallbackURL.path) {
            try FileManager.default.removeItem(at: fallbackURL)
        }
    }
}
