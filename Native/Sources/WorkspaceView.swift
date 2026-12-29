import SwiftUI
import PDFKit

struct WorkspaceView: View {
    @ObservedObject var document: ReviewDocument
    var sourceURL: URL? = nil
    @StateObject private var state = WorkspaceState()
    @AppStorage("newCommentFont") private var newCommentFont:CommentFont = .textbook
    @State private var exported: ExportedPDF?
    @State private var exporting = false
    @State private var preparingExport = false
    @State private var exportRevision = 0
    @State private var savedRevision = 0
    @State private var saveConfirmation: UUID?
    var count: Int { state.rendered?.pdf.pageCount ?? 0 }
    var page: PDFPage? { document.pdf.page(at: state.sourcePageIndex) }

    var body: some View {
        PDFCanvas(state: state)
            .overlay {
                GeometryReader { geometry in
                    if let anchor=state.selectionAnchor, state.selectedKind != .text {
                        Rectangle()
                            .fill(Color.accentColor.opacity(0.08))
                            .overlay { Rectangle().strokeBorder(Color.accentColor,style:StrokeStyle(lineWidth:1.5,dash:[5,3])) }
                            .frame(width:max(8,anchor.width),height:max(8,anchor.height))
                            .position(x:anchor.midX,y:anchor.midY)
                            .allowsHitTesting(false)
                    }
                    if let anchor=state.selectionAnchor, state.selectedBounds != nil,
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
            .popover(isPresented: Binding(get:{ state.editing },set:{ if !$0 { state.endEditing() } }), attachmentAnchor: .rect(.rect(state.editorAnchor))) {
                editor
            }
            #if os(macOS)
            .frame(minWidth: 800, minHeight: 500)
            #endif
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
            .onAppear { state.rebuild(document) }
            .onChange(of: document.revision) { _,_ in
                saveConfirmation=nil
                state.rebuild(document)
            }
            .onChange(of: state.editing) { _,editing in
                if !editing && savedRevision == document.revision { clearSourceEditFlag() }
            }
            .task(id:saveConfirmation) {
                guard let confirmation=saveConfirmation else { return }
                try? await Task.sleep(for:.seconds(2))
                if confirmation == saveConfirmation { saveConfirmation=nil }
            }
            .fileExporter(isPresented:$exporting,document:exported,contentType:.pdf,defaultFilename:ReviewDocument.reviewFilename(for:sourceURL)) { result in
                switch result {
                case .success:
                    savedRevision=exportRevision
                    if savedRevision == document.revision {
                        clearSourceEditFlag()
                        saveConfirmation=UUID()
                    }
                case .failure(let error):
                    state.error=error.localizedDescription
                }
            }
            .alert("処理できませんでした",isPresented:Binding(get:{state.error != nil},set:{if !$0 {state.error=nil}})) {
                Button("閉じる") { state.error=nil }
            } message: { Text(state.error ?? "") }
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
        } label: { Label("表示と回転",systemImage:"ellipsis") }
        .menuIndicator(.hidden).help("表示倍率・ページ全体の回転・横スクロールの方向")
    }

    private func rotate(clockwise:Bool) {
        state.clearSelection()
        state.active=nil
        document.rotate(pageAt:state.sourcePageIndex,clockwise:clockwise)
    }

    private func savePDF() {
        guard !preparingExport, !state.editing else { return }
        preparingExport=true
        defer { preparingExport=false }
        do {
            exported=ExportedPDF(data:try A3Exporter.export(document))
            exportRevision=document.revision
            exporting=true
        }
        catch { state.error=error.localizedDescription }
    }

    @ViewBuilder private var editor: some View {
        if state.active?.isReviewStrike == true {
            HStack(spacing:18) {
                Button("キャンセル",action:state.endEditing).keyboardShortcut(.cancelAction)
                Button("取り消し線を削除",role:.destructive,action:delete)
                    .accessibilityIdentifier("removeStrike")
            }.padding().presentationCompactAdaptation(.popover)
        } else {
            AnnotationEditor(
                annotation:state.active,selectedText:state.selectedText,defaultFont:newCommentFont,
                detected:state.active.flatMap { note in page.map { document.sourceWriting(of:note,on:$0) } } ?? state.selectedWriting,
                placement:state.active.map { document.placement(of:$0) } ?? "auto",
                topBottom:page?.isReviewLandscape ?? false,onStrike:strike,
                onCancel:state.endEditing,onApply:apply,onDelete:delete
            )
            .presentationCompactAdaptation(.sheet)
        }
    }

    private func strike(_ color:Color) {
        guard let page,state.active == nil,state.selectedKind == .text,!state.selectedLines.isEmpty else { return }
        document.strike(on:page,lines:state.selectedLines,vertical:state.selectedWriting.vertical,color:PlatformColor(color))
        state.endEditing()
    }
    private func apply(text: String,color: Color,placement: String,sourceWriting:WritingDirection,commentWriting:WritingDirection,font:CommentFont) {
        guard let page else { return }
        let annotation=state.active ?? document.add(on:page,side:placement,selection:state.selectedBounds,kind:state.selectedKind,lines:state.selectedLines)
        annotation.setValue(sourceWriting.rawValue,forAnnotationKey:ReviewDocument.writingKey)
        annotation.setValue(commentWriting.rawValue,forAnnotationKey:ReviewDocument.commentWritingKey)
        annotation.commentFont=font
        if state.active == nil { newCommentFont=font }
        annotation.contents=text
        annotation.color=PlatformColor(color)
        annotation.modificationDate=Date()
        annotation.setValue(placement,forAnnotationKey:ReviewDocument.sideKey)
        state.endEditing()
        document.changed()
    }
    private func delete() {
        if let annotation=state.active { annotation.page?.removeAnnotation(annotation) }
        state.endEditing()
        document.changed()
    }
}

private struct SelectionAction: View {
    let state: WorkspaceState
    @State private var ready = false

