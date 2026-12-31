import Foundation
import PDFKit
import CoreText

struct A3Exporter {
    static let mm: CGFloat = 72 / 25.4
    static let size = CGSize(width: 420 * mm, height: 297 * mm)
    static let sourceDataKey = PDFAnnotationKey(rawValue: "TensakuSourcePDF")
    static let sourcePageKey = PDFAnnotationKey(rawValue: "TensakuSourcePage")
    static let sourceIndexKey = PDFAnnotationKey(rawValue: "TensakuSourceIndex")
    struct Sheet {
        let sourcePage: Int
        let transform: CGAffineTransform
        let target: CGRect
    }
    struct Rendered {
        let pdf: PDFDocument
        let sheets: [Sheet]
    }
    static let ink = CGColor(red: 0.22, green: 0.34, blue: 0.3, alpha: 1)
    // ISO A, JIS B and ISO B. Match both dimensions (including rounded
    // point values) so e.g. B5 and A4 don't drift by a millimetre on export.
    private static let series:[[CGFloat]] = [
        [1189,841,594,420,297,210,148,105,74,52,37,26],
        [1456,1030,728,515,364,257,182,128,91,64,45,32],
        [1414,1000,707,500,353,250,176,125,88,62,44,31]
    ]

    static func paperSize(for original:CGSize) -> CGSize {
        let short=min(original.width,original.height), long=max(original.width,original.height)
        // Two copies laid side by side, or stacked for a landscape original.
        var across=short*2, along=long
        for lengths in series {
            if let i=(1..<(lengths.count-1)).first(where:{
                abs(lengths[$0]*mm-long)<2 && abs(lengths[$0+1]*mm-short)<2
            }) {
                across=lengths[i-1]*mm
                along=lengths[i]*mm
                break
            }
        }
        return original.width>original.height ? CGSize(width:along,height:across) : CGSize(width:across,height:along)
    }

    static func text(_ string: String, x: CGFloat, top: CGFloat, fontSize: CGFloat = 10, color: CGColor = ink, pageHeight: CGFloat = size.height, context: CGContext) {
        context.textMatrix = .identity
        context.textPosition = CGPoint(x: x, y: pageHeight-top-fontSize)
        CTLineDraw(labelLine(string,size:fontSize,color:color),context)
    }

    // Page labels and comment numbers always use the same face.
    private static func labelLine(_ string:String,size:CGFloat,color:CGColor) -> CTLine {
        CTLineCreateWithAttributedString(NSAttributedString(string:string,attributes:[
            .font:CTFontCreateWithName("HiraginoSans-W3" as CFString,size,nil),
            NSAttributedString.Key(kCTForegroundColorAttributeName as String):color
        ]))
    }

    private static func drawNumber(_ number:Int,at center:CGPoint,color:CGColor,context:CGContext) {
        let label=String(format:"%02d",number)
        let line=labelLine(label,size:min(7,15/CGFloat(label.count)),color:color)
        let ink=CTLineGetBoundsWithOptions(line,.useGlyphPathBounds)
        context.textMatrix = .identity
        context.textPosition=CGPoint(x:center.x-ink.midX,y:center.y-ink.midY)
        CTLineDraw(line,context)
    }

    static func export(_ document: ReviewDocument) throws -> Data {
        let result = try render(document)
        guard let data = result.pdf.dataRepresentation() else { throw CocoaError(.fileWriteUnknown) }
        return data
    }

    // The number sits on the manuscript-facing edge, never in a text column.
    // Keep the same available body size when paginating and when drawing.
    private static func bodySize(_ slot:CGRect, band:Bool) -> CGSize {
        CGSize(width:slot.width-(band ? 0 : 22),height:slot.height-(band ? 22 : 0))
    }

