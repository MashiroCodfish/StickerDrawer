import Foundation
import Combine
import UIKit

enum KeyboardStatus {
    static let fullAccessKey = "keyboardFullAccessConfirmed"

    static func isAdded(in keyboards: [String], keyboardBundleID: String) -> Bool {
        keyboards.contains(keyboardBundleID)
    }

    static var isAdded: Bool {
        let keyboards = UserDefaults.standard.array(forKey: "AppleKeyboards") as? [String] ?? []
        return isAdded(in: keyboards, keyboardBundleID: StickerLibrary.keyboardBundleID)
    }

    static var fullAccessConfirmed: Bool {
        StickerLibrary.sharedDefaults?.bool(forKey: fullAccessKey) == true
    }

    static func recordFullAccess() {
        StickerLibrary.sharedDefaults?.set(true, forKey: fullAccessKey)
    }
}

@MainActor
final class KeyboardStatusMonitor: ObservableObject {
    @Published private(set) var isAdded = KeyboardStatus.isAdded
    @Published private(set) var fullAccessConfirmed = KeyboardStatus.fullAccessConfirmed

    var isReady: Bool { isAdded && fullAccessConfirmed }

    private var observer: NSObjectProtocol?

    init() {
        refresh()
        observer = NotificationCenter.default.addObserver(
            forName: UITextInputMode.currentInputModeDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refresh()
                // 给键盘扩展一点时间在刚切出时写入完全访问状态。
                try? await Task.sleep(for: .milliseconds(350))
                self?.refresh()
            }
        }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    func refresh() {
        let added = KeyboardStatus.isAdded
        if !added && KeyboardStatus.fullAccessConfirmed {
            StickerLibrary.sharedDefaults?.removeObject(forKey: KeyboardStatus.fullAccessKey)
        }
        let confirmed = added && KeyboardStatus.fullAccessConfirmed
        if isAdded != added { isAdded = added }
        if fullAccessConfirmed != confirmed { fullAccessConfirmed = confirmed }
    }
}
