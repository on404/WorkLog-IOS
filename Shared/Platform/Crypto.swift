import Foundation
import CryptoKit
import CommonCrypto
import Security

/// Password-protected backup files, the same format as the Android app:
/// "WLENC1" + salt (16) + nonce (12) + AES-256-GCM ciphertext and tag, with the key made from
/// the password by PBKDF2-HMAC-SHA256 (120,000 rounds) and "WLENC1" as additional data.
enum CryptoBox {
    static let magic = Data("WLENC1".utf8)
    static let rounds: UInt32 = 120_000

    static func isEncrypted(_ d: Data) -> Bool { d.count > magic.count + 28 && d.prefix(magic.count) == magic }

    static func key(_ password: String, _ salt: Data) -> SymmetricKey? {
        var out = [UInt8](repeating: 0, count: 32)
        let pw = Array(password.utf8CString)          // ends with a 0 that is not counted
        let s = [UInt8](salt)
        let status = CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), pw, pw.count - 1, s, s.count,
                                          CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), rounds, &out, out.count)
        return Int(status) == kCCSuccess ? SymmetricKey(data: out) : nil
    }

    static func encrypt(_ plain: Data, password: String) -> Data? {
        var salt = Data(count: 16)
        guard salt.withUnsafeMutableBytes({ SecRandomCopyBytes(kSecRandomDefault, 16, $0.baseAddress!) }) == errSecSuccess,
              let k = key(password, salt), case let nonce = AES.GCM.Nonce(),
              let box = try? AES.GCM.seal(plain, using: k, nonce: nonce, authenticating: magic) else { return nil }
        return magic + salt + Data(nonce) + box.ciphertext + box.tag
    }

    /// Nil if the password is wrong or the file was changed.
    static func decrypt(_ d: Data, password: String) -> Data? {
        guard isEncrypted(d) else { return nil }
        let b = [UInt8](d)
        let m = magic.count
        let salt = Data(b[m..<(m + 16)])
        let iv = Data(b[(m + 16)..<(m + 28)])
        let body = Data(b[(m + 28)...])
        guard body.count >= 16, let k = key(password, salt), let nonce = try? AES.GCM.Nonce(data: iv),
              let box = try? AES.GCM.SealedBox(nonce: nonce, ciphertext: body.prefix(body.count - 16), tag: body.suffix(16)) else { return nil }
        return try? AES.GCM.open(box, using: k, authenticating: magic)
    }
}

/// The backup password, kept in the Keychain (this device only) so automatic backups are protected too.
enum BackupPassword {
    private static let account = "backup-password"
    private static let service = "io.github.on404.worklog"

    private static var base: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    static func read() -> String? {
        var q = base
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    static func save(_ password: String?) {
        SecItemDelete(base as CFDictionary)
        guard let p = password, !p.isEmpty else { return }
        var q = base
        q[kSecValueData as String] = Data(p.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(q as CFDictionary, nil)
    }

    static var isSet: Bool { read() != nil }
}

/// Backup files: plain JSON, or protected with the backup password when one is set.
enum BackupFile {
    struct NeedPassword: Error { let wrong: Bool }

    static func bytes() -> Data {
        let json = Env.data.backupJson()
        if let pw = BackupPassword.read(), let enc = CryptoBox.encrypt(json, password: pw) { return enc }
        return json
    }

    /// Reads a backup; a protected one needs [password] (or the saved backup password).
    static func read(_ data: Data, password: String? = nil) throws -> DataBackup.Contents {
        if CryptoBox.isEncrypted(data) {
            guard let pw = password ?? BackupPassword.read() else { throw NeedPassword(wrong: false) }
            guard let plain = CryptoBox.decrypt(data, password: pw) else { throw NeedPassword(wrong: password != nil) }
            return try DataBackup.parse(plain)
        }
        return try DataBackup.parse(data)
    }
}
