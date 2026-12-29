import SwiftUI
import struct TDLibKit.Sticker
import struct TDLibKit.StickerSetInfo

private struct PackEntry: Identifiable {
    let id: String
    let title: String
    let count: Int
    let cover: ArtworkSource?
    let remote: Bool
    var isFavorites: Bool { id == StickerPack.favoritesID }

    init(favorites: [StickerItem]) {
        id = StickerPack.favoritesID
        title = L10n.string("packs.favorites")
        count = favorites.count
        cover = nil
        remote = false
    }

    init(info: StickerSetInfo, local: StickerPack?) {
        id = info.key
        title = info.title
        count = local?.stickers.count ?? info.size
        cover = local == nil ? .cover(info) : local?.stickers.first.map(ArtworkSource.local)
        remote = true
    }

    init(local: StickerPack) {
        id = local.id
        title = local.title
        count = local.stickers.count
        cover = local.stickers.first.map(ArtworkSource.local)
        remote = false
    }
}

struct PacksView: View {
    @ObservedObject var telegram: Telegram
    @ObservedObject var keyboardStatus: KeyboardStatusMonitor
    @EnvironmentObject private var languageStore: LanguageStore
    @State private var keyboardOnly = false
    @State private var query = ""
    @State private var selected: PackEntry?
    @State private var confirmAll = false
    @State private var removing: PackEntry?
    @State private var managing = false
    @State private var bannerDismissed = false

    private var entries: [PackEntry] {
        let packs = telegram.preferences.visiblePacks(telegram.packs)
        let local = Dictionary(uniqueKeysWithValues: packs.map { ($0.id, $0) })
        let keys = Set(telegram.sets.map(\.key))
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var rows = telegram.sets.map { PackEntry(info: $0, local: local[$0.key]) }
        rows += packs.filter { !keys.contains($0.id) }.map(PackEntry.init(local:))
        let favorites = telegram.favorites
        if !keyboardOnly || !favorites.isEmpty {
            rows.insert(PackEntry(favorites: favorites), at: 0)
        }
        return rows.filter {
            (!keyboardOnly || $0.isFavorites || ($0.count > 0 && telegram.isEnabled($0.id))) &&
            (needle.isEmpty || $0.title.localizedCaseInsensitiveContains(needle))
        }
    }

