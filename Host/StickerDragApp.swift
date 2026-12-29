import SwiftUI

@main
struct StickerDragApp: App {
    @StateObject private var telegram = Telegram()
    @StateObject private var languageStore = LanguageStore()
    @StateObject private var keyboardStatus = KeyboardStatusMonitor()
    @Environment(\.scenePhase) private var phase
    @State private var selectedTab = 0
    @State private var showKeyboardOnboarding = false
    @AppStorage("didShowKeyboardOnboarding") private var didShowKeyboardOnboarding = false

    var body: some Scene {
        WindowGroup {
            let _ = languageStore.language
            Group {
                if telegram.step == .ready {
                    TabView(selection: $selectedTab) {
                        NavigationStack {
                            PacksView(telegram: telegram, keyboardStatus: keyboardStatus)
                        }
                        .tabItem {
                            Label(L10n.string("tab.stickers"), systemImage: "square.grid.2x2")
                        }
                        .tag(0)

                        NavigationStack {
                            SettingsView(telegram: telegram, keyboardStatus: keyboardStatus)
                        }
                        .tabItem {
                            Label(L10n.string("tab.settings"), systemImage: "gearshape")
                        }
                        .tag(1)
                    }
                } else {
                    NavigationStack {
                        SignInView(telegram: telegram)
                    }
                }
            }
            .environmentObject(languageStore)
            .environment(\.locale, languageStore.language.locale)
            .alert(L10n.string("common.error.title"), isPresented: Binding(
                get: { telegram.failure != nil },
                set: { if !$0 { telegram.failure = nil } }
            )) {
                Button(L10n.string("common.ok"), role: .cancel) {}
            } message: {
                Text(telegram.failure ?? "")
            }
            .sheet(isPresented: $showKeyboardOnboarding) {
                NavigationStack {
                    KeyboardGuideView(status: keyboardStatus, isSheet: true)
                }
                .environmentObject(languageStore)
                .environment(\.locale, languageStore.language.locale)
            }
            .onChange(of: telegram.step) { next in
                guard next == .ready else {
                    selectedTab = 0
                    showKeyboardOnboarding = false
                    return
                }
                keyboardStatus.refresh()
                if !keyboardStatus.isReady && !didShowKeyboardOnboarding {
                    didShowKeyboardOnboarding = true
                    showKeyboardOnboarding = true
                }
            }
            .onChange(of: phase) { state in
                guard state == .active else { return }
                keyboardStatus.refresh()
                if telegram.step == .ready {
                    Task { await telegram.refresh() }
                }
            }
        }
    }
}
