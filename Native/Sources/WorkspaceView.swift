import SwiftUI
import PDFKit
import UniformTypeIdentifiers

struct WorkspaceView: View {
    @ObservedObject var document: ReviewDocument
    var sourceURL: URL? = nil
    @StateObject private var state = WorkspaceState()
    @Environment(\.scenePhase) private var scenePhase
    @State private var importJSON=false
    @State private var pendingImport:PendingImport?
    @State private var showResume=false
    @State private var exported: ExportedFile?
    @State private var exporting = false
    @State private var preparingExport = false
    @State private var exportRevision = 0
    @State private var savedRevision = 0
    @State private var saveConfirmation: UUID?
    var count: Int { state.rendered?.pdf.pageCount ?? 0 }
    var page: PDFPage? { document.pdf.page(at: state.sourcePageIndex) }

    private var editorPresented:Binding<Bool> {
        Binding(get:{ state.editing },set:{ presented in
            guard !presented else { return }
            #if os(macOS)
            // AppKit can dismiss a transient popover on Escape before the
            // editor receives its cancel shortcut.
            if let event=NSApp.currentEvent, event.type == .keyDown, event.keyCode == 53 {
                state.endEditing()
                return
            }
            #endif
            state.commitEditing()
        })
    }

    private var canvas: some View {
        PDFCanvas(state: state)
            .overlay {
                GeometryReader { geometry in
                    if let anchor=state.selectionAnchor, state.selectedKind != .text, state.active == nil {
                        Rectangle()
                            .fill(Color.accentColor.opacity(0.08))
                            .overlay { Rectangle().strokeBorder(Color.accentColor,style:StrokeStyle(lineWidth:1.5,dash:[5,3])) }
                            .frame(width:max(8,anchor.width),height:max(8,anchor.height))
                            .position(x:anchor.midX,y:anchor.midY)
                            .allowsHitTesting(false)
                    }
                    if let anchor=state.selectionAnchor, state.selectedKind == .text, !state.selectedLines.isEmpty,
                       !state.editing, !state.draggingRegion, !state.choosingRegion,
                       let position=state.actionPosition(for:anchor,in:geometry.size) {
                        SelectionAction(state:state)
                            .position(position)
                    }
                }
            }
            #if os(iOS)
            .overlay {
                if state.choosingRegion {
                    TouchRegionLayer(state:state)
                }
            }
            #endif
            .overlay(alignment:.bottom) {
                if state.choosingRegion && !state.draggingRegion {
                    RegionHint(forceRectangle:$state.forceRectangle,cancel:state.clearSelection)
                        .padding(.bottom,16)
                }
            }
            .overlay(alignment:.bottom) {
                if let removal=state.removal, !state.editing, !state.choosingRegion {
                    HStack(spacing:16) {
                        Text(removal.annotation.isReviewStrike ? "取り消し線を削除しました" : "コメントを削除しました")
                        Button("元に戻す",action:state.undoDeletion)
                            .buttonStyle(.borderless).fontWeight(.semibold)
                            .accessibilityIdentifier("undoDeletion")
                    }
                    .padding(.horizontal,18).frame(minHeight:46)
                    .actionCapsule()
                    .padding(.bottom,16)
                }
            }
            .task(id:state.removal?.id) {
                guard let id=state.removal?.id else { return }
                do { try await Task.sleep(for:.seconds(8)) } catch { return }
                if state.removal?.id == id { state.removal=nil }
            }
            .popover(isPresented:editorPresented,
                     attachmentAnchor:.rect(.rect(state.editorAnchor))) {
                if let draft=state.draft {
                    AnnotationEditor(draft:draft,selectedText:state.selectedText,
                                     onCancel:state.endEditing,onApply:state.commitEditing,onDelete:state.deleteActive)
                        #if os(macOS)
                        .presentationBackground(.background)
                        #else
                        .presentationCompactAdaptation(draft.isStrike ? .popover : .sheet)
                        #endif
                }
            }
            #if os(macOS)
            .frame(minWidth: 800, minHeight: 500)
            #endif
    }

