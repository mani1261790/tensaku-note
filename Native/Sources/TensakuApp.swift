import SwiftUI
import PDFKit

@main
struct TensakuApp: App {
    #if os(macOS)
    @StateObject private var updates = AppUpdates()
    #endif
    var body: some Scene {
        #if IPAD_UI_FIXTURE && targetEnvironment(simulator)
        WindowGroup { PadFixture() }
        #else
        DocumentGroup(viewing: ReviewDocument.self) { configuration in
            ReviewSession(source:configuration.document, sourceURL:configuration.fileURL)
        }
        #if os(macOS)
        .defaultSize(width: 1280, height: 850)
        .commands { ReviewSaveCommands(); AppUpdateCommands(updates: updates) }
        #endif
        #endif
    }
}

#if IPAD_UI_FIXTURE && targetEnvironment(simulator)
// The simulator test launches directly into the editor without access to Files.
private struct PadFixture: View {
    @StateObject private var document = ReviewDocument(pdf:makePage())
    var body: some View { NavigationStack { WorkspaceView(document:document).navigationTitle("参加者の推移") } }

    static func makePage() -> PDFDocument {
        let data=UIGraphicsPDFRenderer(bounds:CGRect(x:0,y:0,width:595,height:842)).pdfData { renderer in
            renderer.beginPage()
            ("地域イベントの参加者数" as NSString).draw(at:CGPoint(x:55,y:64),withAttributes:[.font:UIFont.boldSystemFont(ofSize:23),.foregroundColor:UIColor.black])
            UIColor.systemTeal.setFill()
            for (i,h) in [90,154,128,210,254].enumerated() {
                renderer.cgContext.fill(CGRect(x:62+100*i,y:422-h,width:60,height:h))
            }
        }
        return PDFDocument(data:data)!
    }
}
#endif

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
