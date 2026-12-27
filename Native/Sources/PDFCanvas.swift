import SwiftUI
import PDFKit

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
    @Published var active: PDFAnnotation?
    @Published var rendered: A3Exporter.Rendered?
    @Published var editing = false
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
        active=nil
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
        editing=true
    }

    func startRegionSelection() {
        guard !editing else { return }
        clearSelection()
        choosingRegion=true
        pdfView?.clearSelection()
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
            if finished { beginComment() }
            return
        }
        if selectedKind == .text && !selectedLines.isEmpty { view.clearSelection() }
        let radius=5/max(view.scaleFactor,0.01)
        let rect=point ? CGRect(x:a.x-radius,y:a.y-radius,width:radius*2,height:radius*2)
            : CGRect(x:min(a.x,b.x),y:min(a.y,b.y),width:max(0.1,abs(a.x-b.x)),height:max(0.1,abs(a.y-b.y)))
        draggingRegion = !finished
        captureRegion(view,page:page,rect:rect,kind:point ? .point : .area)
        if finished && selectedBounds != nil { beginComment() }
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

    func endEditing() {
        editing=false
        active=nil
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

    static func actionPosition(for anchor: CGRect, in size: CGSize, occupied: (CGRect)->Bool = { _ in false }) -> CGPoint? {
        let visible = anchor.intersection(CGRect(origin:.zero,size:size))
        let inset: CGFloat = 26
        guard !visible.isEmpty, size.width >= inset*2, size.height >= inset*2 else { return nil }
        let x = min(max(visible.maxX-inset, inset), size.width-inset)
        let y = min(max(visible.midY,inset),size.height-inset)
        let safe=CGRect(origin:.zero,size:size).insetBy(dx:inset-1,dy:inset-1)
        let candidates=[
            CGPoint(x:visible.maxX+inset,y:y),
            CGPoint(x:x,y:visible.minY-inset),
            CGPoint(x:x,y:visible.maxY+inset),
            CGPoint(x:visible.minX-inset,y:y)
        ].filter { safe.contains($0) }
        let free=candidates.first { point in
            !occupied(CGRect(x:point.x-20,y:point.y-20,width:40,height:40))
        }
        return free ?? candidates.first ?? CGPoint(x:x,y:size.height-inset)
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
        var originalPage=sourcePageIndex
        if let location=locationInSource() {
            originalPage=location.page
            pendingLocation=location.point
        }
        source = document
        if let first=document.pdf.page(at:0) {
            let bounds=first.bounds(for:.cropBox)
            let rotated=abs(first.rotation % 180) == 90
            horizontal = rotated ? bounds.height > bounds.width : bounds.width > bounds.height
        }
        do {
            let next=try showsMargins ? A3Exporter.render(document) : A3Exporter.renderOriginal(document)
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
        guard let p = note.value(forAnnotationKey: A3Exporter.sourcePageKey) as? Int,
              let a = note.value(forAnnotationKey: A3Exporter.sourceIndexKey) as? Int,
              let page = source?.pdf.page(at: p), page.annotations.indices.contains(a) else { return }
        if let view=pdfView, let displayedPage=note.page {
            if let index=view.document?.index(for:displayedPage) { pageIndex=index }
            var rect=view.convert(note.bounds, from:displayedPage)
            #if os(macOS)
            if !view.isFlipped { rect.origin.y=view.bounds.height-rect.maxY }
            #endif
            editorAnchor=rect
        }
        selectedLines=[]; selectedText=nil
        active = page.annotations[a]
        selectedKind=CommentAnchorKind(rawValue:active?.value(forAnnotationKey:ReviewDocument.anchorKindKey) as? String ?? "text") ?? .text
        selectedBounds=active?.bounds
        if let view=pdfView, let sheet=rendered?.sheets[safe:pageIndex],let displayedPage=view.document?.page(at:pageIndex),let active {
            var rect=view.convert(active.bounds.applying(sheet.transform),from:displayedPage)
            #if os(macOS)
            if !view.isFlipped { rect.origin.y=view.bounds.height-rect.maxY }
            #endif
            selectionAnchor=rect
        }
        choosingRegion=false; editing = true
    }
}

extension PDFPage {
    // PDFKit can return the nearest character even in the whitespace around a
    // slide. Only a drag beginning on an actual glyph should snap to text.
    func reviewSelection(from start:CGPoint,to end:CGPoint) -> PDFSelection? {
        // Character indices can omit inferred line breaks. Get the text
        // ranges from the glyphs themselves before combining the endpoints.
        func glyph(at point:CGPoint) -> PDFSelection? {
            let index=characterIndex(at:point)
            guard index >= 0, index < numberOfCharacters else { return nil }
            let box=characterBounds(at:index)
            guard box.contains(point), let hit=selection(for:box.insetBy(dx:-1,dy:-1)),
                  hit.numberOfTextRanges(on:self)>0,
                  !(hit.string ?? "").trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { return nil }
            return hit
        }
        guard let first=glyph(at:start) else { return nil }
        if let last=glyph(at:end) {
            return selection(for:NSUnionRange(first.range(at:0,on:self),last.range(at:0,on:self)))
        }
        if let rest=selection(from:start,to:end) { first.add(rest) }
        return first
    }

    func reviewComment(at point:CGPoint) -> PDFAnnotation? {
        annotations.filter {
            $0.value(forAnnotationKey:A3Exporter.sourceIndexKey) != nil && $0.bounds.contains(point)
        }.min { $0.bounds.width * $0.bounds.height < $1.bounds.width * $1.bounds.height }
    }
}

extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

final class PDFCoordinator: NSObject {
    let state: WorkspaceState
    var tokens: [NSObjectProtocol] = []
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
        view.sourceBounds = { [weak self, weak view] page in
            guard let self,let view,let index=view.document?.index(for:page) else { return nil }
            return self.state.rendered?.sheets[safe:index]?.target
        }
        view.onRegion = { [weak self, weak view] page,rect,kind,open in
            guard let self,let view else { return }
            self.state.captureRegion(view,page:page,rect:rect,kind:kind)
            if open && self.state.selectedBounds != nil { self.state.beginComment() }
        }
        view.onCancelRegion = { [weak self] in self?.state.clearSelection() }
        view.onBeginRegion = { [weak self] in
            guard let state=self?.state else { return }
            let mode=state.choosingRegion
            state.clearSelection(); state.choosingRegion=mode; state.draggingRegion=true
        }
        view.onEndRegion = { [weak self] in self?.state.draggingRegion=false }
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
        view.onCommentSelection = { [weak self,weak view] selection in
            guard let state=self?.state,let view,!state.choosingRegion,
                  state.captureText(selection,in:view) else { return }
            state.beginComment()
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
            menu.insertItem(item,at:0)
        }
        return menu
    }
    @objc private func addSelectionComment() { onAddComment?() }
    var choosingRegion=false
    var editingAnnotation=false
    var sourceBounds: ((PDFPage)->CGRect?)?
    var onRegion: ((PDFPage,CGRect,CommentAnchorKind,Bool)->Void)?
    var onCancelRegion: (() -> Void)?
    var onBeginRegion: (() -> Void)?
    var onEndRegion: (() -> Void)?
    private var down: CGPoint?
    private var regionPage: PDFPage?
    private var regionWasExplicit=false
    private var didDrag=false
    private var monitor: Any?
    override func resetCursorRects() {
        super.resetCursorRects()
        if choosingRegion { addCursorRect(bounds,cursor:.crosshair) }
    }
    private func isText(at point:CGPoint,on page:PDFPage)->Bool {
        let index=page.characterIndex(at:convert(point,to:page))
        guard index >= 0,index < page.numberOfCharacters else { return false }
        let glyph=convert(page.characterBounds(at:index),from:page).insetBy(dx:-3,dy:-3)
        return glyph.contains(point)
    }
    private func regionRect(from start:CGPoint,to end:CGPoint,on page:PDFPage)->CGRect {
        let a=convert(start,to:page),b=convert(end,to:page)
        return CGRect(x:min(a.x,b.x),y:min(a.y,b.y),width:max(0.1,abs(a.x-b.x)),height:max(0.1,abs(a.y-b.y)))
    }
    func installTap() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown,.leftMouseDragged,.leftMouseUp,.keyDown]) { [weak self] event in
            guard let self,event.window === self.window,!self.editingAnnotation else { return event }
            if event.type == .keyDown {
                if event.keyCode == 53 {
                    self.regionPage=nil;self.down=nil;self.onCancelRegion?()
                    self.clearSelection()
                }
                return event
            }
            let point=self.convert(event.locationInWindow,from:nil)
            if event.type == .leftMouseDown {
                self.down=nil;self.didDrag=false;self.regionPage=nil
                guard let content=self.window?.contentView,
                      let hit=content.hitTest(content.convert(event.locationInWindow,from:nil)),
                      hit === self || hit.isDescendant(of:self) else { return event }
                self.down=point
                guard self.bounds.contains(point),let page=self.page(for:point,nearest:false),
                      let target=self.sourceBounds?(page),target.contains(self.convert(point,to:page)) else { return event }
                if self.choosingRegion || !self.isText(at:point,on:page) {
                    self.regionPage=page;self.regionWasExplicit=self.choosingRegion
                    self.onBeginRegion?()
                    self.choosingRegion=self.regionWasExplicit
                    self.clearSelection()
                    return nil
                }
                self.onCancelRegion?()
                return event
            }
            if let start=self.down,let page=self.regionPage {
                if event.type == .leftMouseDragged {
                    if hypot(point.x-start.x,point.y-start.y)>6 {
                        self.didDrag=true
                        self.onRegion?(page,self.regionRect(from:start,to:point,on:page),.area,false)
                    }
                    return nil
                }
                if event.type == .leftMouseUp {
                    self.regionPage=nil;self.down=nil
                    self.onEndRegion?()
                    if self.didDrag {
                        self.onRegion?(page,self.regionRect(from:start,to:point,on:page),.area,self.regionWasExplicit)
                    } else if self.regionWasExplicit {
                        let p=self.convert(point,to:page),size=8/max(self.scaleFactor,0.01)
                        self.onRegion?(page,CGRect(x:p.x-size/2,y:p.y-size/2,width:size,height:size),.point,true)
                    } else if let note=page.reviewComment(at:self.convert(point,to:page)) { self.onHit?(note) }
                    return nil
                }
            }
            guard event.type == .leftMouseUp,let start=self.down,hypot(point.x-start.x,point.y-start.y)<4,
                  self.bounds.contains(point),let page=self.page(for:point,nearest:false),
                  let note=page.reviewComment(at:self.convert(point,to:page)) else { return event }
            DispatchQueue.main.async { [weak self] in self?.onHit?(note) }
            return event
        }
    }
    deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
}
#else
final class ReviewPDFView: PDFView {
    var onHit: ((PDFAnnotation) -> Void)?
    var onCommentSelection: ((PDFSelection) -> Void)?