    var body: some View {
        Button(action:state.beginComment) {
            Label("選択部分にコメントを追加",systemImage:"plus.bubble")
                .font(.system(size:17,weight:.medium))
                .frame(width:28,height:28)
        }
        .editorButtonStyle(prominent:true)
        .labelStyle(.iconOnly)
        .accessibilityIdentifier("commentSelection")
        .help("選択部分にコメントを追加（⌘⇧M）")
        #if os(macOS)
        .background {
            if ready {
                SelectionCursor(canvas:state.pdfView as? ReviewPDFView)
                    .allowsHitTesting(false)
            }
        }
        #else
        .contentShape(.hoverEffect,Circle())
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
        if #available(macOS 26.0,iOS 26.0,*) {
            content.glassEffect(.regular,in:Capsule())
        } else {
            content.background(.regularMaterial,in:Capsule())
        }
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
    let isExisting: Bool
    private let selectedText:String?
    private let sourceWriting:WritingDirection
    private let initialText:String
    private let initialColor:Color
    private let initialWriting:WritingDirection
    private let initialFont:CommentFont
    private let initialPlacement:String
    private let topBottom:Bool
    private let onStrike:(Color)->Void
    private var hasChanges:Bool {
        text != initialText || !matches(initialColor) || placement != initialPlacement || commentWriting != initialWriting || commentFont != initialFont
    }
    @State private var commentWriting:WritingDirection
    @State private var commentFont:CommentFont
    let onCancel: () -> Void
    let onApply: (String,Color,String,WritingDirection,WritingDirection,CommentFont) -> Void
    let onDelete: () -> Void
    @State private var text: String
    @State private var color: Color
    @State private var placement: String
    @State private var confirmingDelete=false
    @FocusState private var textFocused: Bool

    init(annotation:PDFAnnotation?,selectedText:String?,defaultFont:CommentFont,detected:WritingDirection,placement:String,topBottom:Bool,onStrike:@escaping (Color)->Void,onCancel:@escaping ()->Void,
         onApply:@escaping (String,Color,String,WritingDirection,WritingDirection,CommentFont)->Void,onDelete:@escaping ()->Void) {
        isExisting=annotation != nil
        self.selectedText=selectedText
        sourceWriting=detected
        initialWriting=detected.commentDirection(for:annotation)
        initialFont=annotation?.commentFont ?? defaultFont
        _commentFont=State(initialValue:initialFont)
        initialPlacement=placement
        self.topBottom=topBottom
        self.onStrike=onStrike
        initialText=annotation?.contents ?? ""
        initialColor=annotation.map{Color($0.color.withAlphaComponent(1))} ?? Self.palette[0].color
        _commentWriting=State(initialValue:initialWriting)
        self.onCancel=onCancel; self.onApply=onApply; self.onDelete=onDelete
        _text=State(initialValue:initialText)
        _color=State(initialValue:initialColor)
        _placement=State(initialValue:placement)
    }

