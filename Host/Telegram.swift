// Telegram 连接流程改写自 Shiiru 的 TelegramService，Copyright 2026 Alan Ye，GPL-2.0-or-later。
// 2026-12-29 修改了账号退出、同步队列和本地存储处理。
import UIKit
import UniformTypeIdentifiers
import Combine
import TDLibKit

@MainActor
final class Telegram: ObservableObject {
    enum Step: Equatable {
        case credentials, connecting, phone, code, password, email, emailCode, ready, unsupported, storageError
    }

    enum Prompt: Equatable {
        case none
        case phone
        case codeTelegram
        case codeGeneric
        case email
        case emailCode(String)
        case password
        case passwordHint(String)
        case waitRegistration
        case waitPremium
        case waitOtherDevice
        case custom(String)

        var text: String {
            switch self {
            case .none: return ""
            case .phone: return L10n.string("signin.prompt.phone")
            case .codeTelegram: return L10n.string("signin.prompt.codeTelegram")
            case .codeGeneric: return L10n.string("signin.prompt.codeGeneric")
            case .email: return L10n.string("signin.prompt.email")
            case .emailCode(let pattern): return L10n.format("signin.prompt.emailCode", pattern)
            case .password: return L10n.string("signin.prompt.password")
            case .passwordHint(let hint): return L10n.format("signin.prompt.passwordHint", hint)
            case .waitRegistration: return L10n.string("signin.prompt.waitRegistration")
            case .waitPremium: return L10n.string("signin.prompt.waitPremium")
            case .waitOtherDevice: return L10n.string("signin.prompt.waitOtherDevice")
            case .custom(let message): return message
            }
        }
    }

    private static let autoAddKey = "autoAddNewPacks"
    private static let knownSetsKey = "knownStickerSetIDs"

    @Published private(set) var step: Step = .credentials
    @Published private(set) var prompt: Prompt = .none
    @Published private(set) var currentUser: User?
    @Published private(set) var avatar: UIImage?
    @Published private(set) var expectsTextCode = false
    @Published private(set) var sets: [StickerSetInfo] = []
    @Published private(set) var refreshing = false
    @Published private(set) var submitting = false
    @Published private(set) var packs: [StickerPack] = [] {
        didSet { itemIndex = nil }
    }
    @Published private(set) var progress: Progress?
    @Published private(set) var pending = Set<String>()
    @Published private(set) var syncErrors: [String: String] = [:]
    @Published private(set) var preferences = StickerPreferences() {
        didSet { itemIndex = nil }
    }
    @Published private(set) var storageRevision = 0
    @Published var autoAddNewPacks: Bool = UserDefaults.standard.bool(forKey: autoAddKey) {
        didSet { UserDefaults.standard.set(autoAddNewPacks, forKey: Self.autoAddKey) }
    }
    @Published var failure: String?

    let usesBundledCredentials: Bool

    private var imported: [StickerItem] {
        packs.first(where: \.isFavorites)?.stickers ?? []
    }

    var favorites: [StickerItem] { preferences.merged(with: imported) }

    var displayName: String {
        let joined = [currentUser?.firstName, currentUser?.lastName]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return joined.isEmpty ? L10n.string("settings.account.loading") : joined
    }

    var formattedPhone: String? {
        guard let phone = currentUser?.phoneNumber, !phone.isEmpty else { return nil }
        return CountryCodes.formatInternational(phone)
    }

    struct Progress {
        var pack: String
        var current: Int
        var total: Int
    }

    private let manager = TDLibClientManager()
    private var client: TDLibClient?
    private var credentials: Credentials?
    private enum Job {
        case pack(StickerSetInfo)
        case favorites

        var key: String {
            switch self {
            case .pack(let set): return set.key
            case .favorites: return StickerPack.favoritesID
            }
        }
    }

    private var queue: [Job] = []
    private var activeKey: String?
    private var pendingFavoriteIDs: [Int]?
    private var pendingSetIDs: [TdInt64]?
    private var syncTask: Task<Void, Never>?
    private var pruneTask: Task<Void, Never>?
    private var itemIndex: [String: StickerItem]?
    private var needsPruning = true
    private var libraryRevision = 0
    private var refreshingUser = false
    private var avatarFileID: Int?
    let artwork = PackArtwork()
    private var editingCredentials = false

    init() {
        usesBundledCredentials = Credentials.bundled != nil
        openLibrary()
    }

