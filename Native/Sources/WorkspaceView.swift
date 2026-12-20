import SwiftUI
import PDFKit

struct WorkspaceView: View {
    @ObservedObject var document: ReviewDocument
    var sourceURL: URL? = nil
    @StateObject private var state = WorkspaceState()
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
                        SelectionAction(action:state.beginComment)
                            .position(position)
                    }
                }
            }
            #if os(macOS)
            .overlay(alignment:.bottom) {
                if state.choosingRegion && !state.draggingRegion {
                    RegionHint(cancel:state.clearSelection)
                        .padding(.bottom,16)
                }
            }
            #endif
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
                    .help(commentHelp)
                    .disabled(state.editing || state.draggingRegion)
                }
                ToolbarItem(placement:.primaryAction) {
                    Button(action:state.toggleMargins) {
                        Label(state.showsMargins ? "コメント余白を閉じる" : "コメント余白を表示",
                              systemImage:state.showsMargins ? "rectangle.split.3x1.fill" : "rectangle.split.3x1")
                    }
                    .help(state.showsMargins ? "余白を閉じて原稿に戻る（⌘⇧J）" : "コメントを余白に表示（⌘⇧J）")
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
                        .help("コメント付きのA3 PDFを保存（⌘S）").disabled(preparingExport || state.editing)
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
        return "コメントを追加（⌘⇧M）\nクリックで一点、ドラッグで範囲を指定"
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

    private var editor: some View {
        AnnotationEditor(annotation:state.active,detected:state.active.flatMap { note in page.map { document.sourceWriting(of:note,on:$0) } } ?? state.selectedWriting,placement:state.active.map{document.placement(of:$0)} ?? "auto",
                         onCancel:state.endEditing,onApply:apply,onDelete:delete)
            .presentationCompactAdaptation(.sheet)
    }
    private func apply(text: String,color: Color,placement: String,sourceWriting:WritingDirection,commentWriting:String) {
        guard let page else { return }
        let annotation=state.active ?? document.add(on:page,side:placement,selection:state.selectedBounds,kind:state.selectedKind)
        annotation.setValue(sourceWriting.rawValue,forAnnotationKey:ReviewDocument.writingKey)
        annotation.setValue(commentWriting,forAnnotationKey:ReviewDocument.commentWritingKey)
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
    let action: () -> Void
    @State private var ready = false

    var body: some View {
        Button(action:action) {
            Label("選択部分にコメントを追加",systemImage:"plus.bubble")
                .font(.system(size:17,weight:.medium))
                .frame(width:28,height:28)
        }
        .editorButtonStyle(prominent:true)
        .labelStyle(.iconOnly)
        .help("選択部分にコメントを追加（⌘⇧M）")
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
private struct RegionHint: View {
    let cancel: () -> Void
    var body: some View {
        if #available(macOS 26.0,*) {
            content.glassEffect(.regular,in:Capsule())
        } else {
            content.background(.regularMaterial,in:Capsule())
        }
    }
    private var content: some View {
        HStack(spacing:10) {
            Image(systemName:"rectangle.dashed").accessibilityHidden(true)
            Text("ドラッグで範囲を、クリックで一点を指定")
            Button(action:cancel) { Label("範囲指定をやめる",systemImage:"xmark").frame(width:24,height:24) }
                .buttonStyle(.plain).help("範囲指定をやめる（Esc）")
        }
        .padding(.leading,15).padding(.trailing,8).padding(.vertical,6)
    }
}
#endif

private struct AnnotationEditor: View {
    let isExisting: Bool
    private let sourceWriting:WritingDirection
    private let initialText:String
    private let initialColor:Color
    private let initialWriting:String
    private let initialPlacement:String
    private var hasChanges:Bool {
        text != initialText || !matches(initialColor) || placement != initialPlacement || commentWriting != initialWriting
    }
    @State private var commentWriting:String
    let onCancel: () -> Void
    let onApply: (String,Color,String,WritingDirection,String) -> Void
    let onDelete: () -> Void
    @State private var text: String
    @State private var color: Color
    @State private var placement: String
    @State private var confirmingDelete=false
    @FocusState private var textFocused: Bool

    init(annotation:PDFAnnotation?,detected:WritingDirection,placement:String,onCancel:@escaping ()->Void,
         onApply:@escaping (String,Color,String,WritingDirection,String)->Void,onDelete:@escaping ()->Void) {
        isExisting=annotation != nil
        sourceWriting=detected
        initialWriting=annotation?.value(forAnnotationKey:ReviewDocument.commentWritingKey) as? String ?? "auto"
        initialPlacement=placement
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

    private var input: some View {
        TextEditor(text:$text)
            .font(.body)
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
                Button { onApply(text,color,placement,sourceWriting,commentWriting) } label: {
                    Label("完了",systemImage:"checkmark")
                }
                .editorButtonStyle(prominent:true)
                .keyboardShortcut(.return,modifiers:.command)
                .disabled(empty).help("変更を反映（⌘Return）")
            }
            .controlSize(.large)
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
                settingsMenu
            }
        }
        .padding(14)
        .frame(width:346)
        .interactiveDismissDisabled(hasChanges)
    }

    private var settingsMenu: some View {
        Menu {
            Section {
                Picker("コメントの向き",selection:$commentWriting) {
                    Text("自動（" + (sourceWriting.vertical ? "縦書き" : "横書き") + "）").tag("auto")
                    ForEach(WritingDirection.allCases.filter { $0 != .unknown }) { direction in
                        Text(direction.label).tag(direction.rawValue)
                    }
                }.pickerStyle(.inline)
            }
            Section {
                Picker("余白の位置",selection:$placement) {
                    Text("自動").tag("auto")
                    Label("左",systemImage:"arrow.left").tag("left")
                    Label("右",systemImage:"arrow.right").tag("right")
                    Label("上",systemImage:"arrow.up").tag("top")
                    Label("下",systemImage:"arrow.down").tag("bottom")
                }.pickerStyle(.inline)
            }
        } label: {
            Label("コメントの向きと位置",systemImage:"slider.horizontal.3")
                .foregroundStyle(placement == "auto" && commentWriting == "auto" ? Color.primary : Color.accentColor)
                .frame(width:28,height:28)
                .contentShape(Circle())
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .help("コメントの向きと余白の位置")
    }
    #else
    private var content: some View {
        NavigationStack {
            Form {
                Section { input.frame(minHeight:110) }
                Section {
                    LabeledContent("色") { palette }
                    Picker("文字の向き",selection:$commentWriting) {
                        Text("自動（原文に合わせる）").tag("auto")
                        Text("横書き（左から右）").tag(WritingDirection.horizontalLTR.rawValue)
                        Text("縦書き（列は右から左）").tag(WritingDirection.verticalRTL.rawValue)
                        Text("横書き（右から左）").tag(WritingDirection.horizontalRTL.rawValue)
                        Text("縦書き（列は左から右）").tag(WritingDirection.verticalLTR.rawValue)
                    }
                    .help("コメントの文字の向きです。原文の向きは変わりません")
                    .accessibilityLabel("コメントの文字の向き")
                    if sourceWriting == .unknown && commentWriting == "auto" {
                        Text("原文の向きを判定できないため、コメントは横書きになります。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    LabeledContent("余白の位置") {
                        Picker("コメントを置く余白",selection:$placement) {
                            Image(systemName:"sparkles").tag("auto").accessibilityLabel("自動配置")
                            Image(systemName:"sidebar.left").tag("left").accessibilityLabel("左に配置")
                            Image(systemName:"sidebar.right").tag("right").accessibilityLabel("右に配置")
                            Image(systemName:"rectangle.topthird.inset.filled").tag("top").accessibilityLabel("上に配置")
                            Image(systemName:"rectangle.bottomthird.inset.filled").tag("bottom").accessibilityLabel("下に配置")
                        }
                        .labelsHidden().pickerStyle(.segmented).frame(minWidth:180)
                        .help("コメントを置く余白：自動／左／右／上／下")
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(isExisting ? "コメントを編集" : "コメントを追加")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) {
                    Button(action:onCancel) { Label("キャンセル",systemImage:"xmark") }
                        .keyboardShortcut(.cancelAction).help("キャンセル（Esc）")
                }
                if isExisting {
                    ToolbarItem(placement:.automatic) {
                        Button(role:.destructive) { confirmingDelete=true } label: { Label("削除",systemImage:"trash") }
                            .help("コメントを削除")
                    }
                }
                ToolbarItem(placement:.confirmationAction) {
                    Button { onApply(text,color,placement,sourceWriting,commentWriting) } label: { Label("完了",systemImage:"checkmark") }
                        .disabled(text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                        .keyboardShortcut(.return,modifiers:.command).help("変更を反映（⌘Return）")
                }
            }
        }
        .frame(minWidth:340,idealWidth:380,maxWidth:440,minHeight:430,idealHeight:460)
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
