import SwiftUI
import PDFKit

final class WorkspaceState: ObservableObject {
    @Published var pageIndex = 0
    @Published var horizontal = false
    @Published var rightToLeft = false
    @Published var selectedBounds: CGRect?
    @Published var selectionAnchor: CGRect?
    @Published var selectedWriting:WritingDirection = .unknown
    @Published var active: PDFAnnotation?
    @Published var rendered: A3Exporter.Rendered?
    @Published var editing = false
    @Published var editorAnchor = CGRect(x: 0, y: 0, width: 1, height: 1)
    @Published var error: String?
    weak var pdfView: PDFView?
    weak var source: ReviewDocument?
    var sourcePageIndex: Int { rendered?.sheets[safe: pageIndex]?.sourcePage ?? 0 }

    func beginComment() {
        active=nil
        if let selectionAnchor { editorAnchor=selectionAnchor }
        else if let view=pdfView { editorAnchor=CGRect(x:view.bounds.midX,y:view.bounds.midY,width:1,height:1) }
        editing=true
    }

    func rebuild(_ document: ReviewDocument) {
        source = document
        if let first=document.pdf.page(at:0) {
            let bounds=first.bounds(for:.cropBox)
            let rotated=abs(first.rotation % 180) == 90
            horizontal = rotated ? bounds.height > bounds.width : bounds.width > bounds.height
        }
        do {
            rendered = try A3Exporter.render(document)
            pageIndex = min(pageIndex, max(0, (rendered?.pdf.pageCount ?? 1)-1))
        } catch { self.error = error.localizedDescription }
    }
    func go(_ index: Int) {
        guard let page = rendered?.pdf.page(at: index) else { return }
        pageIndex = index; selectedBounds = nil; selectionAnchor=nil; selectedWriting = .unknown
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
        active = page.annotations[a]; editing = true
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
                if self.state.pageIndex != index {
                    self.state.selectedBounds=nil
                    self.state.selectionAnchor=nil
                    self.state.selectedWriting = .unknown
                }
                self.state.pageIndex=index
            }
        })
        #if os(macOS)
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
        guard !state.editing, view.document === state.rendered?.pdf else { return }
        guard let selection=view.currentSelection, !(selection.string ?? "").trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
              let page=selection.pages.first,
              let index=view.document?.index(for:page), let sheet=state.rendered?.sheets[safe:index] else {
            state.selectedBounds=nil; state.selectionAnchor=nil; state.selectedWriting = .unknown
            return
        }
        let selected=selection.bounds(for:page).intersection(sheet.target)
        guard !selected.isNull, !selected.isEmpty else {
            state.selectedBounds=nil; state.selectionAnchor=nil; state.selectedWriting = .unknown
            return
        }
        let original=selected.applying(sheet.transform.inverted())
        var anchor=view.convert(selected,from:page)
        #if os(macOS)
        if !view.isFlipped { anchor.origin.y=view.bounds.height-anchor.maxY }
        #endif
        state.pageIndex=index
        state.selectedBounds=original
        state.selectionAnchor=anchor
        state.selectedWriting=state.source?.pdf.page(at:sheet.sourcePage).map { WritingDirection.infer(page:$0,bounds:original) } ?? .unknown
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
    private var down: CGPoint?
    private var monitor: Any?
    func installTap() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { [weak self] event in
            guard let self, event.window === self.window else { return event }
            let point = self.convert(event.locationInWindow, from: nil)
            if event.type == .leftMouseDown { self.down = point; return event }
            guard let start = self.down, hypot(point.x-start.x, point.y-start.y) < 4,
                  self.bounds.contains(point), let page = self.page(for: point, nearest: false),
                  let note = page.annotations.first(where: {
                      $0.value(forAnnotationKey: A3Exporter.sourceIndexKey) != nil &&
                      $0.bounds.contains(self.convert(point, to: page))
                  }) else { return event }
            DispatchQueue.main.async { [weak self] in self?.onHit?(note) }
            return event
        }
    }
    deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
}
#else
final class ReviewPDFView: PDFView {
    var onHit: ((PDFAnnotation) -> Void)?
    func installTap() {
        let tap = UITapGestureRecognizer(target: self, action: #selector(hitComment(_:)))
        tap.cancelsTouchesInView = false; tap.delegate = self; addGestureRecognizer(tap)
    }
    override func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool { true }
    @objc func hitComment(_ recognizer: UITapGestureRecognizer) {
        let point = recognizer.location(in: self)
        guard let page = page(for: point, nearest: false),
              let note = page.annotations.first(where: { $0.value(forAnnotationKey: A3Exporter.sourceIndexKey) != nil && $0.bounds.contains(convert(point, to: page)) }) else { return }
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
