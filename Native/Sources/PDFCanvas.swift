import SwiftUI
import PDFKit

// Keep the draft alive until the popover binding reports an outside click.
// Dismissing a color picker or a font menu must not commit a partial edit.
final class AnnotationDraft: ObservableObject {
    static let red=Color(red:0.706,green:0.227,blue:0.259)
    let annotation:PDFAnnotation?
    let sourceWriting:WritingDirection
    let initialColor:Color
    @Published var text:String
    @Published var color:Color
    @Published var writing:WritingDirection
    @Published var font:CommentFont
    var isStrike:Bool { annotation?.isReviewStrike == true }

    init(annotation:PDFAnnotation?, source:WritingDirection) {
        self.annotation=annotation
        sourceWriting=source
        text=annotation?.contents ?? ""
        initialColor=annotation.map { Color($0.color.withAlphaComponent(1)) } ?? Self.red
        color=initialColor
        writing=source.commentDirection(for:annotation)
        font=annotation?.commentFont ?? UserDefaults.standard.string(forKey:"newCommentFont").flatMap(CommentFont.init(rawValue:)) ?? .textbook
    }
}

final class WorkspaceState: ObservableObject {
    @Published var pageIndex = 0
    @Published var showsMargins = false
    @Published var horizontal = false
    @Published var rightToLeft = false
    @Published var selectedBounds: CGRect?
    private(set) var selectedText: String?
    private(set) var selectedLines: [CGRect] = []
    @Published var forceRectangle = false
    @Published var selectionAnchor: CGRect?
    @Published var selectedKind: CommentAnchorKind = .text
    @Published var choosingRegion = false
    @Published var draggingRegion = false
    @Published var selectedWriting:WritingDirection = .unknown
    @Published private(set) var draft:AnnotationDraft?
    var active:PDFAnnotation? { draft?.annotation }
    var editing:Bool { draft != nil }
    struct Removal:Identifiable {
        let id=UUID()
        let annotation:PDFAnnotation
        let page:PDFPage
    }
    @Published var removal:Removal?
    @Published var rendered: A3Exporter.Rendered?
    @Published var editorAnchor = CGRect(x: 0, y: 0, width: 1, height: 1)
    @Published var error: String?
    var needsFit = true
    var pendingLocation: CGPoint?
    var focusedLocations: [Int:CGPoint] = [:]
    private var readingScale: CGFloat?
    var pendingScale: CGFloat?
    weak var pdfView: PDFView?
    weak var source: ReviewDocument?
    var sourcePageIndex: Int { rendered?.sheets[safe: pageIndex]?.sourcePage ?? 0 }

    func beginComment() {
        guard !editing, !draggingRegion else { return }
        if !choosingRegion, selectedBounds == nil, let view=pdfView, let selection=view.currentSelection {
            // The toolbar can be tapped before PDFKit's selection notification arrives.
            captureText(selection,in:view)
        }
        guard selectedBounds != nil else { startRegionSelection(); return }
        choosingRegion=false
        if let selectionAnchor {
            editorAnchor=selectionAnchor
            if let view=pdfView, !view.bounds.contains(selectionAnchor) {
                let visible=selectionAnchor.intersection(view.bounds)
                editorAnchor=visible.isEmpty ? CGRect(x:view.bounds.midX,y:view.bounds.midY,width:1,height:1) : visible
            }
        }
        else if let view=pdfView { editorAnchor=CGRect(x:view.bounds.midX,y:view.bounds.midY,width:1,height:1) }
        draft=AnnotationDraft(annotation:nil,source:selectedWriting)
    }

    func startRegionSelection() {
        guard !editing else { return }
        clearSelection()
        choosingRegion=true
        pdfView?.clearSelection()
    }

    // Hover and press must agree. Once pressed, keep the starting page and
    // tool even if the drag crosses a caption or the edge of the paper.
    func dragTarget(at point:CGPoint) -> (page:PDFPage, glyph:CGRect?)? {
        guard !editing, let view=pdfView, view.document === rendered?.pdf,
              let page=view.page(for:point,nearest:false),
              let index=view.document?.index(for:page),
              let sheet=rendered?.sheets[safe:index] else { return nil }
        let location=view.convert(point,to:page)
        guard sheet.target.contains(location) else { return nil }
        return (page, page.reviewGlyph(at:location)?.bounds(for:page))
    }

    func beginAreaDrag() {
        let explicit=choosingRegion
        clearSelection()
        choosingRegion=explicit
        draggingRegion=true
        pdfView?.clearSelection()
    }