    private var workspace: some View {
        canvas
            .toolbar {
                if count > 1 {
                    ToolbarItemGroup(placement:.principal) {
                        pageControls.disabled(state.editing)
                    }
                }
                ToolbarItem(placement:.primaryAction) {
                    Button {
                        if state.choosingRegion { state.clearSelection() }
                        else { state.beginComment() }
                    } label: {
                        Label(state.choosingRegion ? "範囲指定をやめる" : "コメントを追加",
                              systemImage:state.choosingRegion ? "rectangle.dashed" : "plus.bubble")
                    }
                    .keyboardShortcut("m",modifiers:[.command,.shift])
                    .accessibilityIdentifier("addAnnotation")
                    .help(commentHelp)
                    .disabled(state.editing || state.draggingRegion)
                }
                ToolbarItem(placement:.primaryAction) {
                    Button(action:state.toggleMargins) {
                        Label(state.showsMargins ? "コメント余白を閉じる" : "コメント余白を表示",
                              systemImage:state.showsMargins ? "rectangle.split.3x1.fill" : "rectangle.split.3x1")
                    }
                    .help(state.showsMargins ? "余白を閉じて原稿に戻る（⌘⇧J）" : "コメントを余白に表示（⌘⇧J）")
                    .accessibilityIdentifier("toggleMargins")
                    .accessibilityValue(state.showsMargins ? "表示中" : "非表示")
                    .keyboardShortcut("j",modifiers:[.command,.shift])
                    .disabled(state.editing)
                }
                if #available(macOS 26.0,iOS 26.0,*) {
                    ToolbarSpacer(.fixed,placement:.primaryAction)
                }
                ToolbarItem(placement:.primaryAction) {
                    Button(action:savePDF) {
                        Label(saveConfirmation == nil ? "添削済PDFを保存" : "保存しました",
                              systemImage:saveConfirmation == nil ? "square.and.arrow.down" : "checkmark.circle.fill")
                    }
                        #if os(iOS)
                        .keyboardShortcut("s")
                        #endif
                        .help("コメント付きのPDFを保存（⌘S）").disabled(preparingExport || state.editing)
                }
                ToolbarItem(placement:.primaryAction) {
                    pageMenu.disabled(page == nil || state.editing)
                }
            }
            .labelStyle(.iconOnly)
            .focusedSceneValue(\.saveReview, state.editing ? nil : savePDF)
    }

    private var session: some View {
        workspace
            .onAppear {
                state.rebuild(document)
                showResume=document.restoredDraft
                if let error=document.persistenceError { state.error=error }
            }
            .onChange(of:document.persistenceError) { _,message in
                if let message { state.error=message }
            }
            .onChange(of:state.pageIndex) { _,_ in document.restoredPage=state.sourcePageIndex }
            .onChange(of:scenePhase) { _,phase in
                if phase == .background { finishSession() }
            }
            .onDisappear { finishSession() }
            #if os(macOS)
            .onReceive(NotificationCenter.default.publisher(for:NSApplication.willTerminateNotification)) { _ in finishSession() }
            #endif
            .onChange(of: document.revision) { _,_ in
                saveConfirmation=nil
                state.rebuild(document)
            }
            .onChange(of: state.editing) { _,editing in
                if !editing && (savedRevision == document.revision || (document.store != nil && document.persistenceError == nil)) { clearSourceEditFlag() }
            }
            .task(id:saveConfirmation) {
                guard let confirmation=saveConfirmation else { return }
                try? await Task.sleep(for:.seconds(2))
                if confirmation == saveConfirmation { saveConfirmation=nil }
            }
    }

    var body: some View {
        session
            .fileExporter(isPresented:$exporting,document:exported,contentType:exported?.type ?? .pdf,
                          defaultFilename:ReviewDocument.reviewFilename(for:sourceURL)) { result in
                switch result {
                case .success:
                    guard let exported, exported.type == .pdf else { return }
                    do { try document.store?.registerExport(exported.data,of:document) }
                    catch { state.error="PDFは保存しましたが、自動保存との関連付けができませんでした。\n"+error.localizedDescription }
                    savedRevision=exportRevision
                    if savedRevision == document.revision {
                        clearSourceEditFlag()
                        saveConfirmation=UUID()
                    }
                case .failure(let error):
                    state.error=error.localizedDescription
                }
            }
            .overlay(alignment:.bottom) {
                if showResume && !state.editing && state.removal == nil && !state.choosingRegion {
                    Text("この端末の添削を復元しました")
                        .padding(.horizontal,16).frame(minHeight:40).actionCapsule()
                        .padding(.bottom,16).allowsHitTesting(false)
                }
            }
            .task(id:showResume) {
                guard showResume else { return }
                try? await Task.sleep(for:.seconds(2))
                showResume=false
            }
            .fileImporter(isPresented:$importJSON,allowedContentTypes:[.json]) { result in
                do {
                    let url=try result.get()
                    let scoped=url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    let data=try ReviewData.read(Data(contentsOf:url))
                    let current=try document.validate(data)
                    let added=data.annotations.filter { current[$0.id] == nil }.count
                    pendingImport=PendingImport(data:data,revision:document.revision,added:added)
                } catch { state.error=error.localizedDescription }
            }
            .alert("添削データを読み込みますか？", isPresented:importPresented,
                   presenting:pendingImport) { plan in
                Button("読み込む") { applyImport(plan) }
                Button("キャンセル",role:.cancel) {}
            } message: { plan in
                Text(plan.summary)
            }
            .alert("処理できませんでした",isPresented:errorPresented) {
                Button("閉じる") { state.error=nil }
            } message: { Text(state.error ?? "") }
    }

    private var importPresented: Binding<Bool> {
        Binding(get: { pendingImport != nil }, set: { shown in
            if !shown { pendingImport=nil }
        })
    }

    private var errorPresented: Binding<Bool> {
        Binding(get: { state.error != nil }, set: { shown in
            if !shown { state.error=nil }
        })
    }

    private struct PendingImport {
        let data:ReviewData
        let revision:Int
        let added:Int

        var summary:String {
            let updated=data.annotations.count-added
            let deleted=data.deleteIDs?.count ?? 0
            return "追加 \(added)件、更新 \(updated)件、削除 \(deleted)件。変更はこの端末に自動保存されます。"
        }
    }

    private func applyImport(_ plan:PendingImport) {
        guard plan.revision == document.revision else {
            state.error="添削内容が変わりました。もう一度読み込んでください。"
            return
        }
        do {
            try document.apply(plan.data)
            state.endEditing()
            state.removal=nil
        } catch { state.error=error.localizedDescription }
    }

    private func finishSession() {
        if state.editing { state.commitEditing() }
        if document.revision>0 || document.restoredDraft {
            document.restoredPage=state.sourcePageIndex
            do { try document.store?.save(document) }
            catch { document.persistenceError=error.localizedDescription }
        }
    }

    private func clearSourceEditFlag() {
        #if os(macOS)
        // TextEditor registers typing with the viewer window's undo manager.
        // Only the review copy is edited. Don't offer to resave the original.
        guard let window=state.pdfView?.window,
              let source=window.windowController?.document as? NSDocument,
              source.isDocumentEdited else { return }
        source.updateChangeCount(.changeCleared)
        #endif
    }

    private var commentHelp: String {
        if state.choosingRegion { return "範囲指定をやめる（Esc）" }
        if state.selectedBounds != nil { return "選択部分にコメントを追加（⌘⇧M）" }
        #if os(iOS)
        return "文字や図をドラッグ、または一点をタップしてコメントを追加"
        #else
        return "コメントを追加（⌘⇧M）\nクリックで一点、ドラッグで範囲を指定"
        #endif
    }

    @ViewBuilder private var pageControls: some View {
        Button { state.go(state.pageIndex-1) } label: {
            Label("前のページ",systemImage:state.horizontal ? (state.rightToLeft ? "chevron.right" : "chevron.left") : "chevron.up")
        }.disabled(state.pageIndex == 0).help("前のページ")
        Menu {
            Picker("ページ",selection:Binding(get:{state.pageIndex},set:{state.go($0)})) {
                ForEach(0..<count,id:\.self) { index in Text("\(index+1) / \(count)").tag(index) }
            }
        } label: { Text("\(state.pageIndex+1) / \(count)").monospacedDigit() }
            .help("ページを移動").accessibilityLabel("ページ")
        Button { state.go(state.pageIndex+1) } label: {
            Label("次のページ",systemImage:state.horizontal ? (state.rightToLeft ? "chevron.left" : "chevron.right") : "chevron.down")
        }.disabled(state.pageIndex+1 >= count).help("次のページ")
    }

    private var pageMenu: some View {
        Menu {
            ControlGroup {
                Button { state.pdfView?.zoomOut(nil) } label: { Label("縮小",systemImage:"minus.magnifyingglass") }
                    .keyboardShortcut("-")
                Button { state.pdfView?.zoomIn(nil) } label: { Label("拡大",systemImage:"plus.magnifyingglass") }
                    .keyboardShortcut("+")
            }
            Button {
                state.fitPage()
            } label: {
                Label(state.showsMargins ? "紙面全体を表示" : "原稿を幅に合わせる",systemImage:"arrow.left.and.right")
            }.keyboardShortcut("0")
            Divider()
            Button { rotate(clockwise:false) } label: { Label("ページ全体を左へ90°回転",systemImage:"rotate.left") }
            Button { rotate(clockwise:true) } label: { Label("ページ全体を右へ90°回転",systemImage:"rotate.right") }
            if state.horizontal && count > 1 {
                Divider()
                Picker("ページの進む方向",selection:$state.rightToLeft) {
                    Label("右へ進む",systemImage:"arrow.right").tag(false)
                    Label("左へ進む",systemImage:"arrow.left").tag(true)
                }.pickerStyle(.inline)
            }
            Divider()
            Button {
                do {
                    exported=ExportedFile(data:try document.reviewData().encoded(pretty:true),type:.json)
                    exporting=true
                } catch { state.error=error.localizedDescription }
            } label: { Label("添削データを書き出す（JSON）",systemImage:"square.and.arrow.up") }
            .accessibilityIdentifier("exportReviewJSON")
            Button { importJSON=true } label: {
                Label("添削データを読み込む（JSON）",systemImage:"square.and.arrow.down")
            }
            .accessibilityIdentifier("importReviewJSON")
        } label: { Label("表示と添削データ",systemImage:"ellipsis") }
        .menuIndicator(.hidden).help("表示倍率・回転・スクロール方向・添削データの入出力")
    }

    private func rotate(clockwise:Bool) {
        state.clearSelection()
        document.rotate(pageAt:state.sourcePageIndex,clockwise:clockwise)
    }

    private func savePDF() {
        guard !preparingExport, !state.editing else { return }
        preparingExport=true
        defer { preparingExport=false }
        do {
            exported=ExportedFile(data:try A3Exporter.export(document))
            exportRevision=document.revision
            exporting=true
        }
        catch { state.error=error.localizedDescription }
    }

}

