import Foundation
import PDFKit

extension PDFAnnotation {
    var reviewKind: ReviewData.Kind {
        if isReviewStrike { return .strike }
        let raw=value(forAnnotationKey:ReviewDocument.anchorKindKey) as? String
        switch raw {
        case "area": return .area
        case "point": return .point
        default: return .text
        }
    }

    var isReviewable:Bool {
        isReviewStrike || (!["Widget","Link","Popup"].contains(type ?? "") && (contents != nil || type == "Text"))
    }
}

// Coordinates are PDF points on the unrotated source page, not the sheet.
struct ReviewData:Codable {
    var version:Int
    var documentID:String
    var rotations:[Int]
    var annotations:[Entry]
    var deleteIDs:[UUID]?
    var lastPage:Int?

    enum Kind:String,Codable { case text, area, point, strike }
    struct Entry:Codable {
        var id:UUID
        var page:Int
        var kind:Kind
        var bounds:CGRect
        var lines:[CGRect]?
        var text:String?
        var quote:String?
        var color:[CGFloat]
        var font:CommentFont?
        var writing:WritingDirection?
        var sourceWriting:WritingDirection?
        var side:String?
        var modified:Date?
        var author:String?
    }

    enum Problem:LocalizedError {
        case wrongSource, invalid, conflict
        var errorDescription:String? {
            switch self {
            case .wrongSource: return "この原稿用の添削データではありません。"
            case .invalid: return "添削データの形式、ページ番号、範囲、色を確認してください。"
            case .conflict: return "注釈IDの重複、対象の不一致、または存在しない削除対象があります。"
            }
        }
    }

    static func read(_ bytes:Data) throws -> Self {
        let decoder=JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(Self.self,from:bytes)
    }
    func encoded(pretty:Bool=false) throws -> Data {
        let encoder=JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if pretty { encoder.outputFormatting=[.prettyPrinted,.sortedKeys,.withoutEscapingSlashes] }
        return try encoder.encode(self)
    }
}

extension ReviewDocument {
    private func components(_ color:PlatformColor) -> [CGFloat] {
        #if os(macOS)
        let c=color.usingColorSpace(.sRGB) ?? .black
        return [c.redComponent,c.greenComponent,c.blueComponent,c.alphaComponent].map { min(1,max(0,$0)) }
        #else
        var r:CGFloat=0,g:CGFloat=0,b:CGFloat=0,a:CGFloat=1
        color.getRed(&r,green:&g,blue:&b,alpha:&a)
        return [r,g,b,a].map { min(1,max(0,$0)) }
        #endif
    }

    func reviewData(forExchange:Bool=true) throws -> ReviewData {
        var result=ReviewData(version:1,documentID:documentID,rotations:[],annotations:[])
        if !forExchange { result.lastPage=restoredPage }
        for i in 0..<pdf.pageCount {
            guard let page=pdf.page(at:i) else { throw ReviewData.Problem.invalid }
            result.rotations.append(page.rotation)
            for note in page.annotations where note.isReviewable {
                guard let id=note.reviewID else { throw ReviewData.Problem.invalid }
                let strike=note.isReviewStrike
                let kind=note.reviewKind
                let lines=note.quadrilateralPoints?.isEmpty == false ? note.reviewLines : nil
                var quote=note.value(forAnnotationKey:Self.quoteKey) as? String
                if forExchange && quote == nil && (kind == .text || strike) {
                    let parts=(lines ?? [note.bounds]).compactMap { page.selection(for:$0)?.string }
                    if !parts.isEmpty { quote=parts.joined(separator:"\n") }
                }
                var source=(note.value(forAnnotationKey:Self.writingKey) as? String).flatMap(WritingDirection.init(rawValue:))
                if strike { source=note.strikeVertical ? .verticalRTL : .horizontalLTR }
                else if forExchange && source == nil { source=sourceWriting(of:note,on:page) }
                let writing=(note.value(forAnnotationKey:Self.commentWritingKey) as? String).flatMap(WritingDirection.init(rawValue:))
                result.annotations.append(.init(id:id,page:i+1,kind:kind,bounds:note.bounds,lines:lines,
                    text:note.contents,quote:quote,color:components(note.color),font:strike ? nil : note.commentFont,
                    writing:writing ?? (forExchange && !strike ? source?.commentDirection(for:note) : nil),
                    sourceWriting:source,side:placement(of:note),modified:note.modificationDate,author:forExchange ? nil : note.userName))
            }
        }
        return result
    }

    typealias Index=[UUID:(page:Int,note:PDFAnnotation)]