    override func buildMenu(with builder: UIMenuBuilder) {
        super.buildMenu(with:builder)
        guard builder.system == .context, let selection=currentSelection?.copy() as? PDFSelection,
              !(selection.string ?? "").trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { return }
        let add=UIAction(title:"コメントを追加",image:UIImage(systemName:"plus.bubble")) { [weak self] _ in
            self?.onCommentSelection?(selection)
        }
        builder.insertChild(UIMenu(options:.displayInline,children:[add]),atStartOfMenu:.root)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // PDFKit can apply its text beam across an entire page. Keep the system
        // pointer on the paper, leaving input fields and toolbar controls alone.
        useSystemPointer(in:self)
    }

    private func useSystemPointer(in view:UIView) {
        guard !(view is UIControl), !(view is UITextView) else { return }
        for case let pointer as UIPointerInteraction in view.interactions where pointer.isEnabled {
            pointer.isEnabled=false
        }
        for child in view.subviews { useSystemPointer(in:child) }
    }

    func installTap() {
        let tap = UITapGestureRecognizer(target: self, action: #selector(hitComment(_:)))
        tap.cancelsTouchesInView = false; tap.delegate = self; addGestureRecognizer(tap)
    }
    override func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool { true }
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
    view.installTap()
    #endif
    coordinator.connect(view)
}
func update(_ view: ReviewPDFView, state: WorkspaceState) {
    #if os(macOS)
    view.editingAnnotation=state.editing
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
        if let location {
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