private extension View {
    @ViewBuilder func actionCapsule() -> some View {
        if #available(macOS 26.0,iOS 26.0,*) {
            glassEffect(.regular,in:Capsule())
        } else {
            background(.regularMaterial,in:Capsule())
                .shadow(color:.black.opacity(0.16),radius:5,y:2)
        }
    }
}

private struct SelectionAction: View {
    let state:WorkspaceState
    @State private var ready=false
    private let side=WorkspaceState.actionSide

    var body:some View {
        HStack(spacing:0) {
            Button(action:state.beginComment) {
                Label("選択部分にコメントを追加",systemImage:"plus.bubble")
                    .frame(width:side,height:side).contentShape(Rectangle())
            }
            .foregroundStyle(Color.accentColor)
            .accessibilityIdentifier("commentSelection")
            .help("選択部分にコメントを追加（⌘⇧M）")
            Divider().frame(width:1,height:18)
            Button(action:state.strikeSelection) {
                Label("取り消し線を引く",systemImage:"strikethrough")
                    .frame(width:side,height:side).contentShape(Rectangle())
            }
            .accessibilityIdentifier("addStrike")
            .help("選択部分に取り消し線を引く")
        }
        .font(.system(size:17,weight:.medium))
        .labelStyle(.iconOnly)
        .buttonStyle(.plain)
        .padding(4)
        .actionCapsule()
        #if os(macOS)
        .background {
            if ready {
                SelectionCursor(canvas:state.pdfView as? ReviewPDFView)
                    .allowsHitTesting(false)
            }
        }
        #else
        .contentShape(.hoverEffect,Capsule())
        .hoverEffect(.highlight)
        #endif
        .opacity(ready ? 1 : 0)
        .allowsHitTesting(ready)
        .task {
            #if os(macOS)
            // PDFKit can run a private tracking loop during text selection.
            while NSEvent.pressedMouseButtons & 1 != 0 {
                do { try await Task.sleep(for:.milliseconds(30)) } catch { return }
            }
            #endif
            ready=true
        }
    }
}