    private static func placement(in slot:CGRect, edge:String, anchor:CGPoint, text:String,
                                  direction:WritingDirection,style:CommentFont) -> (body:CGRect,number:CGPoint) {
        let band=edge=="top" || edge=="bottom"
        let limit=bodySize(slot,band:band)
        let fit=CommentTypesetter.fittedSize(text,direction:direction,limit:limit,style:style)
        if band {
            let x=min(max(anchor.x-fit.width/2,slot.minX),slot.maxX-fit.width)
            let y=edge=="top" ? slot.minY+22 : slot.maxY-22-fit.height
            let numberX=direction == .verticalRTL || direction == .horizontalRTL ? x+fit.width-8 : x+8
            return (CGRect(origin:CGPoint(x:x,y:y),size:fit),
                    CGPoint(x:numberX,y:edge=="top" ? slot.minY+9 : slot.maxY-9))
        }
        let y=min(max(anchor.y-fit.height/2,slot.minY),slot.maxY-fit.height)
        let x=edge=="left" ? slot.maxX-22-fit.width : slot.minX+22
        return (CGRect(origin:CGPoint(x:x,y:y),size:fit),
                CGPoint(x:edge=="left" ? slot.maxX-9 : slot.minX+9,y:y+fit.height-8))
    }

    // Score a few smooth departures from the underline. Prefer the nearest
    // endpoint, but let the line leave through a gap in the original text.
    private static func leader(from starts:[CGPoint],to end:CGPoint,band:Bool,ink:[CGRect],context:CGContext) {
        var best:(start:CGPoint,c1:CGPoint,c2:CGPoint)?
        var score=CGFloat.infinity
        for start in starts.sorted(by:{ hypot($0.x-end.x,$0.y-end.y)<hypot($1.x-end.x,$1.y-end.y) }).prefix(4) {
            let dx=end.x-start.x,dy=end.y-start.y
            let length=hypot(dx,dy)
            if length>=score { continue }
            let bend=min(18,length*0.16)
            let offset=band ? (dx>0 ? bend : -bend) : (dy>0 ? bend : -bend)
            let normal=band ? CGPoint(x:start.x+offset,y:start.y+dy*0.46)
                            : CGPoint(x:start.x+dx*0.46,y:start.y+offset)
            let c2=band ? CGPoint(x:end.x,y:end.y-dy*0.42)
                        : CGPoint(x:end.x-dx*0.42,y:end.y)
            let reach=min(96,length*0.58)
            let options=[normal,CGPoint(x:start.x+reach,y:start.y-bend),CGPoint(x:start.x-reach,y:start.y-bend),
                         CGPoint(x:start.x+bend,y:start.y+reach),CGPoint(x:start.x+bend,y:start.y-reach)]
            let vicinity=CGRect(origin:start,size:.zero).union(CGRect(origin:end,size:.zero)).insetBy(dx:-reach,dy:-reach)
            let nearby=ink.filter { $0.intersects(vicinity) }
            for c1 in options {
                var cost=length + (c1==normal ? 0 : 6)
                let steps=max(8,min(120,Int(length/4)))
                for i in 1..<steps {
                    if cost>=score || nearby.isEmpty { break }
                    let t=CGFloat(i)/CGFloat(steps),u=1-t
                    let a=u*u*u,b=3*u*u*t,c=3*u*t*t,d=t*t*t
                    let point=CGPoint(x:a*start.x+b*c1.x+c*c2.x+d*end.x,
                                      y:a*start.y+b*c1.y+c*c2.y+d*end.y)
                    if nearby.contains(where:{ $0.contains(point) }) { cost+=60 }
                }
                if cost<score { best=(start,c1,c2);score=cost }
            }
        }
        guard let best else { return }
        context.move(to:best.start)
        context.addCurve(to:end,control1:best.c1,control2:best.c2)
        context.strokePath()
    }

    @discardableResult
    private static func underline(_ lines:[CGRect],vertical:Bool,transform:CGAffineTransform,context:CGContext) -> [CGPoint] {
        var ends:[CGPoint]=[]
        for line in lines {
            let start=CGPoint(x:vertical ? line.maxX : line.minX,y:line.minY)
            let end=CGPoint(x:line.maxX,y:vertical ? line.maxY : line.minY)
            ends += [start.applying(transform),end.applying(transform)]
            context.move(to:start.applying(transform))
            context.addLine(to:end.applying(transform))
        }
        context.strokePath()
        return ends
    }