    func openLibrary() {
        do {
            let store = try StickerLibrary()
            try store.prepare()
            packs = try store.load()
            preferences = try StickerPreferences.load(in: store.folder)
            if client != nil {
                showPhoneLogin()
            } else if let keys = try Credentials.bundled ?? Credentials.load() {
                start(keys)
            } else {
                step = .credentials
            }
        } catch {
            step = .storageError
            prompt = .custom(error.localizedDescription)
        }
    }

    private func start(_ keys: Credentials) {
        credentials = keys
        step = .connecting
        let client = manager.createClient { [weak self] data, source in
            guard let update = try? source.decoder.decode(Update.self, from: data) else { return }
            // 大量文件进度和聊天更新与贴纸界面无关，留在 TDLib 的回调队列。
            switch update {
            case .updateAuthorizationState, .updateConnectionState, .updateUser,
                 .updateFavoriteStickers, .updateInstalledStickerSets: break
            default: return
            }
            Task { @MainActor [weak self] in
                guard let self, self.client === source else { return }
                switch update {
                case .updateAuthorizationState(let value):
                    await self.authorize(value.authorizationState)
                case .updateConnectionState(let value):
                    if value.state == .connectionStateReady, self.step == .ready, self.currentUser == nil {
                        Task { await self.refreshUser() }
                    }
                case .updateUser(let value) where value.user.id == self.currentUser?.id:
                    self.currentUser = value.user
                    Task { await self.loadAvatar() }
                case .updateFavoriteStickers(let value) where self.step == .ready:
                    if self.activeKey == StickerPack.favoritesID {
                        self.pendingFavoriteIDs = value.stickerIds
                    } else {
                        self.syncFavorites()
                    }
                case .updateInstalledStickerSets(let value) where self.step == .ready:
                    guard case .stickerTypeRegular = value.stickerType else { return }
                    if self.refreshing { self.pendingSetIDs = value.stickerSetIds }
                    else { await self.refresh() }
                default: break
                }
            }
        }
        self.client = client
        artwork.client = client
        _ = try? client.execute(query: DTO(SetLogVerbosityLevel(newVerbosityLevel: 0)))
    }

    func configure(_ keys: Credentials) {
        do {
            try keys.save()
            start(keys)
        } catch { report(error) }
    }