#if os(macOS)
// AppKit manages entry and exit even if the popover replaces the button
// while the pointer is stationary. The SwiftUI button keeps the click.
private struct SelectionCursor: NSViewRepresentable {
    let canvas: ReviewPDFView?

    final class CursorView: NSView {
        override func resetCursorRects() {
            super.resetCursorRects()
            let rect=bounds.intersection(visibleRect)
            if !rect.isEmpty { addCursorRect(rect,cursor:.pointingHand) }
        }
        override func hitTest(_ point:NSPoint) -> NSView? { nil }
    }

    func makeNSView(context:Context) -> CursorView { CursorView() }
    func updateNSView(_ view:CursorView,context:Context) {
        canvas?.selectionButton=view
    }
}
#endif

#if os(iOS)
// Only intercept touches while the explicit tool is active. Normal PDFKit
// scrolling, text selection and pinch gestures keep their system behavior.
private struct TouchRegionLayer: View {
    @ObservedObject var state:WorkspaceState
    @GestureState private var touching=false

    var body:some View {
        Color.clear
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance:0,coordinateSpace:.local)
                .updating($touching) { _,active,_ in active=true }
                .onChanged { state.selectRegion(from:$0.startLocation,to:$0.location,finished:false) }
                .onEnded { state.selectRegion(from:$0.startLocation,to:$0.location,finished:true) })
            .onChange(of:touching) { _, active in
                if !active && state.draggingRegion { state.clearSelection() }
            }
    }
}
#endif