    // Validate the complete file before touching any page. JSON imports are
    // upserts with explicit deletion. A local draft is a full snapshot.
    func validate(_ data:ReviewData,restore:Bool=false) throws -> Index {
        guard data.documentID==documentID else { throw ReviewData.Problem.wrongSource }
        guard data.version==1, data.rotations.count==pdf.pageCount,
              data.rotations.allSatisfy({ $0.isMultiple(of:90) && (-360...360).contains($0) })
        else { throw ReviewData.Problem.invalid }
        var current=Index()
        for i in 0..<pdf.pageCount {
            guard let page=pdf.page(at:i) else { throw ReviewData.Problem.invalid }
            for n in page.annotations where n.isReviewable {
                if let id=n.reviewID { current[id]=(i+1,n) }
            }
        }
        func valid(_ r:CGRect,within box:CGRect) -> Bool {
            r.size.width>0 && r.size.height>0 && r.width.isFinite && r.height.isFinite &&
                r.origin.x.isFinite && r.origin.y.isFinite && box.insetBy(dx:-0.1,dy:-0.1).contains(r)
        }
        func same(_ a:CGRect,_ b:CGRect) -> Bool {
            abs(a.origin.x-b.origin.x)<0.1 && abs(a.origin.y-b.origin.y)<0.1 &&
                abs(a.size.width-b.size.width)<0.1 && abs(a.size.height-b.size.height)<0.1
        }
        var seen=Set<UUID>()
        for id in data.deleteIDs ?? [] {
            guard seen.insert(id).inserted, current[id] != nil else { throw ReviewData.Problem.conflict }
        }
        for e in data.annotations {
            guard seen.insert(e.id).inserted else { throw ReviewData.Problem.conflict }
            guard e.page>0, e.page<=pdf.pageCount, let page=pdf.page(at:e.page-1),
                  (3...4).contains(e.color.count), e.color.allSatisfy({ (0...1).contains($0) }),
                  ["auto","top","bottom","left","right"].contains(e.side ?? "auto")
            else { throw ReviewData.Problem.invalid }
            if let old=current[e.id] {
                // Existing annotations keep their PDF type, anchor and exact quads.
                // PDFKit can round coordinates when embedding a PDF.
                guard old.page==e.page, old.note.reviewKind==e.kind,
                      restore || same(old.note.bounds,e.bounds) else { throw ReviewData.Problem.conflict }
            } else if !valid(e.bounds,within:page.bounds(for:.cropBox)) {
                throw ReviewData.Problem.invalid
            }
            if let lines=e.lines, !(restore && current[e.id] != nil) {
                guard e.kind == .text || e.kind == .strike, !lines.isEmpty,
                      lines.allSatisfy({ valid($0,within:e.bounds) }) else { throw ReviewData.Problem.invalid }
            }
            if e.kind != .strike && (e.text ?? "").trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
                guard let old=current[e.id], restore || old.note.contents == e.text else { throw ReviewData.Problem.invalid }
            }
        }
        return current
    }

    func apply(_ data:ReviewData,restore:Bool=false) throws {
        let current=try validate(data,restore:restore)
        let keep=Set(data.annotations.map(\.id))
        let remove=restore ? Set(current.keys).subtracting(keep) : Set(data.deleteIDs ?? [])
        for id in remove {
            if let note=current[id]?.note { note.page?.removeAnnotation(note) }
        }
        if restore {
            for (i,r) in data.rotations.enumerated() { pdf.page(at:i)?.rotation=r }
            if let p=data.lastPage, pdf.page(at:0) != nil, p>=0, p<pdf.pageCount { restoredPage=p }
        }
        for entry in data.annotations {
            let page=pdf.page(at:entry.page-1)!
            let c=entry.color
            let color=PlatformColor(red:c[0],green:c[1],blue:c[2],alpha:c.count==4 ? c[3] : 1)
            let note:PDFAnnotation
            if let existing=current[entry.id] {
                note=existing.note
            } else if entry.kind == .strike {
                note=PDFAnnotation.reviewStrike(lines:entry.lines ?? [entry.bounds],
                    vertical:entry.sourceWriting?.vertical ?? false,color:color)
                page.addAnnotation(note)
            } else {
                note=add(on:page,side:entry.side ?? "auto",selection:entry.bounds,
                    kind:CommentAnchorKind(rawValue:entry.kind.rawValue) ?? .text,lines:entry.lines ?? [],notify:false)
            }
            note.reviewID=entry.id
            note.color=color
            if !note.isReviewStrike {
                note.contents=entry.text
                if let value=entry.font { note.commentFont=value }
                if let value=entry.writing { note.setValue(value.rawValue,forAnnotationKey:Self.commentWritingKey) }
                if let value=entry.sourceWriting { note.setValue(value.rawValue,forAnnotationKey:Self.writingKey) }
                if let value=entry.side { note.setValue(value,forAnnotationKey:Self.sideKey) }
            }
            if let value=entry.quote { note.setValue(value,forAnnotationKey:Self.quoteKey) }
            if restore, let author=entry.author { note.userName=author }
            note.modificationDate=restore ? entry.modified : Date()
        }
        if !restore { changed() }
    }
}