    func dragArea(on page:PDFPage, from start:CGPoint, to end:CGPoint, finished:Bool) {
        guard draggingRegion, let view=pdfView, page.document === view.document else { return }
        let a=view.convert(start,to:page), b=view.convert(end,to:page)
        selectShape(in:view,on:page,from:a,to:b,point:false,finished:finished)
    }

    private func selectShape(in view:PDFView,on page:PDFPage,from a:CGPoint,to b:CGPoint,point:Bool,finished:Bool) {
        let radius=5/max(view.scaleFactor,0.01)
        let rect=point ? CGRect(x:a.x-radius,y:a.y-radius,width:radius*2,height:radius*2)
            : CGRect(x:min(a.x,b.x),y:min(a.y,b.y),width:max(0.1,abs(a.x-b.x)),height:max(0.1,abs(a.y-b.y)))
        draggingRegion = !finished
        captureRegion(view,page:page,rect:rect,kind:point ? .point : .area)
        if finished && selectedBounds != nil { beginComment() }
    }

    // The touch overlay and PDFView share local coordinates. Always use the
    // starting page, even if a drag crosses the gap to the next page.
    func selectRegion(from start:CGPoint, to end:CGPoint, finished:Bool) {
        guard choosingRegion, !editing, let view=pdfView,
              view.document === rendered?.pdf,
              let page=view.page(for:start,nearest:false),
              let index=view.document?.index(for:page),
              let sheet=rendered?.sheets[safe:index] else { return }
        let a=view.convert(start,to:page)
        guard sheet.target.contains(a) else { return }
        let b=view.convert(end,to:page)
        let point=hypot(end.x-start.x,end.y-start.y)<7
        if !point, !forceRectangle, let selection=page.reviewSelection(from:a,to:b),
           captureText(selection,in:view,detectWriting:finished) {
            draggingRegion = !finished
            view.setCurrentSelection(selection,animate:false)
            if finished { choosingRegion=false }
            return
        }
        if selectedKind == .text && !selectedLines.isEmpty { view.clearSelection() }
        selectShape(in:view,on:page,from:a,to:b,point:point,finished:finished)
    }

    @discardableResult
    func captureText(_ selection:PDFSelection,in view:PDFView,detectWriting:Bool=true) -> Bool {
        guard !editing, let document=view.document, document === rendered?.pdf,
              let page=selection.pages.first, page.document === document,
              let sheet=rendered?.sheets[safe:document.index(for:page)] else { return false }
        let inverse=sheet.transform.inverted()
        var lines:[CGRect]=[]
        var text:[String]=[]
        for line in selection.selectionsByLine() where line.pages.first === page {
            let box=line.bounds(for:page).intersection(sheet.target)
            guard !box.isEmpty, let part=line.string?.trimmingCharacters(in:.whitespacesAndNewlines),
                  !part.isEmpty else { continue }
            lines.append(box.applying(inverse))
            text.append(part)
        }
        guard !lines.isEmpty else { return false }
        let original=lines.reduce(CGRect.null) { $0.union($1) }
        pageIndex=document.index(for:page)
        selectedKind = .text
        selectedText=text.joined(separator:"\n")
        selectedLines=lines
        selectedBounds=original
        refreshSelectionAnchor(view)
        if detectWriting {
            selectedWriting=source?.pdf.page(at:sheet.sourcePage).map {
                WritingDirection.infer(page:$0,bounds:original)
            } ?? .unknown
        }
        return true
    }

    func captureRegion(_ view:PDFView,page:PDFPage,rect:CGRect,kind:CommentAnchorKind) {
        guard !editing, view.document === rendered?.pdf,
              let index=view.document?.index(for:page),let sheet=rendered?.sheets[safe:index] else { return }
        let clipped=rect.intersection(sheet.target)
        guard !clipped.isNull, clipped.width>0, clipped.height>0 else { return }
        pageIndex=index
        selectedKind=kind
        selectedLines=[]; selectedText=nil
        selectedBounds=clipped.applying(sheet.transform.inverted())
        selectedWriting = .horizontalLTR
        refreshSelectionAnchor(view)
    }

    func refreshSelectionAnchor(_ view:PDFView) {
        guard let rect=selectedBounds,let sheet=rendered?.sheets[safe:pageIndex],
              let page=view.document?.page(at:pageIndex) else { return }
        var anchor=view.convert(rect.applying(sheet.transform),from:page)
        #if os(macOS)
        if !view.isFlipped { anchor.origin.y=view.bounds.height-anchor.maxY }
        #endif
        selectionAnchor=anchor
    }
    func clearSelection() {
        if draggingRegion && selectedKind == .text { pdfView?.clearSelection() }
        selectedBounds=nil; selectedLines=[]; selectedText=nil
        selectionAnchor=nil; selectedWriting = .unknown
        forceRectangle=false
        selectedKind = .text; choosingRegion=false; draggingRegion=false
    }