private struct RegionHint: View {
    @Binding var forceRectangle:Bool
    let cancel: () -> Void
    var body: some View {
        content.actionCapsule()
    }
    private var content: some View {
        HStack(spacing:10) {
            #if os(iOS)
            Picker("ドラッグの対象",selection:$forceRectangle) {
                Text("自動").tag(false)
                Text("四角").tag(true)
            }
            .pickerStyle(.segmented).frame(width:128)
            ViewThatFits(in:.horizontal) {
                Text(forceRectangle ? "タップで一点、ドラッグで四角を指定" : "文字や図をドラッグ、タップで一点を指定")
                    .font(.callout).fixedSize()
                Image(systemName:forceRectangle ? "rectangle.dashed" : "selection.pin.in.out")
            }
            let size:CGFloat=44
            #else
            Image(systemName:"rectangle.dashed").accessibilityHidden(true)
            Text("ドラッグで範囲を、クリックで一点を指定")
            let size:CGFloat=24
            #endif
            Button(action:cancel) {
                Label("範囲指定をやめる",systemImage:"xmark").frame(width:size,height:size).contentShape(Circle())
            }
                .accessibilityIdentifier("stopRegion").buttonStyle(.plain).help("範囲指定をやめる（Esc）")
        }
        .padding(.leading,15).padding(.trailing,8).padding(.vertical,6)
    }
}

