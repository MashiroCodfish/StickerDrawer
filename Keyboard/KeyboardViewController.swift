import UIKit

final class KeyboardViewController: UIInputViewController {
    private let panel = StickerPanel()

    override func viewDidLoad() {
        super.viewDidLoad()
        panel.globe.addTarget(self, action: #selector(handleInputModeList(from:with:)), for: .allTouchEvents)
        panel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(panel)
        let height = view.heightAnchor.constraint(equalToConstant: StickerPanel.height)
        height.priority = UILayoutPriority(999)
        panel.share = { [weak self] item, folder in
            try await self?.showShareSheet(item, in: folder)
        }
        NSLayoutConstraint.activate([
            height,
            panel.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            panel.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            panel.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            panel.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor)
        ])
    }

    private func showShareSheet(_ item: StickerItem, in folder: URL) async throws {
        guard let window = view.window else { return }
        // 只有试用页的输入框标记了这个类型。主 App 直接从共享目录读取原图。
        if textDocumentProxy.textContentType == StickerLibrary.trialInput {
            guard let group = StickerLibrary.sharedDefaults else {
                throw StickerLibrary.LibraryError.unavailable
            }
            group.set(item.file, forKey: StickerLibrary.trialShareKey)
            return
        }

        let share = try await StickerShare(file: item.url(in: folder))
        guard view.window === window, presentedViewController == nil else { return }
        let sheet = share.shareController()
        sheet.modalPresentationStyle = .pageSheet
        sheet.sheetPresentationController?.detents = [.large()]
        // 只在键盘内省去推荐联系人，让分享面板在原有高度内显示。
        if #available(iOS 18.0, *) {
            sheet.excludedActivitySectionTypes = [.peopleSuggestions]
        }
        sheet.completionWithItemsHandler = { [weak self] _, _, _, error in
            if let error { self?.panel.showNotice(error.localizedDescription, error: true) }
        }
        present(sheet, animated: !UIAccessibility.isReduceMotionEnabled)
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        panel.globe.isHidden = !needsInputModeSwitchKey
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        guard presentedViewController == nil else { return }
        guard hasFullAccess else {
            panel.showMessage(L10n.string("keyboard.needFullAccess"))
            return
        }
        do {
            let library = try StickerLibrary()
            if let defaults = StickerLibrary.sharedDefaults, defaults.bool(forKey: StickerLibrary.resetHistoryKey) {
                for key in ["recent", "selectedPack", "starred"] { UserDefaults.standard.removeObject(forKey: key) }
                defaults.removeObject(forKey: StickerLibrary.resetHistoryKey)
                panel.releaseCachedImages()
            }
            let packs = try library.load()
            let enabled = packs.filter { $0.enabled && !$0.stickers.isEmpty }
            var preferences = try StickerPreferences.load(in: library.folder)
            KeyboardStatus.recordFullAccess()
            // 保留上一版本里已经点过星标的贴纸。
            if let keys = UserDefaults.standard.stringArray(forKey: "starred") {
                let all = packs.flatMap(\.stickers)
                let saved = Set(preferences.added.map(\.id))
                preferences.added += keys.filter { !saved.contains($0) }.compactMap { id in all.first { $0.id == id } }
                try preferences.save(in: library.folder)
                UserDefaults.standard.removeObject(forKey: "starred")
            }
            if packs.isEmpty, preferences.added.isEmpty, let bundle = Bundle.main.resourceURL {
                let example = StickerPack(id: "example", title: L10n.string("example.packTitle"), stickers: [.example])
                panel.display([example], folder: bundle)
            } else {
                panel.display(enabled, folder: library.folder, preferences: preferences)
            }
        } catch {
            panel.showMessage(error.localizedDescription)
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if presentedViewController == nil { panel.suspend() }
    }

    override func didReceiveMemoryWarning() {
        super.didReceiveMemoryWarning()
        panel.releaseCachedImages()
    }
}