    // Carry independent strikeouts as editable standard PDF annotations.
    private static func copyStrikes(from document:ReviewDocument,to pdf:PDFDocument,sheets:[Sheet]) {
        for (index,sheet) in sheets.enumerated() {
            guard let original=document.pdf.page(at:sheet.sourcePage),let page=pdf.page(at:index) else { continue }
            for (sourceIndex,note) in original.annotations.enumerated() where note.isReviewStrike {
                let lines=note.reviewLines.map { $0.applying(sheet.transform) }
                let mark=PDFAnnotation.reviewStrike(lines:lines,vertical:note.strikeVertical != (abs(original.rotation % 180)==90),color:note.color)
                mark.reviewID=note.reviewID
                mark.setValue(sheet.sourcePage,forAnnotationKey:sourcePageKey)
                mark.setValue(sourceIndex,forAnnotationKey:sourceIndexKey)
                page.addAnnotation(mark)
            }
        }
    }

    // Editing view: original page size, selectable vector content and small marks.
    // It never enters the export path and never changes the source PDF.
    static func renderOriginal(_ document:ReviewDocument) throws -> Rendered {
        let output=NSMutableData()
        var media=CGRect(origin:.zero,size:size)
        guard let consumer=CGDataConsumer(data:output),
              let context=CGContext(consumer:consumer,mediaBox:&media,nil) else { throw CocoaError(.fileWriteUnknown) }
        var sheets:[Sheet]=[]
        var hits:[(Int,CGRect,PDFAnnotation,Int)]=[]
        for index in 0..<document.pdf.pageCount {
            guard let page=document.pdf.page(at:index),let ref=page.pageRef else { continue }
            var box=CGRect(origin:.zero,size:page.reviewSize)
            let transform=ref.getDrawingTransform(.cropBox,rect:box,rotate:0,preserveAspectRatio:true)
            sheets.append(Sheet(sourcePage:index,transform:transform,target:box))
            context.beginPDFPage([kCGPDFContextMediaBox as String:Data(bytes:&box,count:MemoryLayout<CGRect>.size)] as CFDictionary)
            let comments=document.comments(on:page)
            context.saveGState();context.concatenate(transform);context.drawPDFPage(ref)
            for annotation in page.annotations where !annotation.isReviewStrike && !comments.contains(annotation) && annotation.type != "Popup" {
                annotation.draw(with:.cropBox,in:context)
            }
            context.restoreGState()
            for note in comments {
                let sourceIndex=page.annotations.firstIndex(of:note)!
                let kind=CommentAnchorKind(rawValue:note.value(forAnnotationKey:ReviewDocument.anchorKindKey) as? String ?? "text") ?? .text
                let anchor=note.bounds.applying(transform)
                let color=note.color.withAlphaComponent(1).cgColor
                context.setStrokeColor(color);context.setLineWidth(0.8)
                if kind == .text {
                    let vertical=document.sourceWriting(of:note,on:page).vertical
                    underline(note.reviewLines,vertical:vertical,transform:transform,context:context)
                }
                // A small bubble stays discoverable when the margin text is hidden.
                let point=kind == .point ? anchor.center : CGPoint(x:anchor.maxX+7,y:anchor.midY)
                let x=min(max(point.x,8),box.maxX-8),y=min(max(point.y,8),box.maxY-8)
                let mark=CGRect(x:x-6,y:y-6,width:12,height:12)
                context.setFillColor(CGColor(gray:1,alpha:0.94));context.fillEllipse(in:mark);context.strokeEllipse(in:mark)
                context.setFillColor(color)
                for dx in [-2.5,0.0,2.5] { context.fillEllipse(in:CGRect(x:x+dx-0.6,y:y-0.6,width:1.2,height:1.2)) }
                for rect in kind == .text ? note.reviewLines : [note.bounds] {
                    hits.append((index,rect.applying(transform).insetBy(dx:-2,dy:-3),note,sourceIndex))
                }
                hits.append((index,mark.insetBy(dx:-3,dy:-3),note,sourceIndex))
            }
            context.endPDFPage()
        }
        context.closePDF()
        guard let pdf=PDFDocument(data:output as Data) else { throw CocoaError(.fileWriteUnknown) }
        for (index,rect,source,sourceIndex) in hits {
            let annotation=PDFAnnotation(bounds:rect,forType:.square,withProperties:nil)
            annotation.shouldDisplay=false;annotation.shouldPrint=false
            annotation.reviewID=source.reviewID
            annotation.contents=source.contents;annotation.color = .clear
            let border=PDFBorder();border.lineWidth=0;annotation.border=border
            annotation.setValue(index,forAnnotationKey:sourcePageKey)
            annotation.setValue(sourceIndex,forAnnotationKey:sourceIndexKey)
            pdf.page(at:index)?.addAnnotation(annotation)
        }
        copyStrikes(from:document,to:pdf,sheets:sheets)
        return Rendered(pdf:pdf,sheets:sheets)
    }

