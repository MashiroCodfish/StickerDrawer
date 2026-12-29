import SwiftUI

struct SettingsView: View {
    @ObservedObject var telegram: Telegram
    @ObservedObject var keyboardStatus: KeyboardStatusMonitor
    @EnvironmentObject private var languageStore: LanguageStore
    @State private var storageBytes: Int64 = 0
    @State private var confirmClear = false
    @State private var confirmLogout = false

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    }

    private var buildNumber: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
    }

    private var storageText: String? {
        guard storageBytes > 0 else { return nil }
        return ByteCountFormatter.string(fromByteCount: storageBytes, countStyle: .file)
    }

    var body: some View {
        let _ = languageStore.language
        List {
            Section {
                accountRow
            }

            Section {
                NavigationLink {
                    KeyboardGuideView(status: keyboardStatus)
                } label: {
                    HStack(spacing: 12) {
                        SettingsIcon(symbol: "keyboard.fill", color: .green)
                        Text(L10n.string("settings.keyboard.title"))
                        Spacer(minLength: 8)
                        Text(L10n.string(keyboardStatus.isReady ? "settings.keyboard.ready" : "settings.keyboard.incomplete"))
                            .font(.subheadline)
                            .foregroundStyle(keyboardStatus.isReady ? .green : .orange)
                    }
                }

                HStack(spacing: 12) {
                    SettingsIcon(symbol: "globe", color: .indigo)
                    Picker(L10n.string("language.title"), selection: $languageStore.language) {
                        ForEach(AppLanguage.allCases) { option in
                            Text(option.displayName(in: languageStore.language)).tag(option)
                        }
                    }
                    .id(languageStore.language.resolvedCode)
                }

                NavigationLink {
                    StickerManagement(telegram: telegram)
                } label: {
                    HStack(spacing: 12) {
                        SettingsIcon(symbol: "square.grid.2x2.fill", color: .purple)
                        Text(L10n.string("settings.management.title"))
                        if !telegram.preferences.removedItems.isEmpty {
                            Spacer(minLength: 8)
                            Text("\(telegram.preferences.removedItems.count)")
                                .font(.subheadline)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                HStack(spacing: 12) {
                    SettingsIcon(symbol: "plus.circle.fill", color: Color(red: 0.17, green: 0.67, blue: 0.93))
                    Toggle(L10n.string("settings.autoAdd.title"), isOn: $telegram.autoAddNewPacks)
                        .tint(.accentColor)
                }
            } footer: {
                Text(L10n.string("settings.autoAdd.footer"))
            }

            Section {
                NavigationLink {
                    PrivacyPolicyView()
                } label: {
                    HStack(spacing: 12) {
                        SettingsIcon(symbol: "hand.raised.fill", color: Color(uiColor: .systemGray))
                        Text(L10n.string("settings.privacy.title"))
                    }
                }

                NavigationLink {
                    AcknowledgementsView()
                } label: {
                    HStack(spacing: 12) {
                        SettingsIcon(symbol: "text.book.closed.fill", color: .orange)
                        Text(L10n.string("settings.acknowledgements.title"))
                    }
                }

                NavigationLink {
                    AboutView(version: appVersion, build: buildNumber)
                } label: {
                    HStack(spacing: 12) {
                        SettingsIcon(symbol: "info.circle.fill", color: .blue)
                        Text(L10n.string("settings.about.title"))
                    }
                }
            }

            Section {
                Button {
                    confirmClear = true
                } label: {
                    HStack(spacing: 12) {
                        SettingsIcon(symbol: "trash.fill", color: .red)
                        Text(L10n.string("settings.clearSynced.title"))
                            .foregroundStyle(Color(uiColor: .label))
                        if let storageText {
                            Spacer(minLength: 8)
                            Text(storageText)
                                .font(.subheadline)
                                .monospacedDigit()
                                .foregroundStyle(Color(uiColor: .secondaryLabel))
                        }
                    }
                }
                .tint(Color(uiColor: .label))

                Button(role: .destructive) {
                    confirmLogout = true
                } label: {
                    HStack(spacing: 12) {
                        SettingsIcon(symbol: "rectangle.portrait.and.arrow.right.fill", color: .red)
                        Text(L10n.string("settings.logout.title"))
                            .foregroundStyle(.red)
                    }
                }
            } footer: {
                Text(L10n.format("settings.versionFooter", L10n.string("app.name"), appVersion, buildNumber))
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(L10n.string("tab.settings"))
        .navigationBarTitleDisplayMode(.large)
        .onAppear {
            keyboardStatus.refresh()
            telegram.readPreferences()
        }
        .task(id: telegram.storageRevision) {
            do {
                let bytes = try await StickerLibrary().diskUsageBytes()
                try Task.checkCancellation()
                storageBytes = bytes
            } catch is CancellationError {
                return
            } catch { telegram.failure = error.localizedDescription }
        }
        .confirmationDialog(
            L10n.string("settings.clearSynced.confirmTitle"),
            isPresented: $confirmClear,
            titleVisibility: .visible
        ) {
            Button(L10n.string("settings.clearSynced.confirmButton"), role: .destructive) {
                telegram.clearSyncedStickers()
            }
        }
        .confirmationDialog(
            L10n.string("settings.logout.confirmTitle"),
            isPresented: $confirmLogout,
            titleVisibility: .visible
        ) {
            Button(L10n.string("settings.logout.confirmButton"), role: .destructive) {
                Task { await telegram.logOut() }
            }
        }
    }

    private var accountRow: some View {
        HStack(spacing: 14) {
            Group {
                if let avatar = telegram.avatar {
                    Image(uiImage: avatar)
                        .resizable()
                        .scaledToFill()
                } else {
                    ZStack {
                        LinearGradient(
                            colors: [Color(red: 0.27, green: 0.77, blue: 1), Color(red: 0, green: 0.47, blue: 0.92)],
                            startPoint: .topLeading, endPoint: .bottomTrailing
                        )
                        Image(systemName: "paperplane.fill")
                            .font(.system(size: 22, weight: .medium))
                            .foregroundStyle(.white)
                    }
                }
            }
            .frame(width: 56, height: 56)
            .clipShape(Circle())

            VStack(alignment: .leading, spacing: 4) {
                Text(telegram.displayName)
                    .font(.headline)
                    .lineLimit(1)
                if let phone = telegram.formattedPhone {
                    Text(phone)
                        .font(.subheadline)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 4)
    }
}

private struct SettingsIcon: View {
    let symbol: String
    let color: Color

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 28, height: 28)
            .background(color, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }
}

private struct PrivacyPolicyView: View {
    @EnvironmentObject private var languageStore: LanguageStore

    var body: some View {
        let _ = languageStore.language
        ScrollView {
            Text(L10n.string("settings.privacy.body"))
                .font(.body)
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle(L10n.string("settings.privacy.title"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct AcknowledgementsView: View {
    @EnvironmentObject private var languageStore: LanguageStore

    private struct Entry: Identifiable {
        let id: String
        let name: String
        let license: String
        let icon: String
        let color: Color

        var text: String {
            do {
                guard let url = Bundle.main.url(forResource: id, withExtension: "txt", subdirectory: "Licenses")
                else { throw CocoaError(.fileNoSuchFile) }
                return try String(contentsOf: url, encoding: .utf8)
            } catch { return error.localizedDescription }
        }
    }

    private let entries: [Entry] = [
        Entry(id: "StickerDrawer", name: "Sticker Drawer", license: "GPL-3.0", icon: "square.stack.3d.up", color: .indigo),
        Entry(id: "Shiiru", name: "Shiiru", license: "GPL-2.0-or-later", icon: "sparkles", color: .blue),
        Entry(id: "TDLibKit", name: "TDLibKit", license: "MIT", icon: "swift", color: .orange),
        Entry(id: "TDLibFramework", name: "TDLibFramework", license: "MIT", icon: "shippingbox", color: .gray),
        Entry(id: "TDLib", name: "TDLib", license: "BSL-1.0", icon: "paperplane.fill", color: .cyan),
        Entry(id: "SQLCipher", name: "SQLCipher", license: "BSD-3-Clause", icon: "cylinder", color: .purple),
        Entry(id: "libvpx", name: "libvpx", license: "BSD-3-Clause", icon: "film.fill", color: .green),
        Entry(id: "Lottie", name: "Lottie", license: "Apache-2.0", icon: "circle.dotted.and.circle", color: .teal),
        Entry(id: "OpenSSL", name: "OpenSSL", license: "Apache-2.0", icon: "lock.fill", color: .blue)
    ]

    var body: some View {
        let _ = languageStore.language
        List(entries) { entry in
            NavigationLink {
                LicenseTextView(title: entry.name, text: entry.text)
            } label: {
                HStack(spacing: 12) {
                    SettingsIcon(symbol: entry.icon, color: entry.color)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(entry.name).font(.body.weight(.medium))
                            Spacer()
                            Text(entry.license)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Text(L10n.string("settings.ack.\(entry.id.lowercased())"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 2)
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(L10n.string("settings.acknowledgements.title"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct LicenseTextView: View {
    let title: String
    let text: String

    var body: some View {
        ScrollView {
            Text(text)
                .font(.system(.body, design: .monospaced))
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct AboutView: View {
    let version: String
    let build: String
    @EnvironmentObject private var languageStore: LanguageStore

    var body: some View {
        let _ = languageStore.language
        List {
            Section {
                VStack(spacing: 12) {
                    Image(systemName: "note.text")
                        .font(.system(size: 38, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 78, height: 78)
                        .background(LinearGradient(
                            colors: [Color(red: 0.17, green: 0.67, blue: 0.93), Color(red: 0, green: 0.44, blue: 0.88)],
                            startPoint: .topLeading, endPoint: .bottomTrailing
                        ), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    Text(L10n.string("app.name"))
                        .font(.title2.bold())
                    Text(L10n.string("settings.about.tagline"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .listRowBackground(Color.clear)
            }

            Section {
                HStack {
                    Text(L10n.string("settings.about.version"))
                    Spacer()
                    Text("\(version) (\(build))")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                HStack {
                    Text(L10n.string("settings.about.license"))
                    Spacer()
                    Text(L10n.string("settings.about.licenseValue"))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(L10n.string("settings.about.title"))
        .navigationBarTitleDisplayMode(.inline)
    }
}
