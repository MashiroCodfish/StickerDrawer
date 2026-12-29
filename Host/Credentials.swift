import Foundation
import Security

struct Credentials: Codable, Equatable {
    let apiID: Int
    let apiHash: String

    static func parse(idValue: Any?, hashValue: Any?) -> Credentials? {
        let rawID: Int?
        if let number = idValue as? Int { rawID = number }
        else if let text = idValue as? String {
            rawID = Int(text.trimmingCharacters(in: .whitespacesAndNewlines))
        } else { rawID = nil }
        guard let id = rawID, id > 0, id <= Int(Int32.max),
              let rawHash = (hashValue as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              rawHash.count == 32, rawHash.allSatisfy(\.isHexDigit) else { return nil }
        return Credentials(apiID: id, apiHash: rawHash)
    }

    static var bundled: Credentials? {
        let info = Bundle.main.infoDictionary
        return parse(idValue: info?["TelegramAPIID"], hashValue: info?["TelegramAPIHash"])
    }

    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "\(StickerLibrary.hostBundleID).telegram",
         kSecAttrAccount as String: "app"]
    }

    static func load() throws -> Credentials? {
        var search = query
        search[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(search as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
        return try JSONDecoder().decode(Credentials.self, from: data)
    }

    func save() throws {
        let fields: [String: Any] = [
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            kSecValueData as String: try JSONEncoder().encode(self)
        ]
        let item = Self.query.merging(fields) { _, value in value }
        var status = SecItemAdd(item as CFDictionary, nil)
        if status == errSecDuplicateItem {
            status = SecItemUpdate(Self.query as CFDictionary, fields as CFDictionary)
        }
        guard status == errSecSuccess else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
    }
}