    func strikeSelection() {
        guard !editing, selectedKind == .text, !selectedLines.isEmpty, let source,
              let page=source.pdf.page(at:sourcePageIndex) else { return }
        source.strike(on:page,lines:selectedLines,vertical:selectedWriting.vertical,
                      color:PlatformColor(AnnotationDraft.red),quote:selectedText)
        endEditing()
    }

    func commitEditing() {
        guard let draft else { return }
        defer { endEditing() }
        guard let source, let page=source.pdf.page(at:sourcePageIndex) else { return }
        if draft.isStrike {
            guard draft.color != draft.initialColor else { return }
        } else {
            guard !draft.text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { return }
            if let active, draft.text == active.contents, draft.color == draft.initialColor,
               draft.font == active.commentFont, draft.writing == draft.sourceWriting.commentDirection(for:active) { return }
        }
        let note=active ?? source.add(on:page,selection:selectedBounds,kind:selectedKind,lines:selectedLines,notify:false)
        if !draft.isStrike {
            note.contents=draft.text
            if active == nil, let selectedText {
                note.setValue(selectedText,forAnnotationKey:ReviewDocument.quoteKey)
            }
            note.setValue(draft.sourceWriting.rawValue,forAnnotationKey:ReviewDocument.writingKey)
            note.setValue(draft.writing.rawValue,forAnnotationKey:ReviewDocument.commentWritingKey)
            note.commentFont=draft.font
            if active == nil { UserDefaults.standard.set(draft.font.rawValue,forKey:"newCommentFont") }
        }
        if active == nil || draft.color != draft.initialColor { note.color=PlatformColor(draft.color) }
        note.modificationDate=Date()
        source.changed()
    }

    func deleteActive() {
        guard let active, let page=active.page else { return }
        removal=Removal(annotation:active,page:page)
        endEditing()
        page.removeAnnotation(active)
        source?.changed()
    }

    func undoDeletion() {
        guard let removal, let source, removal.page.document === source.pdf else { return }
        self.removal=nil
        removal.page.addAnnotation(removal.annotation)
        source.changed()
    }

    func endEditing() {
        draft=nil
        clearSelection()
        pdfView?.clearSelection()
    }

    // Prefer space outside the selection. A selection can extend past the viewport.
    func actionPosition(for anchor: CGRect, in size: CGSize) -> CGPoint? {
        Self.actionPosition(for:anchor,in:size) { rect in
            guard let view=pdfView, let page=view.document?.page(at:pageIndex) else { return false }
            var check=rect
            #if os(macOS)
            if !view.isFlipped { check.origin.y=view.bounds.height-check.maxY }
            #endif
            let box=view.convert(check,to:page)
            if page.reviewComment(at:box.center) != nil { return true }
            return !(page.selection(for:box)?.string ?? "").trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
        }
    }

    #if os(macOS)
    static let actionSide:CGFloat=36
    #else
    static let actionSide:CGFloat=44
    #endif
    static let actionSize=CGSize(width:actionSide*2+9,height:actionSide+8)

    static func actionPosition(for anchor: CGRect, in size: CGSize, occupied: (CGRect)->Bool = { _ in false }) -> CGPoint? {
        let visible=anchor.intersection(CGRect(origin:.zero,size:size))
        let dx=actionSize.width/2+4, dy=actionSize.height/2+4
        guard !visible.isEmpty, size.width>=2*dx, size.height>=2*dy else { return nil }
        let x=min(max(visible.maxX-dx,dx),size.width-dx)
        let y=min(max(visible.midY,dy),size.height-dy)
        let candidates=[
            CGPoint(x:visible.maxX+dx,y:y),
            CGPoint(x:x,y:visible.minY-dy),
            CGPoint(x:x,y:visible.maxY+dy),
            CGPoint(x:visible.minX-dx,y:y)
        ].filter { $0.x>=dx && $0.x<=size.width-dx && $0.y>=dy && $0.y<=size.height-dy }
        let free=candidates.first { point in
            !occupied(CGRect(x:point.x-actionSize.width/2,y:point.y-actionSize.height/2,
                             width:actionSize.width,height:actionSize.height))
        }
        return free ?? candidates.first ?? CGPoint(x:x,y:size.height-dy)
    }