private struct AnnotationEditor: View {
    @ObservedObject var draft:AnnotationDraft
    let selectedText:String?
    let onCancel:()->Void
    let onApply:()->Void
    let onDelete:()->Void
    @FocusState private var textFocused:Bool

    private func matches(_ candidate:Color) -> Bool {
        #if os(macOS)
        guard let a=PlatformColor(draft.color).usingColorSpace(.deviceRGB),
              let b=PlatformColor(candidate).usingColorSpace(.deviceRGB) else { return false }
        return abs(a.redComponent-b.redComponent)<0.01 && abs(a.greenComponent-b.greenComponent)<0.01 && abs(a.blueComponent-b.blueComponent)<0.01
        #else
        var r1:CGFloat=0,g1:CGFloat=0,b1:CGFloat=0,a1:CGFloat=0
        var r2:CGFloat=0,g2:CGFloat=0,b2:CGFloat=0,a2:CGFloat=0
        guard PlatformColor(draft.color).getRed(&r1,green:&g1,blue:&b1,alpha:&a1),
              PlatformColor(candidate).getRed(&r2,green:&g2,blue:&b2,alpha:&a2) else { return false }
        return abs(r1-r2)<0.01 && abs(g1-g2)<0.01 && abs(b1-b2)<0.01
        #endif
    }

    private static let palette: [(name:String,color:Color)] = [
        ("赤",AnnotationDraft.red),
        ("青",Color(red:0.18,green:0.40,blue:0.62)),
        ("緑",Color(red:0.20,green:0.48,blue:0.32)),
        ("橙",Color(red:0.72,green:0.39,blue:0.10))
    ]

    private func defaultDirection(vertical:Bool) -> WritingDirection {
        if vertical { return draft.sourceWriting == .verticalLTR ? .verticalLTR : .verticalRTL }
        return draft.sourceWriting == .horizontalRTL ? .horizontalRTL : .horizontalLTR
    }