    private func matches(_ candidate:Color) -> Bool {
        #if os(macOS)
        guard let a=PlatformColor(color).usingColorSpace(.deviceRGB),
              let b=PlatformColor(candidate).usingColorSpace(.deviceRGB) else { return false }
        return abs(a.redComponent-b.redComponent)<0.01 && abs(a.greenComponent-b.greenComponent)<0.01 && abs(a.blueComponent-b.blueComponent)<0.01
        #else
        var r1:CGFloat=0,g1:CGFloat=0,b1:CGFloat=0,a1:CGFloat=0
        var r2:CGFloat=0,g2:CGFloat=0,b2:CGFloat=0,a2:CGFloat=0
        guard PlatformColor(color).getRed(&r1,green:&g1,blue:&b1,alpha:&a1),
              PlatformColor(candidate).getRed(&r2,green:&g2,blue:&b2,alpha:&a2) else { return false }
        return abs(r1-r2)<0.01 && abs(g1-g2)<0.01 && abs(b1-b2)<0.01
        #endif
    }

    private static let palette: [(name:String,color:Color)] = [
        ("赤",Color(red:0.706,green:0.227,blue:0.259)),
        ("青",Color(red:0.18,green:0.40,blue:0.62)),
        ("緑",Color(red:0.20,green:0.48,blue:0.32)),
        ("橙",Color(red:0.72,green:0.39,blue:0.10))
    ]

    private var empty: Bool { text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty }
    private var title: String { isExisting ? "コメントを編集" : "コメントを追加" }

    private func defaultDirection(vertical:Bool) -> WritingDirection {
        if vertical { return sourceWriting == .verticalLTR ? .verticalLTR : .verticalRTL }
        return sourceWriting == .horizontalRTL ? .horizontalRTL : .horizontalLTR
    }