    private func locationInSource() -> (page:Int,point:CGPoint)? {
        guard let view=pdfView,view.document === rendered?.pdf,
              let destination=view.currentDestination,let page=destination.page,
              let index=view.document?.index(for:page),let sheet=rendered?.sheets[safe:index] else { return nil }
        let point=destination.point
        guard point.x.isFinite,point.y.isFinite else { return nil }
        let clipped=CGPoint(x:min(max(point.x,sheet.target.minX),sheet.target.maxX),
                            y:min(max(point.y,sheet.target.minY),sheet.target.maxY))
        return (sheet.sourcePage,clipped.applying(sheet.transform.inverted()))
    }

    func fitPage() {
        guard let view=pdfView, let page=view.currentPage else { return }
        Self.fit(view,page:page,margins:showsMargins)
    }

    static func fit(_ view:PDFView,page:PDFPage,margins:Bool,scale:CGFloat?=nil) {
        let bounds=page.bounds(for:.cropBox)
        let width=max(0.1,(view.bounds.width-24)/bounds.width)
        let height=max(0.1,(view.bounds.height-24)/bounds.height)
        view.autoScales=false
        view.scaleFactor=scale ?? (margins ? min(width,height) : width)
    }

    func toggleMargins() {
        guard !editing,let source else { return }
        let location=locationInSource()
        if !showsMargins {
            focusedLocations.removeAll()
            if let location { focusedLocations[location.page]=location.point }
            readingScale=pdfView?.scaleFactor
        } else {
            pendingScale=readingScale
            readingScale=nil
        }
        let restore=showsMargins ? focusedLocations[location?.page ?? sourcePageIndex] : nil
        clearSelection()
        showsMargins.toggle()
        needsFit=true
        rebuild(source)
        // A whole-sheet overview cannot retain a scroll offset itself. Keep the
        // reading position separately, so returning to the original restores it.
        if let restore { pendingLocation=restore }
    }

    func rebuild(_ document: ReviewDocument) {
        var originalPage=rendered == nil ? (document.restoredPage ?? 0) : sourcePageIndex
        if let location=locationInSource() {
            originalPage=location.page
            pendingLocation=location.point
        }
        source = document
        horizontal = document.pdf.page(at:0)?.isReviewLandscape ?? false
        do {
            let next=try showsMargins ? A3Exporter.render(document,embedding:false) : A3Exporter.renderOriginal(document)
            let nextIndex=next.sheets.firstIndex { $0.sourcePage == originalPage } ?? 0
            if let old=rendered?.sheets[safe:pageIndex],let new=next.sheets[safe:nextIndex],old.target.size != new.target.size {
                needsFit=true
            }
            pageIndex=nextIndex
            rendered=next
        } catch { self.error = error.localizedDescription }
    }
    func go(_ index: Int) {
        guard let page = rendered?.pdf.page(at: index) else { return }
        pageIndex = index; clearSelection()
        pdfView?.go(to: page)
    }
    func hit(_ note: PDFAnnotation) {
        guard !editing, let source, let p = note.value(forAnnotationKey: A3Exporter.sourcePageKey) as? Int,
              p >= 0, p < source.pdf.pageCount,
              let page = source.pdf.page(at: p), let a=note.sourceIndex(in:page) else { return }
        if let view=pdfView, let displayedPage=note.page {
            if let index=view.document?.index(for:displayedPage) { pageIndex=index }
            var rect=view.convert(note.bounds, from:displayedPage)
            #if os(macOS)
            if !view.isFlipped { rect.origin.y=view.bounds.height-rect.maxY }
            #endif
            editorAnchor=rect
        }
        selectedLines=[]; selectedText=nil
        let active=page.annotations[a]
        selectedKind=CommentAnchorKind(rawValue:active.value(forAnnotationKey:ReviewDocument.anchorKindKey) as? String ?? "text") ?? .text
        selectedBounds=active.bounds
        if let view=pdfView, let sheet=rendered?.sheets[safe:pageIndex],let displayedPage=view.document?.page(at:pageIndex) {
            var rect=view.convert(active.bounds.applying(sheet.transform),from:displayedPage)
            #if os(macOS)
            if !view.isFlipped { rect.origin.y=view.bounds.height-rect.maxY }
            #endif
            selectionAnchor=rect
        }
        choosingRegion=false
        draft=AnnotationDraft(annotation:active,source:source.sourceWriting(of:active,on:page))
    }
}