    var body: some View {
        let _ = languageStore.language
        let rows = entries
        List {
            if !keyboardStatus.isReady && !bannerDismissed {
                Section {
                    NavigationLink {
                        KeyboardGuideView(status: keyboardStatus)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "keyboard.badge.ellipsis")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 36, height: 36)
                                .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(L10n.string("packs.banner.title"))
                                    .font(.subheadline.weight(.semibold))
                                Text(L10n.string(keyboardStatus.isAdded ? "packs.banner.subtitle.access" : "packs.banner.subtitle.add"))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .swipeActions(edge: .trailing) {
                        Button(L10n.string("packs.banner.dismiss")) { bannerDismissed = true }
                            .tint(.gray)
                    }
                }
            }

            Section {
                if rows.isEmpty {
                    VStack(spacing: 14) {
                        if telegram.refreshing {
                            ProgressView(L10n.string("packs.loading"))
                        } else {
                            Image(systemName: query.isEmpty ? "square.stack.3d.up" : "magnifyingglass")
                                .font(.system(size: 32, weight: .medium)).foregroundStyle(.secondary)
                            Text(L10n.string(!query.isEmpty ? "packs.empty.search" : keyboardOnly ? "packs.empty.enabled" : "packs.empty.all"))
                                .font(.headline)
                            if !query.isEmpty {
                                Button(L10n.string("packs.action.clearSearch")) { query = "" }
                            } else if keyboardOnly {
                                Button(L10n.string("packs.action.browseAll")) { keyboardOnly = false }
                            } else {
                                Button(L10n.string("packs.action.reload")) { Task { await telegram.refresh() } }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 52)
                    .listRowBackground(Color.clear)
                } else {
                    ForEach(rows) { entry in
                        PackRow(entry: entry, telegram: telegram) { selected = entry }
                            .listRowInsets(EdgeInsets(top: 10, leading: 14, bottom: 10, trailing: 16))
                            .alignmentGuide(.listRowSeparatorLeading) { _ in 66 }
                            .swipeActions(allowsFullSwipe: false) {
                                if !entry.isFavorites && telegram.packs.contains(where: { $0.id == entry.id }) {
                                    Button(role: .destructive) { removing = entry } label: {
                                        Label(L10n.string("packs.swipe.removeCache"), systemImage: "trash")
                                    }
                                }
                            }
                    }
                }
            } header: {
                Picker(L10n.string("packs.filter.label"), selection: $keyboardOnly) {
                    Text(L10n.string("packs.filter.all")).tag(false)
                    Text(L10n.string("packs.filter.enabled")).tag(true)
                }
                .pickerStyle(.segmented)
                .textCase(nil)
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 16, trailing: 0))
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(L10n.string("tab.stickers"))
        .navigationBarTitleDisplayMode(.large)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .automatic), prompt: L10n.string("packs.search"))
        .refreshable { await telegram.refresh() }
        .onAppear {
            telegram.readPreferences()
            keyboardStatus.refresh()
        }
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                NavigationLink {
                    KeyboardGuideView(status: keyboardStatus)
                } label: {
                    Image(systemName: "keyboard").accessibilityLabel(L10n.string("packs.menu.useKeyboard"))
                }
            }
            ToolbarItem(placement: .navigationBarTrailing) {
                Menu {
                    Button { managing = true } label: {
                        Label(L10n.string("packs.menu.manage"), systemImage: "square.grid.2x2")
                    }
                    Button { confirmAll = true } label: {
                        Label(L10n.string("packs.menu.enableAll"), systemImage: "checkmark.circle")
                    }.disabled(telegram.sets.isEmpty)
                    if !telegram.pending.isEmpty {
                        Button { telegram.stop() } label: {
                            Label(L10n.string("packs.menu.stopSync"), systemImage: "stop.circle")
                        }
                    }
                    Button { Task { await telegram.refresh() } } label: {
                        Label(L10n.string("packs.menu.refresh"), systemImage: "arrow.clockwise")
                    }
                } label: {
                    Image(systemName: "ellipsis").accessibilityLabel(L10n.string("packs.menu.more"))
                }
            }
        }
        .navigationDestination(isPresented: $managing) {
            StickerManagement(telegram: telegram)
        }
        .sheet(item: $selected) { pack in
            PackSheet(entry: pack, telegram: telegram)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .confirmationDialog(L10n.string("packs.confirm.enableAll.title"), isPresented: $confirmAll, titleVisibility: .visible) {
            Button(L10n.string("packs.confirm.enableAll.button")) { telegram.enableAll() }
        }
        .confirmationDialog(L10n.string("packs.confirm.removeCache.title"),
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            titleVisibility: .visible, presenting: removing) { pack in
                Button(L10n.string("packs.confirm.removeCache.button"), role: .destructive) { telegram.remove(pack.id) }
        }
    }
}

private struct PackRow: View {
    let entry: PackEntry
    @ObservedObject var telegram: Telegram
    let preview: () -> Void