    static func render(_ document: ReviewDocument, embedding:Bool=true) throws -> Rendered {
        var sheets: [Sheet] = []
        var notes: [(Int, CGRect, PDFAnnotation, Int, Int)] = []
        let output = NSMutableData()
        guard let consumer = CGDataConsumer(data: output as CFMutableData) else { throw CocoaError(.fileWriteUnknown) }
        var media = CGRect(origin: .zero, size: size)
        guard let context = CGContext(consumer: consumer, mediaBox: &media, nil) else { throw CocoaError(.fileWriteUnknown) }
        var serial=0
        for pageIndex in 0..<document.pdf.pageCount {
            guard let page=document.pdf.page(at:pageIndex),let ref=page.pageRef else { continue }
            let originalSize=page.reviewSize
            let landscape=page.isReviewLandscape
            let physical=paperSize(for:originalSize)
            // Lay out very small pages in scaled coordinates so the gutters,
            // type and marker remain proportional and no slot is degenerate.
            let unit=min(1,min(originalSize.width,originalSize.height)/320)
            guard unit>0 else { throw CocoaError(.fileReadCorruptFile) }
            let outputScale=CGAffineTransform(scaleX:unit,y:unit)
            let pageSize=physical.applying(outputScale.inverted())
            let comments=document.comments(on:page)
            // Put the long edge of the original across the matching edge of the sheet.
            // Only a manual placement can require space on the other axis.
            let autoEdges=landscape ? ["top","bottom"] : ["left","right"]
            let needsExtraMargins=comments.contains { note in
                let edge=document.placement(of:note)
                return edge != "auto" && !autoEdges.contains(edge)
            }
            let paper=CGRect(origin:.zero,size:pageSize)
            let available=paper.insetBy(dx:landscape && needsExtraMargins ? 120 : 0,
                                        dy:!landscape && needsExtraMargins ? 120 : 0)
            let scale=min(1/unit,available.width/originalSize.width,available.height/originalSize.height)
            let target=CGRect(x:(pageSize.width-originalSize.width*scale)/2,y:(pageSize.height-originalSize.height*scale)/2,width:originalSize.width*scale,height:originalSize.height*scale)
            let transform=ref.getDrawingTransform(.cropBox,rect:target,rotate:0,preserveAspectRatio:true)
            let inkRects=comments.isEmpty ? [] : (0..<page.numberOfCharacters).compactMap { i -> CGRect? in
                let r=page.characterBounds(at:i).applying(transform)
                return r.isEmpty ? nil : r.insetBy(dx:r.width*0.08,dy:r.height*0.12)
            }
            let edges=["left","right","top","bottom"]
            var slots:[String:[CGRect]]=[:]
            for edge in edges {
                var list:[CGRect]=[]
                if edge == "left" || edge == "right" {
                    let width=target.minX-28
                    if width>35 {
                        let rows=max(1,Int(target.height/160))
                        let height=(target.height-16)/CGFloat(rows)-10
                        for row in 0..<rows {
                            list.append(CGRect(x:edge == "left" ? 14 : target.maxX+14,y:target.maxY-8-CGFloat(row+1)*(height+10)+10,width:width,height:height))
                        }
                    }
                } else {
                    let height=target.minY-48
                    if height>35 {
                        let columns=max(1,Int((pageSize.width/280).rounded()))
                        let width=(pageSize.width-18)/CGFloat(columns)-10
                        for col in 0..<columns {
                            list.append(CGRect(x:14+CGFloat(col)*(width+10),y:edge == "top" ? target.maxY+16 : 30,width:width,height:height))
                        }
                    }
                }
                slots[edge]=list
            }
            struct Item { let number:Int; let note:PDFAnnotation; let direction:WritingDirection; let text:String; let box:CGRect; let edge:String }
            var pages:[[Item]]=[[]]
            var counts:[String:Int]=[:]
            let rightToLeft=landscape && comments.filter {
                document.sourceWriting(of:$0,on:page) == .verticalRTL
            }.count > comments.count/2
            let sorted=comments.sorted {
                let a=$0.bounds.applying(transform),b=$1.bounds.applying(transform)
                if landscape && a.midX != b.midX { return rightToLeft ? a.midX>b.midX : a.midX<b.midX }
                return a.midY>b.midY
            }
            for note in sorted {
                serial += 1
                let anchor=note.bounds.applying(transform)
                let writing=document.commentWriting(of:note,on:page)
                let placement=document.placement(of:note)
                let candidates=placement == "auto" ? autoEdges : [placement]
                let edge=candidates.filter { !(slots[$0] ?? []).isEmpty }.min { a,b in
                    func cost(_ edge:String)->CGFloat {
                        let distance:CGFloat = edge == "left" ? anchor.midX-target.minX : edge == "right" ? target.maxX-anchor.midX : edge == "top" ? target.maxY-anchor.midY : anchor.midY-target.minY
                        return distance+CGFloat(counts[edge,default:0])*24
                    }
                    return cost(a)<cost(b)
                } ?? edges.first { !(slots[$0] ?? []).isEmpty }!
                var edgeSlots=slots[edge]!
                if rightToLeft && (edge == "top" || edge == "bottom") { edgeSlots.reverse() }
                let bodySize=Self.bodySize(edgeSlots[0],band:edge=="top" || edge=="bottom")
                for chunk in CommentTypesetter.chunks(note.contents ?? "",direction:writing,size:bodySize,style:note.commentFont) {
                    let count=counts[edge,default:0], batch=count/edgeSlots.count
                    while pages.count<=batch { pages.append([]) }
                    let free=edgeSlots.filter { slot in !pages[batch].contains { $0.edge == edge && $0.box == slot } }
                    let box=free.min { a,b in
                        if edge == "top" || edge == "bottom" { return abs(a.midX-anchor.midX)<abs(b.midX-anchor.midX) }
                        return abs(a.midY-anchor.midY)<abs(b.midY-anchor.midY)
                    }!
                    pages[batch].append(Item(number:serial,note:note,direction:writing,text:chunk,box:box,edge:edge))
                    counts[edge]=count+1
                }
            }
            for (continuation,items) in pages.enumerated() {
                let outputIndex=sheets.count
                sheets.append(Sheet(sourcePage:pageIndex,transform:transform.concatenating(outputScale),target:target.applying(outputScale)))
                var pageBox=CGRect(origin:.zero,size:physical)
                context.beginPDFPage([kCGPDFContextMediaBox as String:Data(bytes:&pageBox,count:MemoryLayout<CGRect>.size)] as CFDictionary)
                context.concatenate(outputScale)
                context.saveGState();context.concatenate(transform);context.drawPDFPage(ref)
                for annotation in page.annotations where !annotation.isReviewStrike && !comments.contains(annotation) && annotation.type != "Popup" { annotation.draw(with:.cropBox,in:context) }
                context.restoreGState()
                text("\(pageIndex+1) ページ"+(continuation>0 ? " / コメント続き \(continuation+1)" : ""),x:14,top:10,fontSize:9,pageHeight:pageSize.height,context:context)
                for item in items {
                    let note=item.note,edge=item.edge
                    let anchor=note.bounds.applying(transform)
                    let color=note.color.withAlphaComponent(1).cgColor
                    let band=edge=="top" || edge=="bottom"
                    let layout=placement(in:item.box,edge:edge,anchor:anchor.center,text:item.text,direction:item.direction,style:note.commentFont)
                    let marker=layout.number
                    let kind=CommentAnchorKind(rawValue:note.value(forAnnotationKey:ReviewDocument.anchorKindKey) as? String ?? "text") ?? .text
                    context.setStrokeColor(color);context.setLineWidth(0.65)
                    let starts:[CGPoint]
                    if kind == .text {
                        let vertical=document.sourceWriting(of:note,on:page).vertical
                        starts=underline(note.reviewLines,vertical:vertical,transform:transform,context:context)
                    } else {
                        let origin:CGPoint
                        if kind == .point { origin=anchor.center }
                        else if band { origin=CGPoint(x:anchor.midX,y:edge=="top" ? anchor.maxY : anchor.minY) }
                        else { origin=CGPoint(x:edge=="left" ? anchor.minX : anchor.maxX,y:anchor.midY) }
                        starts=[origin]
                        context.setFillColor(color)
                        context.fillEllipse(in:CGRect(x:origin.x-2,y:origin.y-2,width:4,height:4))
                    }
                    context.setLineWidth(0.55)
                    leader(from:starts,to:marker,band:band,ink:inkRects,context:context)
                    context.setFillColor(CGColor(gray:1,alpha:1))
                    let circle=CGRect(x:marker.x-7,y:marker.y-7,width:14,height:14)
                    context.fillEllipse(in:circle);context.strokeEllipse(in:circle)
                    drawNumber(item.number,at:marker,color:color,context:context)
                    CommentTypesetter.draw(item.text,direction:item.direction,rect:layout.body,color:color,context:context,style:note.commentFont)
                    let box=layout.body.union(circle)
                    let sourceIndex=page.annotations.firstIndex(of:note)!
                    notes.append((outputIndex,box.applying(outputScale),note,pageIndex,sourceIndex))
                    for rect in kind == .text ? note.reviewLines : [note.bounds] {
                        notes.append((outputIndex,rect.applying(transform).insetBy(dx:-2,dy:-3).applying(outputScale),note,pageIndex,sourceIndex))
                    }
                }
                text("\(pageIndex+1) / \(document.pdf.pageCount)",x:pageSize.width-50,top:pageSize.height-20,fontSize:8,pageHeight:pageSize.height,context:context)
                context.endPDFPage()
            }
        }
        context.closePDF()
        guard let pdf = PDFDocument(data: output as Data) else { throw CocoaError(.fileWriteUnknown) }
        for (index, rect, source, sourcePage, sourceIndex) in notes {
            let note = PDFAnnotation(bounds: rect, forType: .square, withProperties: nil)
            note.shouldDisplay = false; note.shouldPrint = false
            note.reviewID=source.reviewID
            note.contents = source.contents
            note.userName = source.userName
            note.color = .clear
            let border = PDFBorder(); border.lineWidth = 0; note.border = border
            note.setValue(sourcePage, forAnnotationKey: sourcePageKey)
            note.setValue(sourceIndex, forAnnotationKey: sourceIndexKey)
            pdf.page(at: index)?.addAnnotation(note)
        }
        if embedding {
            // Keep the original PDF inside the PDF for lossless reopening of this arranged view.
            // Visible comments are also standard annotations, readable without this private field.
            let carrier = PDFAnnotation(bounds: .zero, forType: .square, withProperties: nil)
            carrier.shouldDisplay = false; carrier.shouldPrint = false
            carrier.setValue(document.documentID,forAnnotationKey:ReviewDocument.documentKey)
            carrier.setValue(try document.snapshot(contentType: .pdf).base64EncodedString(), forAnnotationKey: sourceDataKey)
            pdf.page(at: 0)?.addAnnotation(carrier)
        }
        copyStrikes(from:document,to:pdf,sheets:sheets)
        return Rendered(pdf: pdf, sheets: sheets)
    }
}