extension PDFPage {
    // PDFKit can return the nearest character even in the whitespace around a
    // slide. Only a drag beginning on an actual glyph should snap to text.
    func reviewGlyph(at point:CGPoint) -> PDFSelection? {
        let index=characterIndex(at:point)
        guard index >= 0, index < numberOfCharacters else { return nil }
        let box=characterBounds(at:index)
        guard box.contains(point), let hit=selection(for:box.insetBy(dx:-1,dy:-1)),
              hit.numberOfTextRanges(on:self)>0,
              !(hit.string ?? "").trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { return nil }
        return hit
    }
    func reviewSelection(from start:CGPoint,to end:CGPoint) -> PDFSelection? {
        // Character indices can omit inferred line breaks. Get the text
        // ranges from the glyphs themselves before combining the endpoints.
        guard let first=reviewGlyph(at:start) else { return nil }
        if let last=reviewGlyph(at:end) {
            return selection(for:NSUnionRange(first.range(at:0,on:self),last.range(at:0,on:self)))
        }
        if let rest=selection(from:start,to:end) { first.add(rest) }
        return first
    }

    func reviewComment(at point:CGPoint) -> PDFAnnotation? {
        annotations.filter {
            $0.value(forAnnotationKey:A3Exporter.sourceIndexKey) != nil && $0.bounds.contains(point) && (!$0.isReviewStrike || $0.reviewLines.contains { $0.contains(point) })
        }.min { $0.bounds.width * $0.bounds.height < $1.bounds.width * $1.bounds.height }
    }
}

extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

final class PDFCoordinator: NSObject {
    let state: WorkspaceState
    var tokens: [NSObjectProtocol] = []
    #if os(iOS)
    private var areaStart: (page:PDFPage, point:CGPoint)?
    #endif
    init(state: WorkspaceState) { self.state = state }
    func connect(_ view: ReviewPDFView) {
        state.pdfView = view
        view.onHit = { [weak self] annotation in self?.state.hit(annotation) }
        tokens.append(NotificationCenter.default.addObserver(forName: .PDFViewPageChanged, object: view, queue: .main) { [weak self, weak view] _ in
            DispatchQueue.main.async {
                guard let self, let view, view.document === self.state.rendered?.pdf,
                      let page=view.currentPage, let index=view.document?.index(for:page) else { return }
                if self.state.pageIndex != index && !self.state.editing {
                    self.state.clearSelection()
                }
                if !self.state.editing { self.state.pageIndex=index }
            }
        })
        #if os(macOS)
        view.workspace=state
        view.onAddComment = { [weak self, weak view] in
            guard let self, let view else { return }
            self.captureSelection(view)
            guard self.state.selectedBounds != nil else { return }
            self.state.beginComment()
        }
        tokens.append(NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object:nil, queue:.main) { [weak self, weak view] event in
            guard let view, let clip=event.object as? NSClipView, clip.isDescendant(of:view) else { return }
            DispatchQueue.main.async { self?.captureSelection(view) }
        })
        #else
        view.installPointer(delegate:self)
        view.onCommentSelection = { [weak self,weak view] selection,strike in
            guard let state=self?.state,let view,!state.choosingRegion,
                  state.captureText(selection,in:view) else { return }
            if strike { state.strikeSelection() } else { state.beginComment() }
        }
        #endif
        for name in [Notification.Name.PDFViewSelectionChanged, .PDFViewScaleChanged] {
            tokens.append(NotificationCenter.default.addObserver(forName:name, object:view, queue:.main) { [weak self, weak view] _ in
                DispatchQueue.main.async {
                    guard let view else { return }
                    self?.captureSelection(view)
                }
            })
        }
    }
    func captureSelection(_ view: ReviewPDFView) {
        guard !state.editing, !state.choosingRegion, !state.draggingRegion,
              view.document === state.rendered?.pdf else { return }
        if let selection=view.currentSelection, state.captureText(selection,in:view) { return }
        if state.selectedKind != .text {
            state.refreshSelectionAnchor(view)
        } else if state.selectedBounds != nil {
            state.clearSelection()
        }
    }
    deinit { tokens.forEach(NotificationCenter.default.removeObserver) }
}