    var body: some View {
        let enabled = telegram.isEnabled(entry.id)
        HStack(spacing: 12) {
            HStack(spacing: 13) {
                if entry.isFavorites {
                    Image(systemName: "bookmark.fill")
                        .font(.system(size: 23, weight: .medium))
                        .foregroundStyle(.white)
                        .frame(width: 54, height: 54)
                        .background(Color.accentColor.gradient, in: RoundedRectangle(cornerRadius: 13))
                } else if let cover = entry.cover {
                    StickerArt(source: cover, loader: telegram.artwork, side: 156)
                        .frame(width: 54, height: 54)
                } else {
                    Image(systemName: "square.stack").foregroundStyle(.secondary)
                        .frame(width: 54, height: 54)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(entry.title)
                        .font(.system(.body, weight: .medium))
                        .lineLimit(1)
                        .foregroundStyle(.primary)
                    status
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if entry.isFavorites {
                    HStack(spacing: 4) {
                        ForEach(telegram.favorites.prefix(3)) { item in
                            StickerArt(source: .local(item), loader: telegram.artwork, side: 104)
                                .frame(width: 34, height: 34)
                        }
                        Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(.tertiary)
                            .padding(.leading, 4)
                    }
                }
            }
            .contentShape(Rectangle())
            .onTapGesture(perform: preview)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint(L10n.string("packs.a11y.preview"))
            .accessibilityAction { preview() }
            if !entry.isFavorites {
                Toggle(entry.title, isOn: Binding(
                    get: { enabled },
                    set: { telegram.setEnabled($0, key: entry.id) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .tint(.accentColor)
                .fixedSize()
            }
        }
    }

    @ViewBuilder private var status: some View {
        if let p = telegram.progress, p.pack == entry.id {
            HStack(spacing: 8) {
                ProgressView(value: Double(p.current), total: Double(max(1, p.total)))
                    .frame(maxWidth: 100)
                Text("\(p.current) / \(p.total)").font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
            }
        } else if telegram.syncErrors[entry.id] != nil {
            Text(L10n.string("packs.status.syncFailed")).font(.subheadline).foregroundStyle(.red)
        } else if entry.isFavorites {
            Text(L10n.format("packs.status.count", entry.count)).font(.subheadline).foregroundStyle(.secondary)
        } else if telegram.pending.contains(entry.id) && !telegram.packs.contains(where: { $0.id == entry.id }) {
            Text(L10n.string("packs.status.waiting")).font(.subheadline).foregroundStyle(Color.accentColor)
        } else {
            Text(L10n.format(entry.remote ? "packs.status.count" : "packs.status.countLocal", entry.count))
                .font(.subheadline).foregroundStyle(.secondary)
        }
    }
}

private struct PackSheet: View {
    let entry: PackEntry
    @ObservedObject var telegram: Telegram
    @Environment(\.dismiss) private var dismiss
    @State private var remote: [Sticker] = []
    @State private var loadError: String?
    @State private var sharing: StickerShare?
    @State private var working = false
    @State private var actionError: String?
    @State private var notice: String?

    private var local: StickerPack? {
        if entry.isFavorites { return StickerPack(id: entry.id, title: entry.title, stickers: telegram.favorites) }
        return telegram.packs.first { $0.id == entry.id }
    }

    private var visibleItems: [ArtworkSource] {
        let removed = telegram.preferences.removedIDs
        if let local {
            return local.stickers.filter { !removed.contains($0.id) }.map(ArtworkSource.local)
        }
        return remote.filter { !removed.contains($0.key) }.map { .remote($0, fullSize: false) }
    }

    var body: some View {
        let items = visibleItems
        let favoriteIDs = Set(telegram.favorites.map(\.id))
        ZStack {
            VStack(spacing: 0) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(entry.title).font(.headline).lineLimit(2)
                        Text(L10n.format("packs.status.count", local == nil && remote.isEmpty ? entry.count : items.count))
                            .foregroundStyle(.secondary).font(.subheadline)
                    }
                    Spacer(minLength: 12)
                    Button { dismiss() } label: {
                        Image(systemName: "xmark").font(.system(size: 14, weight: .bold))
                            .frame(width: 32, height: 32)
                            .foregroundStyle(.secondary)
                            .background(Color(uiColor: .tertiarySystemFill), in: Circle())
                    }.buttonStyle(.plain).accessibilityLabel(L10n.string("common.close"))
                }.padding(.horizontal, 20).padding(.top, 22).padding(.bottom, 14)
                Divider()
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 16), count: 5), spacing: 8) {
                        ForEach(items) { item in
                            tile(item, saved: item.stickerKey.map(favoriteIDs.contains) ?? false)
                        }
                    }
                    .padding(.horizontal, 10).padding(.vertical, 14)
                }
                .overlay {
                    if entry.isFavorites && items.isEmpty {
                        if telegram.pending.contains(entry.id) {
                            ProgressView(L10n.string("packs.sheet.syncingFavorites"))
                        } else {
                            VStack(spacing: 12) {
                                Image(systemName: "bookmark").font(.largeTitle)
                                Text(L10n.string("packs.sheet.emptyFavorites"))
                            }.foregroundStyle(.secondary)
                        }
                    } else if local == nil, let loadError {
                        VStack(spacing: 12) {
                            Text(loadError)
                            Button(L10n.string("common.retry")) { Task { await load() } }
                        }
                    } else if local == nil && remote.isEmpty {
                        ProgressView()
                    } else if items.isEmpty {
                        Text(L10n.string("packs.sheet.allRemoved"))
                            .foregroundStyle(.secondary).padding()
                    }
                }
                .overlay(alignment: .bottom) {
                    if let notice {
                        Label(notice, systemImage: "checkmark")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 15).padding(.vertical, 10)
                            .stickerGlass()
                            .padding(14)
                            .allowsHitTesting(false)
                            .transition(.opacity)
                            .task(id: notice) {
                                UIAccessibility.post(notification: .announcement, argument: notice)
                                do { try await Task.sleep(for: .seconds(1.8)) } catch { return }
                                self.notice = nil
                            }
                    }
                }
                .animation(.easeOut(duration: 0.18), value: notice)
                .task { await load() }
                Divider()
                if let error = telegram.syncErrors[entry.id] {
                    Text(error).font(.subheadline).foregroundStyle(.red).padding(.top, 8)
                }
                if entry.isFavorites {
                    HStack {
                        if !telegram.preferences.hidden.isEmpty {
                            Button(L10n.string("packs.sheet.restoreHiddenFavorites")) {
                                do { try telegram.restoreImported() }
                                catch { actionError = error.localizedDescription }
                            }
                            Spacer()
                        }
                        if telegram.pending.contains(entry.id) {
                            ProgressView(L10n.string("packs.sheet.syncingFavorites"))
                        } else {
                            Button {
                                telegram.syncFavorites()
                            } label: {
                                Label(L10n.string("packs.sheet.syncFromTelegram"), systemImage: "arrow.down.circle")
                            }
                        }
                    }
                    .padding(18)
                } else {
                    Button {
                        if telegram.syncErrors[entry.id] != nil {
                            telegram.setEnabled(true, key: entry.id)
                        } else {
                            telegram.setEnabled(!telegram.isEnabled(entry.id), key: entry.id)
                        }
                        dismiss()
                    } label: {
                        Text(action)
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 50)
                            .foregroundStyle(isRemoving ? Color.accentColor : Color.white)
                            .background(isRemoving ? Color.accentColor.opacity(0.12) : Color(red: 0, green: 0.44, blue: 0.84),
                                        in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                    }
                    .padding(.horizontal, 16).padding(.vertical, 12)
                }
            }
            .background(Color(uiColor: .systemBackground))
            if working {
                ProgressView().padding(14).stickerGlass()
            }
        }
        .sheet(item: $sharing) { share in
            StickerShareSheet(share: share).presentationDetents([.large])
        }
        .alert(L10n.string("common.error.title"), isPresented: Binding(
            get: { actionError != nil }, set: { if !$0 { actionError = nil } }
        )) {
            Button(L10n.string("common.ok"), role: .cancel) {}
        } message: { Text(actionError ?? "") }
    }

    private var isRemoving: Bool { telegram.syncErrors[entry.id] == nil && telegram.isEnabled(entry.id) }

    private var action: String {
        if telegram.syncErrors[entry.id] != nil { return L10n.string("packs.sheet.resync") }
        if isRemoving { return L10n.string(local == nil ? "packs.sheet.cancelSync" : "packs.sheet.hideFromKeyboard") }
        return L10n.string("packs.sheet.addToKeyboard")
    }

    private func tile(_ source: ArtworkSource, saved: Bool) -> some View {
        Color.clear.aspectRatio(1, contentMode: .fit)
            .overlay { StickerArt(source: source, loader: telegram.artwork, side: 160) }
            .contentShape(Rectangle())
            .onDrag { telegram.dragProvider(for: source) }
            .contextMenu {
                ForEach(StickerAction.menu(favorite: saved), id: \.self) { action in
                    Button(role: action == .remove ? .destructive : nil) {
                        Task { await perform(action, on: source) }
                    } label: {
                        Label(action.title, systemImage: action.icon)
                    }
                }
            } preview: {
                StickerArt(source: source.menuPreview, loader: telegram.artwork, side: 208, previewSide: 160)
                    .frame(width: 86, height: 86)
            }
    }

    private func perform(_ action: StickerAction, on source: ArtworkSource) async {
        guard !working else { return }
        working = true
        notice = nil
        defer { working = false }
        do {
            switch action {
            case .favorite, .unfavorite, .remove:
                try await telegram.updateSticker(source, action: action)
            case .copy:
                try await telegram.payload(for: source).copyToClipboard()
            case .share:
                sharing = try await StickerShare(telegram.payload(for: source))
            case .save:
                try await telegram.payload(for: source).saveToPhotos()
            }
            notice = action.confirmation
        } catch { actionError = error.localizedDescription }
    }

    private func load() async {
        guard local == nil else { return }
        loadError = nil
        do { remote = try await telegram.stickers(for: entry.id) }
        catch { if !Task.isCancelled { loadError = error.localizedDescription } }
    }
}

private extension View {
    @ViewBuilder func stickerGlass() -> some View {
        if #available(iOS 26.0, *) {
            glassEffect(.regular, in: Capsule())
        } else {
            background(.regularMaterial, in: Capsule())
        }
    }
}
