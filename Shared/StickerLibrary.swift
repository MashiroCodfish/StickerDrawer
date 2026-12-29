import Foundation
import ImageIO
import UniformTypeIdentifiers
import UIKit

struct StickerPack: Identifiable, Codable, Equatable {
    static let favoritesID = "starred"
    var isFavorites: Bool { id == Self.favoritesID }

    let id: String
    let title: String
    let stickers: [StickerItem]
    // 原来的清单没有开关字段，已有贴纸包仍然在键盘里显示。
    var hidden: Bool? = nil
    var enabled: Bool { hidden != true }
}

struct StickerItem: Identifiable, Codable, Equatable {
    let id: String
    let emoji: String
    let file: String

    var isAnimated: Bool { file.hasSuffix(".gif") }

    static func isImageFile(_ name: String) -> Bool {
        !name.contains("/") && (name.hasSuffix(".png") || name.hasSuffix(".gif"))
    }

    func url(in folder: URL) -> URL {
        folder.appendingPathComponent(file)
    }

    func dragItem(in folder: URL) -> UIDragItem {
        let url = url(in: folder)
        let provider = NSItemProvider()
        provider.suggestedName = file
        // 只提供原始 GIF 或 PNG，避免接收方取到预览图的单帧。
        provider.registerDataRepresentation(for: isAnimated ? .gif : .png, visibility: .all) { complete in
            do { complete(try Data(contentsOf: url), nil) }
            catch { complete(nil, error) }
            return nil
        }
        let item = UIDragItem(itemProvider: provider)
        item.localObject = id
        return item
    }

    static var example: StickerItem {
        StickerItem(id: "test", emoji: L10n.string("example.emoji"), file: "Countdown.gif")
    }
}

// Telegram 的收藏和普通贴纸包一起保存。本机的更改另存，自动刷新时不会覆盖。
struct StickerPreferences: Codable, Equatable {
    var added: [StickerItem] = []
    var hidden: Set<String> = []
    // 已有用户的 LocalFavorites.json 只记录收藏，未移除任何贴纸。
    private var removed: [StickerItem]?
    var removedItems: [StickerItem] { removed ?? [] }
    var removedIDs: Set<String> { Set(removedItems.map(\.id)) }

    mutating func remove(_ item: StickerItem) {
        guard !removedItems.contains(where: { $0.id == item.id }) else { return }
        removed = [item] + removedItems
    }

    mutating func restore(_ id: String) {
        removed?.removeAll { $0.id == id }
    }

    mutating func restoreAll() { removed = nil }

    func visiblePacks(_ packs: [StickerPack]) -> [StickerPack] {
        let ids = removedIDs
        if ids.isEmpty { return packs.filter { !$0.isFavorites } }
        return packs.compactMap { pack in
            guard !pack.isFavorites else { return nil }
            let items = pack.stickers.filter { !ids.contains($0.id) }
            return StickerPack(id: pack.id, title: pack.title, stickers: items, hidden: pack.hidden)
        }
    }

    func merged(with telegram: [StickerItem]) -> [StickerItem] {
        var seen = hidden.union(removedIDs)
        return (added + telegram).filter { seen.insert($0.id).inserted }
    }

    mutating func toggle(_ item: StickerItem, telegram: [StickerItem]) {
        let imported = telegram.contains { $0.id == item.id }
        let removing = merged(with: telegram).contains { $0.id == item.id }
        added.removeAll { $0.id == item.id }
        if removing {
            if imported { hidden.insert(item.id) }
        } else {
            hidden.remove(item.id)
            if !imported { added.insert(item, at: 0) }
        }
    }

    static func load(in folder: URL) throws -> StickerPreferences {
        let url = folder.appendingPathComponent("LocalFavorites.json")
        guard FileManager.default.fileExists(atPath: url.path) else { return StickerPreferences() }
        let value = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
        guard (value.added + value.removedItems).allSatisfy({ StickerItem.isImageFile($0.file) }) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return value
    }