#if os(macOS)
final class ReviewPDFView: PDFView {
    var onHit: ((PDFAnnotation) -> Void)?
    var onAddComment: (() -> Void)?
    override func menu(for event:NSEvent) -> NSMenu? {
        let menu=super.menu(for:event) ?? NSMenu()
        if !(currentSelection?.string ?? "").trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
            let item=NSMenuItem(title:"選択部分にコメントを追加",action:#selector(addSelectionComment),keyEquivalent:"")
            item.target=self
            item.image=NSImage(systemSymbolName:"plus.bubble",accessibilityDescription:nil)
            menu.insertItem(.separator(),at:0)
            let strike=NSMenuItem(title:"取り消し線",action:#selector(strikeSelectedText),keyEquivalent:"")
            strike.target=self
            strike.image=NSImage(systemSymbolName:"strikethrough",accessibilityDescription:nil)
            menu.insertItem(strike,at:0)
            menu.insertItem(item,at:0)
        }
        return menu
    }
    @objc private func strikeSelectedText() {
        guard let selection=currentSelection, let workspace, workspace.captureText(selection,in:self) else { return }
        workspace.strikeSelection()
    }
    @objc private func addSelectionComment() { onAddComment?() }
    var choosingRegion=false
    weak var workspace:WorkspaceState?
    weak var selectionButton:NSView?
    private var down: CGPoint?
    private var regionPage: PDFPage?
    private var regionWasExplicit=false
    private var didDrag=false
    private var monitor: Any?
    override func resetCursorRects() {
        super.resetCursorRects()
        if choosingRegion { addCursorRect(bounds,cursor:.crosshair) }
    }
    override func setCursorFor(_ area:PDFAreaOfInterest) {
        guard let window, let cursor=reviewCursor(at:convert(window.mouseLocationOutsideOfEventStream,from:nil)) else {
            super.setCursorFor(area)
            return
        }
        cursor.set()
    }

    private func overSelectionButton(_ point:CGPoint) -> Bool {
        guard let button=selectionButton, button.window === window, button.superview != nil,
              !button.isHiddenOrHasHiddenAncestor else { return false }
        return button.bounds.intersection(button.visibleRect).contains(button.convert(point,from:self))
    }

    func reviewCursor(at point:CGPoint) -> NSCursor? {
        // PDFKit may update the cursor beneath the floating SwiftUI button.
        if overSelectionButton(point) { return .pointingHand }
        guard let target=workspace?.dragTarget(at:point) else { return nil }
        return choosingRegion || regionPage != nil || target.glyph == nil ? .crosshair : .iBeam
    }
    func installTap() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown,.leftMouseDragged,.leftMouseUp,.keyDown]) { [weak self] event in
            guard let self,event.window === self.window,let state=self.workspace,!state.editing else { return event }
            if event.type == .keyDown {
                if event.keyCode == 53 {
                    self.regionPage=nil;self.down=nil;state.clearSelection()
                    self.clearSelection()
                }
                return event
            }
            if event.type == .leftMouseDown {
                self.down=nil; self.regionPage=nil
                // hitTest expects the superview's coordinates. The SwiftUI
                // content view can be flipped relative to the window.
                guard let content=self.window?.contentView,
                      let hit=content.hitTest(content.superview?.convert(event.locationInWindow,from:nil) ?? event.locationInWindow),
                      !(hit is NSScroller), hit === self || hit.isDescendant(of:self) else { return event }
            }
            let point=self.convert(event.locationInWindow,from:nil)
            return self.handlePointer(event.type,at:point) ? nil : event
        }
    }

    // Return true only when the rectangle tool owns the gesture. Pass text
    // drags through to PDFKit for its native selection and contextual menu.
    func handlePointer(_ type:NSEvent.EventType, at point:CGPoint) -> Bool {
        guard let state=workspace, !state.editing else { return false }
        if type == .leftMouseDown {
            if overSelectionButton(point) { return false }
            down=point; didDrag=false; regionPage=nil
            guard bounds.contains(point), let target=state.dragTarget(at:point) else { return false }
            if choosingRegion || target.glyph == nil {
                regionPage=target.page; regionWasExplicit=choosingRegion
                state.beginAreaDrag()
                return true
            }
            state.clearSelection()
            return false
        }
        guard let start=down else { return false }
        if let page=regionPage {
            if type == .leftMouseDragged {
                if hypot(point.x-start.x,point.y-start.y)>6 {
                    didDrag=true
                    state.dragArea(on:page,from:start,to:point,finished:false)
                }
                return true
            }
            if type == .leftMouseUp {
                regionPage=nil; down=nil
                if didDrag || hypot(point.x-start.x,point.y-start.y)>6 {
                    state.dragArea(on:page,from:start,to:point,finished:true)
                } else {
                    state.draggingRegion=false
                    if regionWasExplicit {
                        let p=convert(point,to:page),size=8/max(scaleFactor,0.01)
                        state.captureRegion(self,page:page,rect:CGRect(x:p.x-size/2,y:p.y-size/2,width:size,height:size),kind:.point)
                        if state.selectedBounds != nil { state.beginComment() }
                    } else if let note=page.reviewComment(at:convert(point,to:page)) { onHit?(note) }
                }
                return true
            }
        }
        guard type == .leftMouseUp else { return false }
        down=nil
        if hypot(point.x-start.x,point.y-start.y)<4, bounds.contains(point),
           let page=page(for:point,nearest:false), let note=page.reviewComment(at:convert(point,to:page)) {
            DispatchQueue.main.async { [weak self] in self?.onHit?(note) }
        }
        return false
    }
    deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
}
#else
extension PDFCoordinator: UIPointerInteractionDelegate, UIGestureRecognizerDelegate {
    func pointerInteraction(_ interaction:UIPointerInteraction, regionFor request:UIPointerRegionRequest,
                            defaultRegion:UIPointerRegion) -> UIPointerRegion? {
        guard !state.choosingRegion, !state.draggingRegion,
              let target=state.dragTarget(at:request.location), let box=target.glyph,
              let view=state.pdfView else { return nil }
        return UIPointerRegion(rect:view.convert(box,from:target.page))
    }

