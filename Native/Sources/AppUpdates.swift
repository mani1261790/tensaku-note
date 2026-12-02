#if os(macOS)
import SwiftUI
import Sparkle

@MainActor final class AppUpdates: ObservableObject {
    @Published private(set) var canCheck = false
    let configured: Bool
    private var controller: SPUStandardUpdaterController?

    init() {
        let feed = Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String ?? ""
        let key = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String ?? ""
        configured = URL(string: feed)?.scheme == "https" && Data(base64Encoded: key)?.count == 32
        guard configured else { return }
        let controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
        self.controller = controller
        controller.updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheck)
    }
    func check() { controller?.checkForUpdates(nil) }
    func explainAvailability() {
        let alert = NSAlert()
        alert.messageText = "この版は手動で更新します"
        alert.informativeText = "自動更新の配信先は準備中です。新しい版を受け取ったら、アプリケーション内の添削ノートを置き換えてください。PDFファイルには影響しません。"
        alert.addButton(withTitle: "閉じる")
        alert.runModal()
    }
}

struct AppUpdateCommands: Commands {
    @ObservedObject var updates: AppUpdates
    var body: some Commands {
        CommandGroup(after: .appInfo) {
            if updates.configured {
                Button("アップデートを確認…", action: updates.check).disabled(!updates.canCheck)
            } else {
                Button("アップデートについて…", action: updates.explainAvailability)
            }
        }
    }
}
#endif