    func save(in folder: URL) throws {
        try JSONEncoder().encode(self).write(to: folder.appendingPathComponent("LocalFavorites.json"), options: .atomic)
    }
}

struct StickerLibrary {
    static let hostBundleID: String = {
        let id = Bundle.main.bundleIdentifier ?? "io.github.mashirocodfish.stickerdrawer"
        return id.hasSuffix(".keyboard") ? String(id.dropLast(".keyboard".count)) : id
    }()

    static let keyboardBundleID: String = hostBundleID + ".keyboard"

    static func resolveGroupID(infoGroupID: String?, hostBundleID: String, canAccess: (String) -> Bool) -> String {
        let derived = "group.\(hostBundleID)"
        var candidates: [String] = []
        if let configured = infoGroupID?.trimmingCharacters(in: .whitespacesAndNewlines),
           !configured.isEmpty, !configured.contains("$(") {
            candidates.append(configured)
        }
        if !candidates.contains(derived) { candidates.append(derived) }
        for id in candidates where canAccess(id) { return id }
        return candidates.first ?? derived
    }

    static let groupID: String = resolveGroupID(
        infoGroupID: Bundle.main.object(forInfoDictionaryKey: "AppGroupID") as? String,
        hostBundleID: hostBundleID
    ) { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0) != nil }

    static let sharedDefaults = UserDefaults(suiteName: groupID)
    static var trialInput: UITextContentType { UITextContentType(rawValue: groupID + ".trial") }
    static let trialShareKey = "trialShareFile"
    static let resetHistoryKey = "resetKeyboardHistory"

    let folder: URL
    private var manifest: URL { folder.appendingPathComponent("Packs.json") }

    init() throws {
        guard let root = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: Self.groupID
        ) else { throw LibraryError.unavailable }
        folder = root.appendingPathComponent("Stickers", isDirectory: true)
    }

    func load() throws -> [StickerPack] {
        guard FileManager.default.fileExists(atPath: manifest.path) else { return [] }
        let packs = try JSONDecoder().decode([StickerPack].self, from: Data(contentsOf: manifest))
        guard Set(packs.map(\.id)).count == packs.count,
              packs.allSatisfy({ $0.stickers.allSatisfy { StickerItem.isImageFile($0.file) } })
        else { throw CocoaError(.fileReadCorruptFile) }
        return packs
    }

    func prepare() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var directory = folder
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try directory.setResourceValues(flags)
    }

    // 主 App 是唯一写入者。先发布完整目录，再移除不再被任何贴纸包使用的文件。
    func save(_ packs: [StickerPack]) throws {
        try JSONEncoder().encode(packs).write(to: manifest, options: .atomic)
    }

    // 先取得目录快照。快照之后新下载的文件不在本次清理范围内。
    func prune(keeping packs: [StickerPack]) async throws {
        try Task.checkCancellation()
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        let local = try StickerPreferences.load(in: folder)
        let retained = local.added + local.removedItems
        let names = Set(packs.flatMap { $0.stickers.map(\.file) } + retained.map(\.file))
        for url in files where ["png", "gif"].contains(url.pathExtension) && !names.contains(url.lastPathComponent) {
            try Task.checkCancellation()
            try FileManager.default.removeItem(at: url)
        }
    }

    func diskUsageBytes() async throws -> Int64 {
        let urls = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])
        var total: Int64 = 0
        for url in urls {
            try Task.checkCancellation()
            do {
                let bytes = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize
                total += Int64(bytes ?? 0)
            } catch CocoaError.fileReadNoSuchFile {
                // 同步期间文件可能刚被删除。
                continue
            }
        }
        return total
    }

    enum LibraryError: LocalizedError {
        case unavailable
        var errorDescription: String? { L10n.string("error.libraryUnavailable") }
    }
}
