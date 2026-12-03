import SwiftUI
import PDFKit

struct WorkspaceView: View {
    @ObservedObject var document: ReviewDocument
    var sourceURL: URL? = nil
    @StateObject private var state = WorkspaceState()
    @State private var exported: ExportedPDF?
    @State private var exporting = false
    @State private var preparingExport = false
    var count: Int { state.rendered?.pdf.pageCount ?? 0 }
    var page: PDFPage? { document.pdf.page(at: state.sourcePageIndex) }

    var body: some View {
        PDFCanvas(state: state)
            .overlay {
                GeometryReader { geometry in
                    if let anchor=state.selectionAnchor, state.selectedBounds != nil, !state.editing,
                       anchor.intersects(CGRect(origin:.zero,size:geometry.size)) {
                        Button(action:state.beginComment) {
                            Label("選択部分にコメントを追加",systemImage:"plus.bubble.fill")
                                .font(.system(size:20,weight:.medium))
                                .frame(width:44,height:44)
                        }
                        .labelStyle(.iconOnly)
                        .editorButtonStyle(prominent:true)
                        .help("選択部分にコメントを追加（⌘⇧M）")
                        .accessibilityLabel("選択部分にコメントを追加")
                        .position(x:min(max(anchor.midX,30),geometry.size.width-30),
                                  y:anchor.maxY+56 < geometry.size.height ? max(30,anchor.maxY+30) : max(30,anchor.minY-30))
                    }
                }
            }
            .overlay(alignment:.bottom) {
                if state.selectedBounds == nil && !state.editing {
                    Text("文字を選択してコメントを追加")
                        .font(.caption).foregroundStyle(.secondary)
                        .padding(.horizontal,12).padding(.vertical,7)
                        .background(.regularMaterial,in:Capsule())
                        .padding(.bottom,12).allowsHitTesting(false)
                }
            }
            .popover(isPresented: $state.editing, attachmentAnchor: .rect(.rect(state.editorAnchor))) {
                editor
            }
            #if os(macOS)
            .frame(minWidth: 800, minHeight: 500)
            #endif
            .toolbar {
                ToolbarItemGroup(placement: .principal) {
                    Button { state.go(state.pageIndex-1) } label: { Label("前のページ",systemImage:state.horizontal ? (state.rightToLeft ? "chevron.right" : "chevron.left") : "chevron.up") }
                        .disabled(state.pageIndex == 0).help("前のページ")
                    Menu {
                        Picker("ページ",selection: Binding(get:{state.pageIndex},set:{state.go($0)})) {
                            ForEach(0..<count,id:\.self) { index in Text("\(index+1) / \(count)").tag(index) }
                        }
                    } label: { Text("\(state.pageIndex+1) / \(max(count,1))").monospacedDigit() }
                        .help("ページを移動").accessibilityLabel("ページ")
                    Button { state.go(state.pageIndex+1) } label: { Label("次のページ",systemImage:state.horizontal ? (state.rightToLeft ? "chevron.left" : "chevron.right") : "chevron.down") }
                        .disabled(state.pageIndex+1 >= count).help("次のページ")
                }
                ToolbarItem(placement:.primaryAction) {
                    Menu {
                        Button { rotate(clockwise:false) } label: { Label("ページ全体を左へ90°回転",systemImage:"rotate.left") }
                        Button { rotate(clockwise:true) } label: { Label("ページ全体を右へ90°回転",systemImage:"rotate.right") }
                    } label: { Label("ページ全体を回転",systemImage:"rotate.right") }
                    .help("ページ全体を回転").disabled(page == nil || state.editing)
                }
                if state.horizontal {
                    ToolbarItem(placement:.primaryAction) {
                        Menu {
                            Picker("ページの進む方向",selection:$state.rightToLeft) {
                                Label("右へ進む",systemImage:"arrow.right").tag(false)
                                Label("左へ進む",systemImage:"arrow.left").tag(true)
                            }
                        } label: { Label("ページの進む方向",systemImage:state.rightToLeft ? "arrow.left" : "arrow.right") }
                        .help("横スクロールの方向")
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button(action:state.beginComment) {
                        Label("コメントを追加",systemImage:"plus.bubble")
                    }
                    .help("コメントを追加（⌘⇧M）")
                    .keyboardShortcut("m",modifiers:[.command,.shift])
                }
                ToolbarItem(placement: .primaryAction) {
                    Button(action:savePDF) { Label("添削済PDFを保存",systemImage:"square.and.arrow.down") }
                        .help("添削済PDFを保存（⌘S）").disabled(preparingExport)
                }
            }
            .labelStyle(.iconOnly)
            .focusedSceneValue(\.saveReview, savePDF)
            .onAppear { state.rebuild(document) }
            .onChange(of: document.revision) { _,_ in state.rebuild(document) }
            .fileExporter(isPresented:$exporting,document:exported,contentType:.pdf,defaultFilename:ReviewDocument.reviewFilename(for:sourceURL)) { result in
                if case .failure(let e)=result { state.error=e.localizedDescription }
            }
            .alert("処理できませんでした",isPresented:Binding(get:{state.error != nil},set:{if !$0 {state.error=nil}})) {
                Button("閉じる") { state.error=nil }
            } message: { Text(state.error ?? "") }
    }

    private func rotate(clockwise:Bool) {
        state.selectedBounds=nil; state.selectionAnchor=nil; state.selectedWriting = .unknown
        state.active=nil
        document.rotate(pageAt:state.sourcePageIndex,clockwise:clockwise)
    }

    private func savePDF() {
        guard !preparingExport else { return }
        preparingExport=true
        defer { preparingExport=false }
        do { exported=ExportedPDF(data:try A3Exporter.export(document)); exporting=true }
        catch { state.error=error.localizedDescription }
    }

    private var editor: some View {
        AnnotationEditor(annotation:state.active,detected:state.active.flatMap { note in page.map { document.sourceWriting(of:note,on:$0) } } ?? state.selectedWriting,placement:state.active.map{document.placement(of:$0)} ?? "auto",
                         onCancel:{state.editing=false},onApply:apply,onDelete:delete)
            .presentationCompactAdaptation(.sheet)
    }
    private func apply(text: String,color: Color,placement: String,sourceWriting:WritingDirection,commentWriting:String) {
        guard let page else { return }
        let annotation=state.active ?? document.add(on:page,side:placement,selection:state.selectedBounds)
        annotation.setValue(sourceWriting.rawValue,forAnnotationKey:ReviewDocument.writingKey)
        annotation.setValue(commentWriting,forAnnotationKey:ReviewDocument.commentWritingKey)
        annotation.contents=text
        annotation.color=PlatformColor(color)
        annotation.modificationDate=Date()
        annotation.setValue(placement,forAnnotationKey:ReviewDocument.sideKey)
        state.editing=false; state.active=nil; state.selectedBounds=nil; state.selectionAnchor=nil; state.selectedWriting = .unknown
        document.changed()
    }
    private func delete() {
        if let annotation=state.active { annotation.page?.removeAnnotation(annotation) }
        state.editing=false; state.active=nil
        document.changed()
    }
}

private struct AnnotationEditor: View {
    let isExisting: Bool
    private let sourceWriting:WritingDirection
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
        _commentWriting=State(initialValue:annotation?.value(forAnnotationKey:ReviewDocument.commentWritingKey) as? String ?? "auto")
        self.onCancel=onCancel; self.onApply=onApply; self.onDelete=onDelete
        _text=State(initialValue:annotation?.contents ?? "")
        _color=State(initialValue:annotation.map{Color($0.color.withAlphaComponent(1))} ?? Color(red:0.706,green:0.227,blue:0.259))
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

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextEditor(text:$text)
                        .font(.body)
                        .scrollContentBackground(.hidden)
                        .frame(minHeight:110)
                        .focused($textFocused)
                        .accessibilityLabel("コメント本文")
                        .overlay(alignment:.topLeading) {
                            if text.isEmpty {
                                Text("コメントを入力").foregroundStyle(.tertiary)
                                    .padding(.top,8).padding(.leading,5).allowsHitTesting(false)
                            }
                        }
                }
                Section {
                    LabeledContent("色") {
                        HStack(spacing:4) {
                            ForEach(Array(Self.palette.enumerated()),id:\.offset) { _,preset in
                                Button { color=preset.color } label: {
                                    Circle().fill(preset.color).frame(width:24,height:24)
                                        .overlay {
                                            if matches(preset.color) {
                                                Image(systemName:"checkmark").font(.system(size:11,weight:.bold)).foregroundStyle(.white)
                                            }
                                        }
                                        .frame(width:44,height:44)
                                }
                                .buttonStyle(.plain).help(preset.name)
                                .accessibilityLabel(preset.name)
                                .accessibilityAddTraits(matches(preset.color) ? .isSelected : [])
                            }
                            ColorPicker("その他の色",selection:$color,supportsOpacity:false)
                                .labelsHidden().frame(width:44,height:44)
                                .help("その他の色を選ぶ").accessibilityLabel("その他の色")
                        }
                    }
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
            #if os(iOS)
            .navigationTitle(isExisting ? "コメントを編集" : "コメントを追加")
            .navigationBarTitleDisplayMode(.inline)
            #endif
            #if os(iOS)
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
            #else
            .safeAreaInset(edge:.top,spacing:0) {
                HStack {
                    Button(action:onCancel) { Label("キャンセル",systemImage:"xmark") }
                        .keyboardShortcut(.cancelAction).help("キャンセル（Esc）")
                    Spacer()
                    Text(isExisting ? "コメントを編集" : "コメントを追加").font(.headline)
                    Spacer()
                    if isExisting {
                        Button(role:.destructive) { confirmingDelete=true } label: { Label("削除",systemImage:"trash") }
                            .help("コメントを削除")
                    }
                    Button { onApply(text,color,placement,sourceWriting,commentWriting) } label: { Label("完了",systemImage:"checkmark") }
                        .editorButtonStyle(prominent:true)
                        .disabled(text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                        .keyboardShortcut(.return,modifiers:.command).help("変更を反映（⌘Return）")
                }
                .editorButtonStyle()
                .controlSize(.large)
                .padding(12)
            }
            .toolbar(.hidden)
            #endif
            .labelStyle(.iconOnly)
            .confirmationDialog("このコメントを削除しますか？",isPresented:$confirmingDelete,titleVisibility:.visible) {
                Button("削除",role:.destructive,action:onDelete)
                Button("キャンセル",role:.cancel) {}
            }
        }
        .frame(minWidth:340,idealWidth:380,maxWidth:440,minHeight:430,idealHeight:460)
        .task { textFocused=true }
    }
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