    func pointerInteraction(_ interaction:UIPointerInteraction, styleFor region:UIPointerRegion) -> UIPointerStyle? {
        UIPointerStyle(shape:.verticalBeam(length:min(24,region.rect.height)))
    }

    func gestureRecognizer(_ gestureRecognizer:UIGestureRecognizer, shouldReceive touch:UITouch) -> Bool {
        guard !state.choosingRegion, !state.draggingRegion, !state.editing, let view=state.pdfView else { return false }
        let point=touch.location(in:view)
        if gestureRecognizer is UITapGestureRecognizer {
            guard let page=view.page(for:point,nearest:false) else { return false }
            return page.reviewComment(at:view.convert(point,to:page)) != nil
        }
        guard let target=state.dragTarget(at:point), target.glyph == nil else { return false }
        areaStart=(target.page,point)
        return true
    }

    func gestureRecognizer(_ gestureRecognizer:UIGestureRecognizer,
                           shouldBeRequiredToFailBy other:UIGestureRecognizer) -> Bool {
        // A tap on our annotation should open just one editor. Let PDFKit
        // keep its selection menu on ordinary text and all its other gestures.
        if gestureRecognizer is UITapGestureRecognizer {
            return (other as? UITapGestureRecognizer)?.numberOfTapsRequired == 1
        }
        return other is UIPanGestureRecognizer || other is UILongPressGestureRecognizer
    }

    @objc func dragFigure(_ pan:UIPanGestureRecognizer) {
        guard let start=areaStart, let view=state.pdfView else { return }
        switch pan.state {
        case .began, .changed, .ended:
            guard start.page.document === view.document, !state.editing, !state.choosingRegion else { return }
            if pan.state == .began { state.beginAreaDrag() }
            state.dragArea(on:start.page,from:start.point,to:pan.location(in:view),finished:pan.state == .ended)
            if pan.state == .ended { areaStart=nil }
        case .failed, .cancelled:
            areaStart=nil
            if state.draggingRegion && !state.choosingRegion { state.clearSelection() }
        default: break
        }
    }
}

final class ReviewPDFView: PDFView {
    var onHit: ((PDFAnnotation) -> Void)?
    var onCommentSelection: ((PDFSelection,Bool) -> Void)?

    override func buildMenu(with builder: UIMenuBuilder) {
        super.buildMenu(with:builder)
        guard builder.system == .context, let selection=currentSelection?.copy() as? PDFSelection,
              !(selection.string ?? "").trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { return }
        let add=UIAction(title:"コメントを追加",image:UIImage(systemName:"plus.bubble")) { [weak self] _ in
            self?.onCommentSelection?(selection,false)
        }
        let strike=UIAction(title:"取り消し線",image:UIImage(systemName:"strikethrough")) { [weak self] _ in
            self?.onCommentSelection?(selection,true)
        }
        builder.insertChild(UIMenu(options:.displayInline,children:[add,strike]),atStartOfMenu:.root)
    }

