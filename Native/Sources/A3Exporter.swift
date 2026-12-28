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
    struct Card {
        var number: Int
        var lines: [String]
        var continued: Bool
        var annotation: PDFAnnotation
        var height: CGFloat { max(22, CGFloat(lines.count) * 14 + 8) }
    }

    static func lines(_ text: String, width: CGFloat) -> [String] {
        let font = CTFontCreateWithName("HiraginoSans-W3" as CFString, 10, nil)
        var result: [String] = []
        for paragraph in text.components(separatedBy: .newlines) {
            if paragraph.isEmpty { result.append(""); continue }
            let string = paragraph as NSString
            let attributed = NSAttributedString(string: paragraph, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
            let setter = CTTypesetterCreateWithAttributedString(attributed)
            var offset = 0
            while offset < string.length {
                let count = max(1, CTTypesetterSuggestLineBreak(setter, offset, Double(width)))
                result.append(string.substring(with: NSRange(location: offset, length: count)))
                offset += count
            }
        }
        return result
    }

    static func text(_ string: String, x: CGFloat, top: CGFloat, fontSize: CGFloat = 10, color: CGColor = ink, pageHeight: CGFloat = size.height, context: CGContext) {
        let font = CTFontCreateWithName("HiraginoSans-W3" as CFString, fontSize, nil)
        let attributed = NSAttributedString(string: string, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color
        ])
        context.textMatrix = .identity
        context.textPosition = CGPoint(x: x, y: pageHeight-top-fontSize)
        CTLineDraw(CTLineCreateWithAttributedString(attributed), context)
    }

    static func export(_ document: ReviewDocument) throws -> Data {
        let result = try render(document)
        guard let data = result.pdf.dataRepresentation() else { throw CocoaError(.fileWriteUnknown) }
        return data
    }

    private static func underline(_ lines:[CGRect],vertical:Bool,transform:CGAffineTransform,context:CGContext) {
        for line in lines {
            let start=CGPoint(x:vertical ? line.maxX : line.minX,y:line.minY)
            let end=CGPoint(x:line.maxX,y:vertical ? line.maxY : line.minY)
            context.move(to:start.applying(transform))
            context.addLine(to:end.applying(transform))
        }
        context.strokePath()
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
            let crop=page.bounds(for:.cropBox)
            let rotated=abs(page.rotation % 180)==90
            var box=CGRect(origin:.zero,size:rotated ? CGSize(width:crop.height,height:crop.width) : crop.size)
            let transform=ref.getDrawingTransform(.cropBox,rect:box,rotate:0,preserveAspectRatio:true)
            sheets.append(Sheet(sourcePage:index,transform:transform,target:box))
            context.beginPDFPage([kCGPDFContextMediaBox as String:Data(bytes:&box,count:MemoryLayout<CGRect>.size)] as CFDictionary)
            let comments=document.comments(on:page)
            context.saveGState();context.concatenate(transform);context.drawPDFPage(ref)
            for annotation in page.annotations where !comments.contains(annotation) && annotation.type != "Popup" {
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
            annotation.contents=source.contents;annotation.color = .clear
            let border=PDFBorder();border.lineWidth=0;annotation.border=border
            annotation.setValue(index,forAnnotationKey:sourcePageKey)
            annotation.setValue(sourceIndex,forAnnotationKey:sourceIndexKey)
            pdf.page(at:index)?.addAnnotation(annotation)
        }
        return Rendered(pdf:pdf,sheets:sheets)
    }

    static func render(_ document: ReviewDocument) throws -> Rendered {
        var sheets: [Sheet] = []
        var notes: [(Int, CGRect, PDFAnnotation, Int, Int)] = []
        let output = NSMutableData()
        guard let consumer = CGDataConsumer(data: output as CFMutableData) else { throw CocoaError(.fileWriteUnknown) }
        var media = CGRect(origin: .zero, size: size)
        guard let context = CGContext(consumer: consumer, mediaBox: &media, nil) else { throw CocoaError(.fileWriteUnknown) }
        var serial=0
        for pageIndex in 0..<document.pdf.pageCount {
            guard let page=document.pdf.page(at:pageIndex),let ref=page.pageRef else { continue }
            let crop=page.bounds(for:.cropBox)
            let rotated=abs(page.rotation % 180)==90
            let originalSize=rotated ? CGSize(width:crop.height,height:crop.width) : crop.size
            let pageSize=size
            let landscape=originalSize.width>originalSize.height
            let comments=document.comments(on:page)
            func prefersBands(_ note:PDFAnnotation) -> Bool {
                let writing=document.sourceWriting(of:note,on:page)
                // Rotation changes the anchor axis, never the stored writing direction.
                return writing == .unknown ? landscape : writing.vertical != rotated
            }
            let paper=CGRect(origin:.zero,size:pageSize)
            let available:CGRect
            if landscape {
                // Keep every slide at the same scale, including blank and continuation
                // sheets. All four margins fit around an unscaled landscape A4.
                available=paper.insetBy(dx:150,dy:120)
            } else {
                let hasBands=comments.contains { ["top","bottom"].contains(document.placement(of:$0)) || (document.placement(of:$0)=="auto" && prefersBands($0)) }
                let hasSides=comments.contains { ["left","right"].contains(document.placement(of:$0)) || (document.placement(of:$0)=="auto" && !prefersBands($0)) }
                let sideReserve:CGFloat=hasSides ? (hasBands ? 150 : 105*mm) : 0
                let bandReserve:CGFloat=hasBands ? (hasSides ? 170 : 105*mm) : 0
                available=paper.insetBy(dx:sideReserve,dy:bandReserve)
            }
            let scale=min(1,available.width/originalSize.width,available.height/originalSize.height)
            let target=CGRect(x:(pageSize.width-originalSize.width*scale)/2,y:(pageSize.height-originalSize.height*scale)/2,width:originalSize.width*scale,height:originalSize.height*scale)
            let transform=ref.getDrawingTransform(.cropBox,rect:target,rotate:0,preserveAspectRatio:true)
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
                        let width=(pageSize.width-48)/3
                        for col in 0..<3 {
                            list.append(CGRect(x:14+CGFloat(col)*(width+10),y:edge == "top" ? target.maxY+16 : 30,width:width,height:height))
                        }
                    }
                }
                slots[edge]=list
            }
            struct Item { let number:Int; let note:PDFAnnotation; let direction:WritingDirection; let text:String; let box:CGRect; let edge:String }
            var pages:[[Item]]=[[]]
            var counts:[String:Int]=[:]
            let sorted=comments.sorted {
                let a=$0.bounds.applying(transform),b=$1.bounds.applying(transform)
                if prefersBands($0) && prefersBands($1) {
                    let ltr=document.sourceWriting(of:$0,on:page) == .verticalLTR
                    return ltr ? a.midX<b.midX : a.midX>b.midX
                }
                return a.midY>b.midY
            }
            for note in sorted {
                serial += 1
                let anchor=note.bounds.applying(transform)
                let writing=document.commentWriting(of:note,on:page)
                let placement=document.placement(of:note)
                let candidates=placement == "auto" ? (prefersBands(note) ? ["top","bottom"] : ["left","right"]) : [placement]
                let edge=candidates.filter { !(slots[$0] ?? []).isEmpty }.min { a,b in
                    func cost(_ edge:String)->CGFloat {
                        let distance:CGFloat = edge == "left" ? anchor.midX-target.minX : edge == "right" ? target.maxX-anchor.midX : edge == "top" ? target.maxY-anchor.midY : anchor.midY-target.minY
                        return distance+CGFloat(counts[edge,default:0])*24
                    }
                    return cost(a)<cost(b)
                } ?? edges.first { !(slots[$0] ?? []).isEmpty }!
                var edgeSlots=slots[edge]!
                if edge == "top" || edge == "bottom" {
                    let leftToRight=comments.filter { document.sourceWriting(of:$0,on:page) == .verticalLTR }.count > comments.count/2
                    if !leftToRight { edgeSlots.reverse() }
                }
                let bodySize=CGSize(width:edgeSlots[0].width-22,height:edgeSlots[0].height-4)
                for chunk in CommentTypesetter.chunks(note.contents ?? "",direction:writing,size:bodySize) {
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
                sheets.append(Sheet(sourcePage:pageIndex,transform:transform,target:target))
                var pageBox=CGRect(origin:.zero,size:pageSize)
                context.beginPDFPage([kCGPDFContextMediaBox as String:Data(bytes:&pageBox,count:MemoryLayout<CGRect>.size)] as CFDictionary)
                context.saveGState();context.concatenate(transform);context.drawPDFPage(ref)
                for annotation in page.annotations where !comments.contains(annotation) && annotation.type != "Popup" { annotation.draw(with:.cropBox,in:context) }
                context.restoreGState()
                text("\(pageIndex+1) ページ"+(continuation>0 ? " / コメント続き \(continuation+1)" : ""),x:14,top:10,fontSize:9,pageHeight:pageSize.height,context:context)
                for item in items {
                    let note=item.note,box=item.box,edge=item.edge
                    let anchor=note.bounds.applying(transform)
                    let color=note.color.withAlphaComponent(1).cgColor
                    context.setStrokeColor(color);context.setLineWidth(0.65)
                    let sourceWriting=document.sourceWriting(of:note,on:page)
                    let kind=CommentAnchorKind(rawValue:note.value(forAnnotationKey:ReviewDocument.anchorKindKey) as? String ?? "text") ?? .text
                    let band=edge == "top" || edge == "bottom"
                    let marker=band ? CGPoint(x:anchor.midX,y:edge == "top" ? target.maxY-7 : target.minY+7) : CGPoint(x:edge == "left" ? target.minX+7 : target.maxX-7,y:anchor.midY)
                    if kind == .text {
                        underline(note.reviewLines,vertical:sourceWriting.vertical,transform:transform,context:context)
                    } else {
                        // The selection rectangle is only an editing affordance. On paper,
                        // a dot and leader identify the figure without enclosing it.
                        let origin:CGPoint
                        if kind == .point { origin=CGPoint(x:anchor.midX,y:anchor.midY) }
                        else if band { origin=CGPoint(x:anchor.midX,y:edge == "top" ? anchor.maxY : anchor.minY) }
                        else { origin=CGPoint(x:edge == "left" ? anchor.minX : anchor.maxX,y:anchor.midY) }
                        context.setFillColor(color)
                        context.fillEllipse(in:CGRect(x:origin.x-2,y:origin.y-2,width:4,height:4))
                        context.move(to:origin);context.addLine(to:marker);context.strokePath()
                    }
                    context.setLineWidth(0.45);context.move(to:marker)
                    if band {
                        let corridor=edge == "top" ? target.maxY+8 : target.minY-8
                        let end=item.direction.vertical ? box.maxX : box.minX
                        let gutter=end+(item.direction.vertical ? 4 : -4)
                        context.addLine(to:CGPoint(x:marker.x,y:corridor));context.addLine(to:CGPoint(x:gutter,y:corridor))
                        context.addLine(to:CGPoint(x:gutter,y:box.maxY-6));context.addLine(to:CGPoint(x:end,y:box.maxY-6))
                    } else { context.addLine(to:CGPoint(x:edge == "left" ? box.maxX : box.minX,y:box.maxY-6)) }
                    context.strokePath()
                    context.setFillColor(CGColor(gray:1,alpha:1))
                    let circle=CGRect(x:marker.x-6.5,y:marker.y-6.5,width:13,height:13)
                    context.fillEllipse(in:circle);context.strokeEllipse(in:circle)
                    let label=String(format:"%02d",item.number)
                    text(label,x:marker.x-4.5,top:pageSize.height-marker.y-3,fontSize:6,color:color,pageHeight:pageSize.height,context:context)
                    text(label,x:item.direction.vertical ? box.maxX-16 : box.minX,top:pageSize.height-box.maxY,fontSize:9,color:color,pageHeight:pageSize.height,context:context)
                    CommentTypesetter.draw(item.text,direction:item.direction,rect:CGRect(x:item.direction.vertical ? box.minX : box.minX+22,y:box.minY,width:box.width-22,height:box.height-4),color:color,context:context)
                    let sourceIndex=page.annotations.firstIndex(of:note)!
                    notes.append((outputIndex,box,note,pageIndex,sourceIndex))
                    for rect in kind == .text ? note.reviewLines : [note.bounds] {
                        notes.append((outputIndex,rect.applying(transform).insetBy(dx:-2,dy:-3),note,pageIndex,sourceIndex))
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
            note.contents = source.contents
            note.userName = source.userName
            note.color = .clear
            let border = PDFBorder(); border.lineWidth = 0; note.border = border
            note.setValue(sourcePage, forAnnotationKey: sourcePageKey)
            note.setValue(sourceIndex, forAnnotationKey: sourceIndexKey)
            pdf.page(at: index)?.addAnnotation(note)
        }
        // Keep the original PDF inside the PDF for lossless reopening of this arranged view.
        // Visible comments are also standard annotations, readable without this private field.
        let carrier = PDFAnnotation(bounds: .zero, forType: .square, withProperties: nil)
        carrier.shouldDisplay = false; carrier.shouldPrint = false
        carrier.setValue(try document.snapshot(contentType: .pdf).base64EncodedString(), forAnnotationKey: sourceDataKey)
        pdf.page(at: 0)?.addAnnotation(carrier)
        return Rendered(pdf: pdf, sheets: sheets)
    }
}