    private var writingPicker:some View {
        Picker("コメントの向き",selection:Binding(
            get:{ draft.writing.vertical },
            set:{ if $0 != draft.writing.vertical { draft.writing=defaultDirection(vertical:$0) } }
        )) {
            Text("横書き").tag(false)
            Text("縦書き").tag(true)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .accessibilityIdentifier("commentWriting")
    }

    private var fontMenu:some View {
        Menu {
            Picker("コメントの書体",selection:$draft.font) {
                ForEach(CommentFont.allCases,id: \.self) { style in
                    Text(style.usesSubstitute ? "教科書体（明朝体で代替）" : style.title).tag(style)
                }
            }.pickerStyle(.inline)
        } label: {
            HStack(spacing:4) {
                Text(draft.font.usesSubstitute ? "明朝体（代替）" : draft.font.title)
                #if os(iOS)
                Image(systemName:"chevron.down").font(.caption.bold())
                #endif
            }
            .fixedSize()
        }
        #if os(macOS)
        .menuStyle(.borderlessButton).fixedSize()
        #else
        .frame(minHeight:44)
        #endif
        .accessibilityIdentifier("commentFont")
        .help("コメントの書体")
    }

    private var formatBar:some View {
        ViewThatFits(in:.horizontal) {
            HStack(spacing:12) { writingPicker.frame(minWidth:154); fontMenu }
            VStack(spacing:2) { writingPicker; fontMenu }
        }
    }

    private var input: some View {
        TextEditor(text:$draft.text)
            .font(.custom(draft.font.font(size:16).fontName,size:16,relativeTo:.body))
            .scrollContentBackground(.hidden)
            .focused($textFocused)
            .accessibilityLabel("コメント本文")
            .overlay(alignment:.topLeading) {
                if draft.text.isEmpty {
                    Text("コメントを入力").foregroundStyle(.secondary)
                        .padding(.leading,5).allowsHitTesting(false)
                }
            }
    }

    private var palette: some View {
        #if os(macOS)
        let target:CGFloat=32
        #else
        let target:CGFloat=44
        #endif
        return HStack(spacing:4) {
            ForEach(Array(Self.palette.enumerated()),id:\.offset) { _,preset in
                let selected=matches(preset.color)
                Button { draft.color=preset.color } label: {
                    Circle().fill(preset.color).frame(width:23,height:23)
                        .overlay {
                            if selected {
                                Image(systemName:"checkmark").font(.system(size:11,weight:.bold)).foregroundStyle(.white)
                            }
                        }
                        .frame(width:target,height:target).contentShape(Circle())
                }
                .buttonStyle(.plain).help(preset.name)
                .accessibilityLabel(preset.name)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
            let custom = !Self.palette.contains { matches($0.color) }
            ColorPicker("その他の色",selection:$draft.color,supportsOpacity:false)
                .labelsHidden()
                #if os(macOS)
                .frame(width:23,height:23)
                .clipShape(Circle())
                .overlay {
                    Circle()
                        .fill(custom ? draft.color : Color(nsColor:.windowBackgroundColor))
                        .overlay {
                            if !custom {
                                Image(systemName:"plus").font(.system(size:10,weight:.bold))
                            }
                        }
                        .overlay {
                            Circle().strokeBorder(AngularGradient(colors:[.red,.orange,.yellow,.green,.cyan,.blue,.purple,.red],center:.center),lineWidth:3)
                        }
                        .allowsHitTesting(false)
                }
                #endif
                .frame(width:target,height:target)
                .help("その他の色を選ぶ").accessibilityLabel("その他の色")
                .accessibilityAddTraits(custom ? .isSelected : [])
        }
    }

    private var actions:some View {
        HStack(spacing:10) {
            palette
            if draft.annotation != nil {
                Divider().frame(height:20)
                Button(role:.destructive,action:onDelete) {
                    Image(systemName:"trash")
                        .font(.system(size:16,weight:.medium))
                        .foregroundStyle(.red)
                        #if os(macOS)
                        .frame(width:32,height:32)
                        #else
                        .frame(width:44,height:44)
                        #endif
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(draft.isStrike ? "取り消し線を削除" : "コメントを削除")
                .accessibilityLabel(draft.isStrike ? "取り消し線を削除" : "コメントを削除")
                .accessibilityIdentifier("deleteAnnotation")
            }
        }
    }

    var body:some View {
        Group {
            if draft.isStrike {
                actions.fixedSize().padding(.horizontal,10).padding(.vertical,6)
            } else {
                VStack(spacing:10) {
                    #if os(iOS)
                    if let selectedText {
                        Text(verbatim:selectedText)
                            .font(.subheadline).foregroundStyle(.secondary)
                            .lineLimit(2).truncationMode(.middle)
                            .frame(maxWidth:.infinity,alignment:.leading)
                            .accessibilityIdentifier("selectedText")
                    }
                    #endif
                    formatBar
                    input
                        #if os(macOS)
                        .frame(height:94)
                        .padding(.vertical,9).padding(.horizontal,5)
                        .background(.background.secondary,in:RoundedRectangle(cornerRadius:12))
                        #else
                        .frame(minHeight:88)
                        .padding(8)
                        .background(Color(uiColor:.secondarySystemBackground),in:RoundedRectangle(cornerRadius:16))
                        #endif
                    actions
                }
                .padding(14)
                #if os(macOS)
                .frame(width:336)
                #else
                .frame(idealWidth:380,idealHeight:290)
                .presentationDetents([.medium,.large])
                #endif
                .task { textFocused=true }
            }
        }
        #if os(macOS)
        .onKeyPress(.return,phases:.down) { key in
            guard key.modifiers.contains(.command) else { return .ignored }
            onApply()
            return .handled
        }
        .onExitCommand(perform:onCancel)
        #else
        .background {
            // Keep hardware-keyboard actions without a second row of controls.
            HStack {
                Button("",action:onApply).keyboardShortcut(.return,modifiers:.command)
                Button("",action:onCancel).keyboardShortcut(.cancelAction)
            }
            .buttonStyle(.plain).frame(width:0,height:0).clipped()
            .accessibilityHidden(true).allowsHitTesting(false)
        }
        #endif
    }
}