    private var textPointer:UIPointerInteraction?
    func installPointer(delegate:PDFCoordinator) {
        let pointer=UIPointerInteraction(delegate:delegate)
        textPointer=pointer
        addInteraction(pointer)
        let pan=UIPanGestureRecognizer(target:delegate,action:#selector(PDFCoordinator.dragFigure(_:)))
        pan.delegate=delegate
        pan.maximumNumberOfTouches=1
        pan.allowedScrollTypesMask=[]
        pan.allowedTouchTypes=[UITouch.TouchType.indirectPointer.rawValue, UITouch.TouchType.pencil.rawValue] as [NSNumber]
        #if IPAD_UI_FIXTURE && targetEnvironment(simulator)
        // XCUITest emits direct touches, even for a simulated pointer drag.
        if ProcessInfo.processInfo.arguments.contains("-testPointerDrag") {
            pan.allowedTouchTypes=[NSNumber(value:UITouch.TouchType.direct.rawValue)]
        }
        #endif
        addGestureRecognizer(pan)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // Replace PDFKit's page-wide beam with the glyph-specific interaction.
        useSystemPointer(in:self)
    }

    private func useSystemPointer(in view:UIView) {
        guard !(view is UIControl), !(view is UITextView) else { return }
        for case let pointer as UIPointerInteraction in view.interactions where pointer !== textPointer && pointer.isEnabled {
            pointer.isEnabled=false
        }
        for child in view.subviews { useSystemPointer(in:child) }
    }

    func installTap(delegate:PDFCoordinator) {
        let tap = UITapGestureRecognizer(target:self,action:#selector(hitComment(_:)))
        tap.delegate=delegate
        addGestureRecognizer(tap)
    }
    @objc func hitComment(_ recognizer: UITapGestureRecognizer) {
        let point = recognizer.location(in: self)
        guard let page = page(for: point, nearest: false),
              let note = page.reviewComment(at:convert(point,to:page)) else { return }
        onHit?(note)
    }
}
#endif

func configure(_ view: ReviewPDFView, coordinator: PDFCoordinator) {
    view.autoScales = true
    view.displayMode = .singlePageContinuous
    view.displayDirection = .vertical
    view.displaysPageBreaks = true
    #if os(macOS)
    view.backgroundColor = .windowBackgroundColor
    view.installTap()
    #else
    view.backgroundColor = .secondarySystemBackground
    view.installTap(delegate:coordinator)
    #endif
    coordinator.connect(view)
}
func update(_ view: ReviewPDFView, state: WorkspaceState) {
    #if os(macOS)
    if view.choosingRegion != state.choosingRegion {
        view.choosingRegion=state.choosingRegion
        view.window?.invalidateCursorRects(for:view)
    }
    #endif
    let scale = view.scaleFactor
    let direction:PDFDisplayDirection = state.horizontal ? .horizontal : .vertical
    let rtl=state.horizontal && state.rightToLeft
    let layoutChanged=view.displayDirection != direction || view.displaysRTL != rtl
    if layoutChanged {
        if view.document != nil { view.autoScales=false }
        view.displayDirection=direction
        view.displaysRTL=rtl
        if let page=view.document?.page(at:state.pageIndex) { view.go(to:page) }
    }
    guard view.document !== state.rendered?.pdf else { return }
    let first = view.document == nil
    view.document = state.rendered?.pdf
    if let page = state.rendered?.pdf.page(at: state.pageIndex) { view.go(to: page) }
    if !first { view.scaleFactor = scale }
    let fit=state.needsFit, location=state.pendingLocation, margins=state.showsMargins
    let resumeScale=state.pendingScale
    state.needsFit=false;state.pendingLocation=nil;state.pendingScale=nil
    guard let rendered=state.rendered else { return }
    let index=state.pageIndex
    DispatchQueue.main.async { [weak view] in
        guard let view,view.document === rendered.pdf,
              let page=rendered.pdf.page(at:index),let sheet=rendered.sheets[safe:index] else { return }
        if fit && view.bounds.width > 100 {
            WorkspaceState.fit(view,page:page,margins:margins,scale:resumeScale)
        }
        // A source destination starts inside the paper. Applying it at overview
        // scale would scroll the leading margin out of view, even after edits.
        let paper=view.convert(page.bounds(for:.cropBox),from:page)
        if margins && paper.width <= view.bounds.width && paper.height <= view.bounds.height {
            view.go(to:page)
        } else if let location {
            view.go(to:PDFDestination(page:page,at:location.applying(sheet.transform)))
        } else {
            let bounds=page.bounds(for:.cropBox)
            view.go(to:PDFDestination(page:page,at:CGPoint(x:bounds.minX,y:bounds.maxY)))
        }
    }
}
#if os(macOS)
struct PDFCanvas: NSViewRepresentable {
    @ObservedObject var state: WorkspaceState
    func makeCoordinator() -> PDFCoordinator { PDFCoordinator(state: state) }
    func makeNSView(context: Context) -> ReviewPDFView {
        let view = ReviewPDFView(); configure(view, coordinator: context.coordinator); return view
    }
    func updateNSView(_ view: ReviewPDFView, context: Context) { update(view, state: state) }
}
#else
struct PDFCanvas: UIViewRepresentable {
    @ObservedObject var state: WorkspaceState
    func makeCoordinator() -> PDFCoordinator { PDFCoordinator(state: state) }
    func makeUIView(context: Context) -> ReviewPDFView {
        let view = ReviewPDFView(); configure(view, coordinator: context.coordinator); return view
    }
    func updateUIView(_ view: ReviewPDFView, context: Context) { update(view, state: state) }
}
#endif
