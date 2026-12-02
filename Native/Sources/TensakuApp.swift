import SwiftUI
import PDFKit

@main
struct TensakuApp: App {
    #if os(macOS)
    @StateObject private var updates = AppUpdates()
    #endif
    var body: some Scene {
        DocumentGroup(viewing: ReviewDocument.self) { configuration in
            ReviewSession(source:configuration.document, sourceURL:configuration.fileURL)
        }
        #if os(macOS)
        .defaultSize(width: 1280, height: 850)
        .commands { ReviewSaveCommands(); AppUpdateCommands(updates: updates) }
        #endif
    }
}

struct ReviewSaveKey: FocusedValueKey { typealias Value = () -> Void }
extension FocusedValues {
    var saveReview: (() -> Void)? {
        get { self[ReviewSaveKey.self] }
        set { self[ReviewSaveKey.self] = newValue }
    }
}
#if os(macOS)
struct ReviewSaveCommands: Commands {
    @FocusedValue(\.saveReview) private var save
    var body: some Commands {
        CommandGroup(replacing:.saveItem) {
            Button("添削済PDFを保存…") { save?() }
                .keyboardShortcut("s").disabled(save == nil)
        }
    }
}
#endif

private struct ReviewSession: View {
    @StateObject private var working: ReviewDocument
    let sourceURL:URL?
    init(source:ReviewDocument,sourceURL:URL?) {
        self.sourceURL=sourceURL
        // Keep edits separate from the file managed by DocumentGroup/autosave.
        let copy=PDFDocument(data:source.pdf.dataRepresentation()!)!
        _working=StateObject(wrappedValue:ReviewDocument(pdf:copy))
    }
    var body:some View { WorkspaceView(document:working,sourceURL:sourceURL) }
}
