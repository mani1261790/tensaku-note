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

enum CommentAnchorKind: String, Codable {
    case text, area, point
}

final class ReviewDocument: ReferenceFileDocument {
    static var readableContentTypes: [UTType] { [.pdf] }
    static var writableContentTypes: [UTType] { [.pdf] }
    typealias Snapshot = Data
    let pdf: PDFDocument
    @Published var revision = 0
    @Published var persistenceError: String?
    private(set) var inputBytes:Data?
    var documentID = ""
    var inputDigest = ""
    var store: ReviewStore?
    var restoredPage: Int?
    var restoredDraft = false

    // The viewer owns the file. Only the private working copy gets a store.

    init() {
        let data = NSMutableData()
        var bounds = CGRect(x: 0, y: 0, width: 595.2756, height: 841.8898)
        let consumer = CGDataConsumer(data: data as CFMutableData)!
        let context = CGContext(consumer: consumer, mediaBox: &bounds, nil)!
        context.beginPDFPage(nil)
        context.endPDFPage()
        context.closePDF()
        pdf = PDFDocument(data: data as Data)!
        identify(pdf,bytes:data as Data)
    }

    required init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents,
              let document = PDFDocument(data: data), !document.isLocked, document.pageCount > 0 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        inputBytes=data
        pdf = Self.original(from: document)
        identify(document, bytes:data)
    }

    init(pdf: PDFDocument, bytes:Data? = nil) {
        inputBytes=bytes
        self.pdf = Self.original(from: pdf)
        identify(pdf,bytes:bytes)
    }

    init(workingPDF:PDFDocument, source:ReviewDocument) {
        pdf=workingPDF
        documentID=source.documentID
        inputDigest=source.inputDigest
    }

    static func original(from displayed: PDFDocument) -> PDFDocument {
        guard let carrier = displayed.page(at: 0)?.annotations.first(where: { $0.value(forAnnotationKey: A3Exporter.sourceDataKey) != nil }),
              let encoded = carrier.value(forAnnotationKey: A3Exporter.sourceDataKey) as? String,
              let data = Data(base64Encoded: encoded), let original = PDFDocument(data: data) else { return displayed }
        // Respect externally edited standard comment contents on arranged PDFs as well.
        var updated = Set<String>()
        for i in 0..<displayed.pageCount {
            for note in displayed.page(at: i)?.annotations ?? [] {
                guard let p = note.value(forAnnotationKey: A3Exporter.sourcePageKey) as? Int,
                      p >= 0, p < original.pageCount, let page = original.page(at: p),
                      let a = note.sourceIndex(in:page) else { continue }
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
        if let inputBytes { return inputBytes }
        guard let data = pdf.dataRepresentation() else { throw CocoaError(.fileWriteUnknown) }
        return data
    }

    func fileWrapper(snapshot: Data, configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: snapshot)
    }

    func changed() {
        revision += 1
        guard let store else { return }
        do {
            try store.save(self)
            persistenceError=nil
        } catch {
            persistenceError="この端末に自動保存できませんでした。閉じる前に添削済PDFを書き出してください。\n" + error.localizedDescription
        }
    }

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
            $0.isReviewable && !$0.isReviewStrike
        }
    }

    func placement(of annotation: PDFAnnotation) -> String {
        let value=annotation.value(forAnnotationKey: Self.sideKey) as? String
        return ["left","right","top","bottom"].contains(value ?? "") ? value! : "auto"
    }

    func strike(on page:PDFPage,lines:[CGRect],vertical:Bool,color:PlatformColor,quote:String?=nil) {
        guard !lines.isEmpty else { return }
        let mark=PDFAnnotation.reviewStrike(lines:lines,vertical:vertical,color:color)
        if let quote { mark.setValue(quote,forAnnotationKey:Self.quoteKey) }
        page.addAnnotation(mark)
        changed()
    }

    @discardableResult
    func add(on page: PDFPage, side: String = "auto", selection: CGRect?, kind: CommentAnchorKind = .text, lines: [CGRect] = [], notify:Bool = true) -> PDFAnnotation {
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
        annotation.reviewID=UUID()
        page.addAnnotation(annotation)
        if notify { changed() }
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
        mark.reviewID=UUID()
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

struct ExportedFile: FileDocument {
    static var readableContentTypes: [UTType] { [.pdf,.json] }
    let data: Data
    let type: UTType
    init(data: Data,type:UTType = .pdf) { self.data=data; self.type=type }
    init(configuration: ReadConfiguration) throws {
        guard let bytes=configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        data=bytes
        type=configuration.contentType
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}