    private func authorize(_ state: AuthorizationState) async {
        guard let client else { return }
        prompt = .none
        expectsTextCode = false
        switch state {
        case .authorizationStateWaitTdlibParameters:
            guard let keys = credentials else { return }
            let files = FileManager.default
            let db = files.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("Telegram", isDirectory: true)
            let cache = files.urls(for: .cachesDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("Downloads", isDirectory: true)
            do {
                try files.createDirectory(at: db, withIntermediateDirectories: true, attributes: [
                    .protectionKey: FileProtectionType.completeUnlessOpen
                ])
                var dbURL = db
                var flags = URLResourceValues()
                flags.isExcludedFromBackup = true
                try dbURL.setResourceValues(flags)
                _ = try await client.setTdlibParameters(
                    apiHash: keys.apiHash, apiId: keys.apiID, applicationVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
                    databaseDirectory: db.path, databaseEncryptionKey: nil,
                    deviceModel: UIDevice.current.model, filesDirectory: cache.path,
                    systemLanguageCode: AppLanguage.current.resolvedCode,
                    systemVersion: UIDevice.current.systemVersion,
                    useChatInfoDatabase: false, useFileDatabase: true, useMessageDatabase: false,
                    useSecretChats: false, useTestDc: false)
            } catch {
                guard self.client === client, step == .connecting else { return }
                prompt = .custom(Self.description(error))
                step = .unsupported
            }
        case .authorizationStateWaitPhoneNumber:
            showPhoneLogin()
        case .authorizationStateWaitCode(let info):
            step = .code
            switch info.codeInfo.type {
            case .authenticationCodeTypeTelegramMessage:
                prompt = .codeTelegram
            case .authenticationCodeTypeSmsWord, .authenticationCodeTypeSmsPhrase:
                expectsTextCode = true
                prompt = .codeGeneric
            default:
                prompt = .codeGeneric
            }
        case .authorizationStateWaitEmailAddress:
            step = .email
            prompt = .email
        case .authorizationStateWaitEmailCode(let state):
            step = .emailCode
            prompt = .emailCode(state.codeInfo.emailAddressPattern)
        case .authorizationStateWaitPassword(let state):
            step = .password
            prompt = state.passwordHint.isEmpty ? .password : .passwordHint(state.passwordHint)
        case .authorizationStateReady:
            step = .ready
            await refresh()
        case .authorizationStateLoggingOut:
            step = .connecting
            do { try clearAccount() }
            catch { report(error) }
        case .authorizationStateClosing:
            step = .connecting
            stop()
            artwork.clear()
        case .authorizationStateClosed:
            sets = []
            currentUser = nil
            avatar = nil
            avatarFileID = nil
            refreshingUser = false
            refreshing = false
            self.client = nil
            if editingCredentials {
                editingCredentials = false
                step = .credentials
            } else if let credentials { start(credentials) }
        case .authorizationStateWaitRegistration:
            step = .unsupported
            prompt = .waitRegistration
        case .authorizationStateWaitPremiumPurchase:
            step = .unsupported
            prompt = .waitPremium
        case .authorizationStateWaitOtherDeviceConfirmation:
            step = .unsupported
            prompt = .waitOtherDevice
        }
    }

    private func refreshUser() async {
        guard !refreshingUser, step == .ready, let client else { return }
        refreshingUser = true
        defer { if self.client === client { refreshingUser = false } }
        for attempt in 0..<3 {
            guard step == .ready, self.client === client else { return }
            if let me = try? await client.getMe() {
                guard step == .ready, self.client === client else { return }
                currentUser = me
                await loadAvatar()
                return
            }
            try? await Task.sleep(nanoseconds: UInt64(1 << attempt) * 1_000_000_000)
        }
    }

    private func loadAvatar() async {
        guard let file = currentUser?.profilePhoto?.small, let client else {
            avatar = nil
            avatarFileID = nil
            return
        }
        if avatarFileID == file.id, avatar != nil { return }
        guard let downloaded = try? await client.downloadFile(
            fileId: file.id, limit: 0, offset: 0, priority: 16, synchronous: true
        ), downloaded.local.isDownloadingCompleted,
              let image = UIImage(contentsOfFile: downloaded.local.path) else { return }
        guard step == .ready, self.client === client, currentUser?.profilePhoto?.small.id == file.id else { return }
        avatarFileID = file.id
        avatar = image
    }

    func editCredentials() async {
        guard !usesBundledCredentials, !submitting, let client else { return }
        submitting = true
        defer { submitting = false }
        editingCredentials = true
        do { _ = try await client.close() }
        catch { editingCredentials = false; report(error) }
    }

    func changePhone() async {
        guard !submitting, let client else { return }
        // 初始化失败或等待扫码时 TDLib 不接受新号码。
        if case .custom = prompt {
            do { _ = try await client.close() }
            catch { report(error) }
            return
        }
        if prompt == .waitOtherDevice {
            do { _ = try await client.logOut() }
            catch { report(error) }
            return
        }
        // TDLib 允许从验证码、邮箱和密码步骤直接重新提交手机号。close 会保留原步骤。
        step = .phone
        prompt = .phone
    }

    func submit(_ value: String) async {
        guard !submitting, let client else { return }
        submitting = true
        defer { submitting = false }
        do {
            switch step {
            case .phone: _ = try await client.setAuthenticationPhoneNumber(phoneNumber: value, settings: nil)
            case .code: _ = try await client.checkAuthenticationCode(code: value)
            case .password: _ = try await client.checkAuthenticationPassword(password: value)
            case .email: _ = try await client.setAuthenticationEmailAddress(emailAddress: value)
            case .emailCode:
                _ = try await client.checkAuthenticationEmailCode(code: .emailAddressAuthenticationCode(.init(code: value)))
            default: break
            }
        } catch {
            if self.client === client, step != .connecting { report(error) }
        }
    }

    private func resetLibrary() throws {
        cancelSync()
        syncErrors.removeAll()
        artwork.clear()
        artwork.client = client
        try commit([])
        try savePreferences(StickerPreferences())
        let defaults = StickerLibrary.sharedDefaults
        defaults?.removeObject(forKey: StickerLibrary.trialShareKey)
        defaults?.set(true, forKey: StickerLibrary.resetHistoryKey)
    }

    func clearSyncedStickers() {
        do { try resetLibrary() }
        catch { report(error) }
    }

    // 既处理本机退出，也处理用户从其他设备终止此会话。
    private func clearAccount() throws {
        sets = []
        currentUser = nil
        avatar = nil
        avatarFileID = nil
        try resetLibrary()
        UserDefaults.standard.removeObject(forKey: Self.knownSetsKey)
        autoAddNewPacks = false
    }

    private func showPhoneLogin() {
        do {
            // 如果上次退出时进程被终止，先清理遗留的账号数据。
            if !packs.isEmpty || preferences != StickerPreferences() ||
                UserDefaults.standard.object(forKey: Self.knownSetsKey) != nil {
                try clearAccount()
            } else {
                // 清单已清空后，进程仍可能在删除图片之前被终止。
                pruneIfIdle()
            }
            step = .phone
            prompt = .phone
        } catch {
            step = .storageError
            prompt = .custom(error.localizedDescription)
        }
    }

    func logOut() async {
        guard step == .ready, let client, !submitting else { return }
        submitting = true
        defer { submitting = false }
        do { _ = try await client.logOut() }
        catch { if self.client === client && step == .ready { report(error) } }
    }

    private func pruneIfIdle() {
        guard syncTask == nil, needsPruning else { return }
        pruneTask?.cancel()
        pruneTask = Task { [packs] in
            do {
                try await StickerLibrary().prune(keeping: packs)
                try Task.checkCancellation()
                needsPruning = false
                storageRevision += 1
            } catch is CancellationError {
                return
            } catch {
                if !Task.isCancelled { report(error) }
            }
        }
    }

    func refresh() async {
        guard !refreshing, step == .ready, let client else { return }
        let revision = libraryRevision
        refreshing = true
        pendingSetIDs = nil
        defer { if self.client === client { refreshing = false } }
        readPreferences()
        syncFavorites()
        if currentUser == nil { Task { await refreshUser() } }
        do {
            let current = try await client.getInstalledStickerSets(stickerType: .stickerTypeRegular).sets
            guard step == .ready, self.client === client, revision == libraryRevision else { return }
            if let pendingSetIDs, pendingSetIDs != current.map(\.id) {
                // 刷新期间 Telegram 又推送了增删或排序变动，不要提交旧列表。
                Task { await self.refresh() }
                return
            }
            let previous = UserDefaults.standard.stringArray(forKey: Self.knownSetsKey)
            let currentKeys = current.map(\.key)
            sets = current
            if currentKeys != previous {
                if !packs.isEmpty { try commit(packs) }
                UserDefaults.standard.set(currentKeys, forKey: Self.knownSetsKey)
            }
            var enabled = Set(packs.filter(\.enabled).map(\.id))
            if autoAddNewPacks, let previous {
                enabled.formUnion(Set(currentKeys).subtracting(previous))
            }
            enqueue(current.filter { enabled.contains($0.key) }.map(Job.pack))
        } catch {
            if self.client === client, step == .ready, revision == libraryRevision { report(error) }
        }
    }

    func isEnabled(_ key: String) -> Bool {
        pending.contains(key) || packs.contains { $0.id == key && $0.enabled }
    }

    func setEnabled(_ enabled: Bool, key: String) {
        if !enabled { cancel(key) }
        if let i = packs.firstIndex(where: { $0.id == key }), packs[i].enabled != enabled {
            var next = packs
            next[i].hidden = !enabled
            do { try commit(next) }
            catch { report(error); return }
        }
        if enabled, let info = sets.first(where: { $0.key == key }) { enqueue([.pack(info)]) }
    }

    func enableAll() {
        var next = packs
        let currentIDs = Set(sets.map(\.key))
        for i in next.indices where currentIDs.contains(next[i].id) && !next[i].enabled {
            next[i].hidden = false
        }
        do {
            if next != packs { try commit(next) }
            enqueue(sets.map(Job.pack))
        } catch { report(error) }
    }

    func syncFavorites() {
        guard step == .ready else { return }
        enqueue([.favorites])
    }

    // 多个开关可连续操作，逐包转码以限制内存。关闭某一包只取消它自己的任务。
    private func enqueue(_ selected: [Job]) {
        for job in selected where pending.insert(job.key).inserted {
            syncErrors[job.key] = nil
            queue.append(job)
        }
        runNext()
    }

    private func runNext() {
        guard syncTask == nil else { return }
        guard !queue.isEmpty else { pruneIfIdle(); return }
        pruneTask?.cancel()
        let job = queue.removeFirst()
        activeKey = job.key
        syncTask = Task {
            do { try await sync(job) }
            catch {
                if !Task.isCancelled { syncErrors[job.key] = Self.description(error) }
            }
            guard !Task.isCancelled else { return }
            if !queue.contains(where: { $0.key == job.key }) { pending.remove(job.key) }
            progress = nil
            activeKey = nil
            syncTask = nil
            runNext()
        }
    }

    private func cancel(_ key: String) {
        queue.removeAll { $0.key == key }
        pending.remove(key)
        syncErrors[key] = nil
        if activeKey == key {
            cancelActive()
            runNext()
        }
    }

    func stop() {
        cancelSync()
        pruneIfIdle()
    }

    private func cancelSync() {
        libraryRevision += 1
        queue.removeAll()
        pending.removeAll()
        cancelActive()
    }

    private func cancelActive() {
        progress = nil
        syncTask?.cancel()
        syncTask = nil
        activeKey = nil
        pendingFavoriteIDs = nil
    }

    func stickers(for id: String) async throws -> [Sticker] {
        guard let set = sets.first(where: { $0.key == id }), let client else { return [] }
        return try await client.getStickerSet(setId: set.id).stickers
    }

    func readPreferences() {
        do { try reloadPreferences() }
        catch { report(error) }
    }

    private func reloadPreferences() throws {
        let value = try StickerPreferences.load(in: StickerLibrary().folder)
        if value != preferences {
            preferences = value
            needsPruning = true
            pruneIfIdle()
        }
    }

    private func savePreferences(_ value: StickerPreferences) throws {
        try value.save(in: StickerLibrary().folder)
        preferences = value
        needsPruning = true
        pruneIfIdle()
    }

    func restoreImported() throws {
        var value = try StickerPreferences.load(in: StickerLibrary().folder)
        value.hidden.removeAll()
        try savePreferences(value)
    }

    func restoreSticker(_ id: String?) throws {
        var next = try StickerPreferences.load(in: StickerLibrary().folder)
        if let id { next.restore(id) }
        else { next.restoreAll() }
        try savePreferences(next)
    }

    func updateSticker(_ source: ArtworkSource, action: StickerAction) async throws {
        let store = try StickerLibrary()
        let item: StickerItem
        switch source {
        case .local(let local): item = local
        case .remote(let sticker, _):
            if let saved = cachedItems[sticker.key], FileManager.default.fileExists(atPath: saved.url(in: store.folder).path) {
                item = saved
            } else {
                item = try await download(sticker, to: store.folder)
            }
        case .cover: return
        }
        var next = try StickerPreferences.load(in: store.folder)
        if action == .remove { next.remove(item) }
        else { next.toggle(item, telegram: imported) }
        try savePreferences(next)
    }

    private var cachedItems: [String: StickerItem] {
        if let itemIndex { return itemIndex }
        var index: [String: StickerItem] = [:]
        for pack in packs {
            for item in pack.stickers { index[item.id] = item }
        }
        for item in preferences.removedItems { index[item.id] = item }
        for item in preferences.added { index[item.id] = item }
        itemIndex = index
        return index
    }

    func payload(for source: ArtworkSource) async throws -> StickerPayload {
        let store = try StickerLibrary()
        switch source {
        case .local(let item): return try StickerPayload(item, in: store.folder)
        case .remote(let sticker, _):
            if let cached = cachedItems[sticker.key] { return try StickerPayload(cached, in: store.folder) }
            let output = try await convert(sticker)
            return StickerPayload(data: output.data, animated: output.ext == "gif")
        case .cover: throw ConversionError.decode
        }
    }

    func dragProvider(for source: ArtworkSource) -> NSItemProvider {
        let type: UTType
        switch source {
        case .local(let item): type = item.isAnimated ? .gif : .png
        case .remote(let sticker, _):
            switch sticker.format {
            case .stickerFormatWebp: type = .png
            case .stickerFormatTgs: type = .gif
            // WebM 解码后才能区分静态图与动图。
            case .stickerFormatWebm: type = .image
            }
        case .cover: return NSItemProvider()
        }
        let provider = NSItemProvider()
        provider.registerDataRepresentation(for: type, visibility: .all) { complete in
            Task { @MainActor in
                do { complete(try await self.payload(for: source).data, nil) }
                catch { complete(nil, error) }
            }
            return nil
        }
        return provider
    }

    private func convert(_ sticker: Sticker) async throws -> StickerConverter.Output {
        guard let client, step == .ready else { throw CancellationError() }
        let revision = libraryRevision
        let result = try await client.downloadFile(
            fileId: sticker.sticker.id, limit: 0, offset: 0, priority: 24, synchronous: true)
        try Task.checkCancellation()
        guard step == .ready, self.client === client, revision == libraryRevision else { throw CancellationError() }
        guard result.local.isDownloadingCompleted else { throw ConversionError.download }
        let output = try await StickerConverter.convert(path: result.local.path, format: sticker.format)
        try Task.checkCancellation()
        guard step == .ready, self.client === client, revision == libraryRevision else { throw CancellationError() }
        return output
    }

    private func download(_ sticker: Sticker, to folder: URL) async throws -> StickerItem {
        let output = try await convert(sticker)
        try Task.checkCancellation()
        pruneTask?.cancel()
        needsPruning = true
        let name = UUID().uuidString + "." + output.ext
        try output.data.write(to: folder.appendingPathComponent(name), options: .atomic)
        return StickerItem(id: sticker.key, emoji: sticker.emoji, file: name)
    }

    private func sync(_ job: Job) async throws {
        try Task.checkCancellation()
        guard step == .ready, let client else { throw CancellationError() }
        let title: String
        let stickers: [Sticker]
        switch job {
        case .favorites:
            title = L10n.string("packs.favorites")
            pendingFavoriteIDs = nil
            stickers = try await client.getFavoriteStickers().stickers
        case .pack(let info):
            let set = try await client.getStickerSet(setId: info.id)
            title = set.title
            stickers = set.stickers
        }
        try Task.checkCancellation()
        let store = try StickerLibrary()
        let saved = cachedItems
        var items: [StickerItem] = []
        for sticker in stickers {
            try Task.checkCancellation()
            if let cached = saved[sticker.key], FileManager.default.fileExists(atPath: cached.url(in: store.folder).path) {
                items.append(cached)
            } else {
                progress = Progress(pack: job.key, current: items.count, total: stickers.count)
                items.append(try await download(sticker, to: store.folder))
            }
            if progress != nil { progress?.current = items.count }
        }
        try Task.checkCancellation()
        if case .favorites = job {
            // 转码期间 Telegram 又发来一份新列表时，先重新读取，防止发布旧结果。
            if let pendingFavoriteIDs, pendingFavoriteIDs != stickers.map({ $0.sticker.id }) {
                queue.insert(.favorites, at: 0)
                return
            }
            try reloadPreferences()
            var next = preferences
            next.hidden.formIntersection(items.map(\.id))
            if next != preferences { try savePreferences(next) }
        }
        let updated = StickerPack(id: job.key, title: title, stickers: items)
        var next = packs
        if let index = next.firstIndex(where: { $0.id == updated.id }) {
            if items.isEmpty { next.remove(at: index) }
            else { next[index] = updated }
        } else if !items.isEmpty { next.append(updated) }
        try commit(next)
    }

    func remove(_ id: String) {
        cancel(id)
        do {
            try commit(packs.filter { $0.id != id })
            pruneIfIdle()
        } catch { report(error) }
    }

    private func commit(_ next: [StickerPack]) throws {
        let byID = Dictionary(uniqueKeysWithValues: next.map { ($0.id, $0) })
        let installed = Set(sets.map(\.key))
        let sorted = sets.compactMap { byID[$0.key] } + next.filter { !installed.contains($0.id) }
        guard packs != sorted else { return }
        try StickerLibrary().save(sorted)
        packs = sorted
        needsPruning = true
    }

    private func report(_ error: Swift.Error) { failure = Self.description(error) }

    private static func description(_ error: Swift.Error) -> String {
        guard let error = error as? TDLibKit.Error else { return error.localizedDescription }
        if error.message.hasPrefix("FLOOD_WAIT_"),
           let seconds = Int(error.message.dropFirst("FLOOD_WAIT_".count)) {
            return L10n.format("error.floodWait", seconds)
        }
        switch error.message {
        case "PHONE_NUMBER_INVALID": return L10n.string("error.phoneInvalid")
        case "PHONE_CODE_INVALID": return L10n.string("error.codeInvalid")
        case "PHONE_CODE_EXPIRED": return L10n.string("error.codeExpired")
        case "PASSWORD_HASH_INVALID": return L10n.string("error.passwordInvalid")
        case "API_ID_INVALID": return L10n.string("error.apiIdInvalid")
        default: return error.message
        }
    }
}

extension StickerSetInfo {
    var key: String { String(id.rawValue) }
}

extension Sticker {
    var key: String {
        sticker.remote.uniqueId.isEmpty ? "id-\(id.rawValue)" : sticker.remote.uniqueId
    }
}
