import SwiftUI
import PDFKit
import UniformTypeIdentifiers

#if os(macOS)
import AppKit
typealias PlatformColor = NSColor
typealias PlatformFont = NSFont
#else
import UIKit
typealias PlatformColor = UIColor
typealias PlatformFont = UIFont
#endif

enum CommentAnchorKind: String {
    case text, area, point
}

final class ReviewDocument: ReferenceFileDocument {
    static var readableContentTypes: [UTType] { [.pdf] }
    static var writableContentTypes: [UTType] { [.pdf] }
    typealias Snapshot = Data
    let pdf: PDFDocument
    @Published var revision = 0

    init() {
        let data = NSMutableData()
        var bounds = CGRect(x: 0, y: 0, width: 595.2756, height: 841.8898)
        let consumer = CGDataConsumer(data: data as CFMutableData)!
        let context = CGContext(consumer: consumer, mediaBox: &bounds, nil)!
        context.beginPDFPage(nil)
        context.endPDFPage()
        context.closePDF()
        pdf = PDFDocument(data: data as Data)!
    }

    required init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents,
              let document = PDFDocument(data: data), !document.isLocked, document.pageCount > 0 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        pdf = Self.original(from: document)
    }

    init(pdf: PDFDocument) { self.pdf = Self.original(from: pdf) }

    static func original(from displayed: PDFDocument) -> PDFDocument {
        guard let carrier = displayed.page(at: 0)?.annotations.first(where: { $0.value(forAnnotationKey: A3Exporter.sourceDataKey) != nil }),
              let encoded = carrier.value(forAnnotationKey: A3Exporter.sourceDataKey) as? String,
              let data = Data(base64Encoded: encoded), let original = PDFDocument(data: data) else { return displayed }
        // Respect externally edited standard comment contents on arranged PDFs as well.
        var updated = Set<String>()
        for i in 0..<displayed.pageCount {
            for note in displayed.page(at: i)?.annotations ?? [] {
                guard let p = note.value(forAnnotationKey: A3Exporter.sourcePageKey) as? Int,
                      let a = note.value(forAnnotationKey: A3Exporter.sourceIndexKey) as? Int,
                      let page = original.page(at: p), page.annotations.indices.contains(a) else { continue }
                let key = "\(p):\(a)"
                if note.contents != page.annotations[a].contents && !updated.contains(key) {
                    page.annotations[a].contents = note.contents
                    updated.insert(key)
                }
            }
        }
        return original
    }

    static func reviewFilename(for url:URL?) -> String {
        let name=url?.deletingPathExtension().lastPathComponent ?? "書類"
        return name.hasSuffix("_添削済") ? name : name + "_添削済"
    }

    func snapshot(contentType: UTType) throws -> Data {
        guard let data = pdf.dataRepresentation() else { throw CocoaError(.fileWriteUnknown) }
        return data
    }

    func fileWrapper(snapshot: Data, configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: snapshot)
    }

    func changed() { revision += 1 }

    func rotate(pageAt index:Int, clockwise:Bool) {
        guard let page=pdf.page(at:index) else { return }
        for note in comments(on:page) where note.value(forAnnotationKey:Self.writingKey) == nil {
            note.setValue(sourceWriting(of:note,on:page).rawValue,forAnnotationKey:Self.writingKey)
        }
        page.rotation=(page.rotation + (clockwise ? 90 : 270)) % 360
        changed()
    }

    static let anchorKindKey = PDFAnnotationKey(rawValue:"TensakuAnchorKind")

    static let sideKey = PDFAnnotationKey(rawValue: "TensakuSide")

    func comments(on page: PDFPage) -> [PDFAnnotation] {
        page.annotations.filter {
            !$0.isReviewStrike && !["Widget", "Link", "Popup"].contains($0.type ?? "") &&
            ($0.contents != nil || $0.type == "Text")
        }
    }

    func placement(of annotation: PDFAnnotation) -> String {
        let value=annotation.value(forAnnotationKey: Self.sideKey) as? String
        return ["left","right","top","bottom"].contains(value ?? "") ? value! : "auto"
    }

    func strike(on page:PDFPage,lines:[CGRect],vertical:Bool,color:PlatformColor) {
        guard !lines.isEmpty else { return }
        let mark=PDFAnnotation.reviewStrike(lines:lines,vertical:vertical,color:color)
        page.addAnnotation(mark)
        changed()
    }

    @discardableResult
    func add(on page: PDFPage, side: String = "auto", selection: CGRect?, kind: CommentAnchorKind = .text, lines: [CGRect] = []) -> PDFAnnotation {
        let bounds = page.bounds(for: .cropBox)
        let region = selection?.intersection(bounds)
        let hasSelection = region != nil && !region!.isEmpty && !region!.isNull
        let rect = hasSelection ? region! : CGRect(x: side == "left" ? bounds.minX+40 : side == "right" ? bounds.maxX-64 : bounds.midX-12,
                                                   y: bounds.midY, width: 24, height: 24)
        let annotation = PDFAnnotation(bounds: rect, forType: hasSelection ? (kind == .text ? .underline : .square) : .text, withProperties: nil)
        if hasSelection && kind == .text && !lines.isEmpty {
            annotation.setReviewLines(lines,vertical:false)
        }
        annotation.setValue(kind.rawValue,forAnnotationKey:Self.anchorKindKey)
        if kind != .text { let border=PDFBorder(); border.lineWidth=0; annotation.border=border }
        annotation.contents = ""
        annotation.userName = NSFullUserName()
        annotation.color = PlatformColor(red: 0.706, green: 0.227, blue: 0.259, alpha: 1)
        annotation.modificationDate = Date()
        annotation.commentFont = .textbook
        annotation.setValue(side, forAnnotationKey: Self.sideKey)
        page.addAnnotation(annotation)
        changed()
        return annotation
    }
}