    private var writingPicker:some View {
        Picker("コメントの向き",selection:Binding(
            get:{ commentWriting.vertical },
            set:{ if $0 != commentWriting.vertical { commentWriting=defaultDirection(vertical:$0) } }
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
            Picker("コメントの書体",selection:$commentFont) {
                ForEach(CommentFont.allCases,id: \.self) { style in
                    Text(style.usesSubstitute ? "教科書体（明朝体で代替）" : style.title).tag(style)
                }
            }.pickerStyle(.inline)
        } label: {
            HStack(spacing:4) {
                Text(commentFont.usesSubstitute ? "明朝体（代替）" : commentFont.title)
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
        TextEditor(text:$text)
            .font(.custom(commentFont.font(size:16).fontName,size:16,relativeTo:.body))
            .scrollContentBackground(.hidden)
            .focused($textFocused)
            .accessibilityLabel("コメント本文")
            .overlay(alignment:.topLeading) {
                if text.isEmpty {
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
                Button { color=preset.color } label: {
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
            ColorPicker("その他の色",selection:$color,supportsOpacity:false)
                .labelsHidden()
                #if os(macOS)
                .frame(width:23,height:23)
                .clipShape(Circle())
                .overlay {
                    Circle()
                        .fill(custom ? color : Color(nsColor:.windowBackgroundColor))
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

    var body: some View {
        content
            .labelStyle(.iconOnly)
            .confirmationDialog("このコメントを削除しますか？",isPresented:$confirmingDelete,titleVisibility:.visible) {
                Button("削除",role:.destructive,action:onDelete)
                Button("キャンセル",role:.cancel) {}
            }
            .task { textFocused=true }
    }

    #if os(macOS)
    private var content: some View {
        VStack(spacing:12) {
            HStack {
                Button(action:onCancel) { Label("キャンセル",systemImage:"xmark") }
                    .editorButtonStyle()
                    .keyboardShortcut(.cancelAction).help("キャンセル（Esc）")
                Spacer()
                Text(title).font(.headline)
                Spacer()
                Button { onApply(text,color,placement,sourceWriting,commentWriting,commentFont) } label: {
                    Label("完了",systemImage:"checkmark")
                }
                .editorButtonStyle(prominent:true)
                .keyboardShortcut(.return,modifiers:.command)
                .disabled(empty).help("変更を反映（⌘Return）")
            }
            .controlSize(.large)
            formatBar
            input
                .frame(height:94)
                .padding(.vertical,9).padding(.horizontal,5)
                .background(.background.secondary,in:RoundedRectangle(cornerRadius:12))
            HStack(spacing:8) {
                palette
                Spacer()
                if isExisting {
                    Button(role:.destructive) { confirmingDelete=true } label: {
                        Label("コメントを削除",systemImage:"trash")
                    }.help("コメントを削除").editorButtonStyle()
                }
                strikeAction
                settingsMenu
            }
        }
        .padding(14)
        .frame(width:346)
        .interactiveDismissDisabled(hasChanges)
    }

    #endif

    @ViewBuilder private var strikeAction:some View {
        if !isExisting, selectedText != nil, text.isEmpty {
            Button { onStrike(color) } label: {
                Label("取り消し線だけを引く",systemImage:"strikethrough")
                    .frame(width:28,height:28)
            }
            .editorButtonStyle()
            .accessibilityIdentifier("addStrike")
            .help("コメントを付けず、選択した文字に取り消し線を引く")
        }
    }

    private var settingsMenu: some View {
        Menu {
            Section {
                Picker("余白の位置",selection:$placement) {
                    Text(topBottom ? "上下（標準）" : "左右（標準）").tag("auto")
                    Label("左",systemImage:"arrow.left").tag("left")
                    Label("右",systemImage:"arrow.right").tag("right")
                    Label("上",systemImage:"arrow.up").tag("top")
                    Label("下",systemImage:"arrow.down").tag("bottom")
                }.pickerStyle(.inline)
            }
            Section {
                Picker("読み進める方向",selection:$commentWriting) {
                    ForEach(WritingDirection.allCases.filter { $0 != .unknown && $0.vertical == commentWriting.vertical }) { direction in
                        Text(direction.label).tag(direction)
                    }
                }.pickerStyle(.inline)
            }
        } label: {
            Label("コメントの向きと位置",systemImage:"slider.horizontal.3")
                .foregroundStyle(placement == "auto" && commentWriting == defaultDirection(vertical:commentWriting.vertical) ? Color.primary : Color.accentColor)
                .frame(width:28,height:28)
                .contentShape(Circle())
        }
        #if os(macOS)
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        #else
        .frame(minWidth:44,minHeight:44)
        #endif
        .accessibilityIdentifier("commentSettings")
        .help("余白の位置と読み進める方向")
    }
    #if os(iOS)
    private var content: some View {
        NavigationStack {
            VStack(spacing:8) {
                if let selectedText {
                    Text(verbatim:selectedText)
                        .font(.subheadline).foregroundStyle(.secondary)
                        .lineLimit(2).truncationMode(.middle)
                        .frame(maxWidth:.infinity,alignment:.leading)
                        .accessibilityIdentifier("selectedText")
                }
                formatBar
                input
                    .frame(minHeight:88)
                    .padding(8)
                    .background(Color(uiColor:.secondarySystemBackground),in:RoundedRectangle(cornerRadius:16))
                ViewThatFits(in:.horizontal) {
                    HStack(spacing:4) { palette; Spacer(minLength:4); strikeAction; settingsMenu }
                    VStack(spacing:0) { palette; HStack { strikeAction; settingsMenu } }
                }
            }
            .padding(.horizontal,14).padding(.bottom,10)
            .navigationTitle(isExisting ? "コメントを編集" : "コメントを追加")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) {
                    Button(action:onCancel) { Label("キャンセル",systemImage:"xmark") }
                        .accessibilityIdentifier("cancelAnnotation")
                        .keyboardShortcut(.cancelAction).help("キャンセル（Esc）")
                }
                if isExisting {
                    ToolbarItem(placement:.automatic) {
                        Button(role:.destructive) { confirmingDelete=true } label: { Label("削除",systemImage:"trash") }
                            .help("コメントを削除")
                    }
                }
                ToolbarItem(placement:.confirmationAction) {
                    Button { onApply(text,color,placement,sourceWriting,commentWriting,commentFont) } label: { Label("完了",systemImage:"checkmark") }
                        .accessibilityIdentifier("applyAnnotation")
                        .disabled(text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                        .keyboardShortcut(.return,modifiers:.command).help("変更を反映（⌘Return）")
                }
            }
        }
        .frame(idealWidth:380,idealHeight:344)
        .presentationDetents([.medium,.large])
        .interactiveDismissDisabled(hasChanges)
    }
    #endif
}

private extension View {
    @ViewBuilder func editorButtonStyle(prominent:Bool=false) -> some View {
        if #available(macOS 26.0,iOS 26.0,*) {
            if prominent { self.buttonStyle(.glassProminent).buttonBorderShape(.circle) }
            else { self.buttonStyle(.glass).buttonBorderShape(.circle) }
        } else {
            if prominent { self.buttonStyle(.borderedProminent).buttonBorderShape(.circle) }
            else { self.buttonStyle(.bordered).buttonBorderShape(.circle) }
        }
    }
}