extension PDFPage {
    var reviewSize: CGSize {
        let crop=bounds(for:.cropBox).size
        return abs(rotation % 180) == 90 ? CGSize(width:crop.height,height:crop.width) : crop
    }

    var isReviewLandscape: Bool {
        let size=reviewSize
        return size.width > size.height
    }
}

extension PDFAnnotation {
    private static let strikeKey=PDFAnnotationKey(rawValue:"TensakuStrikeDirection")
    var isReviewStrike:Bool { type=="StrikeOut" && value(forAnnotationKey:Self.strikeKey) != nil }
    var strikeVertical:Bool { value(forAnnotationKey:Self.strikeKey) as? String == "vertical" }

    static func reviewStrike(lines:[CGRect],vertical:Bool,color:PlatformColor) -> PDFAnnotation {
        let rect=lines.reduce(CGRect.null) { $0.union($1) }
        let mark=PDFAnnotation(bounds:rect,forType:.strikeOut,withProperties:nil)
        mark.setValue(vertical ? "vertical" : "horizontal",forAnnotationKey:strikeKey)
        mark.setReviewLines(lines,vertical:vertical)
        mark.color=color
        mark.modificationDate=Date()
        return mark
    }

    func setReviewLines(_ lines:[CGRect],vertical:Bool) {
        quadrilateralPoints=lines.flatMap { line -> [NSValue] in
            let r=line.offsetBy(dx:-bounds.minX,dy:-bounds.minY)
            let tl=CGPoint(x:r.minX,y:r.maxY),tr=CGPoint(x:r.maxX,y:r.maxY)
            let bl=CGPoint(x:r.minX,y:r.minY),br=CGPoint(x:r.maxX,y:r.minY)
            return (vertical ? [tr,br,tl,bl] : [tl,tr,bl,br]).map {
                #if os(macOS)
                NSValue(point:$0)
                #else
                NSValue(cgPoint:$0)
                #endif
            }
        }
    }

    // PDFKit stores each markup quad relative to the annotation origin.
    var reviewLines: [CGRect] {
        guard let quads=quadrilateralPoints, !quads.isEmpty, quads.count.isMultiple(of:4) else { return [bounds] }
        return stride(from:0,to:quads.count,by:4).map { start in
            let rect=quads[start..<start+4].reduce(CGRect.null) { box,value in
                #if os(macOS)
                let point=value.pointValue
                #else
                let point=value.cgPointValue
                #endif
                return box.union(CGRect(origin:point,size:.zero))
            }
            return rect.offsetBy(dx:bounds.minX,dy:bounds.minY)
        }
    }
}

extension CGRect {
    var center: CGPoint { CGPoint(x: midX, y: midY) }
}

struct ExportedPDF: FileDocument {
    static var readableContentTypes: [UTType] { [.pdf] }
    var data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}
