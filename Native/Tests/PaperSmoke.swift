import AppKit
import PDFKit

@main struct PaperSmoke {
    static func main() throws {
        let mm=A3Exporter.mm
        let sizes:[(CGFloat,CGFloat,CGFloat)] = [(105,148,210),(148,210,297),(210,297,420),
                                                (297,420,594),(420,594,841),(182,257,364),(176,250,353)]
        for (w,h,next) in sizes {
            for rotated in [false,true] {
                let original=CGSize(width:(rotated ? h : w)*mm,height:(rotated ? w : h)*mm)
                let paper=A3Exporter.paperSize(for:original)
                precondition(paper.width==(rotated ? h : next)*mm && paper.height==(rotated ? next : h)*mm)
            }
        }
        let data=NSMutableData()
        var media=CGRect(x:0,y:0,width:148*mm,height:210*mm)
        let context=CGContext(consumer:CGDataConsumer(data:data)!,mediaBox:&media,nil)!
        for landscape in [false,true] {
            var box=CGRect(origin:.zero,size:landscape ? CGSize(width:media.height,height:media.width) : media.size)
            context.beginPDFPage([kCGPDFContextMediaBox as String:Data(bytes:&box,count:MemoryLayout<CGRect>.size)] as CFDictionary)
            context.setFillColor(CGColor(red:0.96,green:0.975,blue:0.975,alpha:1))
            context.fill(box)
            func draw(_ text:String,x:CGFloat,y:CGFloat,size:CGFloat) {
                A3Exporter.text(text,x:x,top:y,fontSize:size,pageHeight:box.height,context:context)
            }
            draw("図書室だより",x:32,y:28,size:23)
            draw("春の読書会",x:32,y:66,size:13)
            draw("四月の読書会では、",x:32,y:box.height*0.29,size:13)
            draw("好きな一冊を紹介します。",x:box.width-190,y:box.height*0.29,size:13)
            draw("持ち物は筆記用具と",x:32,y:box.height*0.7,size:13)
            draw("紹介したい本です。",x:box.width-190,y:box.height*0.7,size:13)
            context.endPDFPage()
        }
        context.closePDF()
        let model=ReviewDocument(pdf:PDFDocument(data:data as Data)!)
        let labels=["四月の読書会","好きな一冊","筆記用具","紹介したい本"]
        let bodies=["何日の開催か明記してください。","一人何分くらい話せますか。","鉛筆でもよいか補足しましょう。","電子書籍も持ち込めますか。"]
        for i in 0...1 {
            let page=model.pdf.page(at:i)!
            for j in labels.indices {
                let sel=model.pdf.findString(labels[j],withOptions:[])[i]
                let note=model.add(on:page,selection:sel.bounds(for:page))
                note.contents=bodies[j]
                note.commentFont=CommentFont.allCases[i==0 ? j : [2,0,3,1][j]]
                let vertical=i==0 ? j>=2 : j%2==1
                note.setValue((vertical ? WritingDirection.verticalRTL : .horizontalLTR).rawValue,
                              forAnnotationKey:ReviewDocument.commentWritingKey)
            }
            let lines=model.pdf.findString("春の",withOptions:[])[i].selectionsByLine().map{$0.bounds(for:page)}
            model.strike(on:page,lines:lines,vertical:false,color:.systemRed)
            precondition(model.comments(on:page).count==4)
        }
        let result=try A3Exporter.render(model)
        precondition(result.pdf.pageCount==2)
        for (i,sheet) in result.sheets.enumerated() {
            let page=result.pdf.page(at:i)!
            let paper=page.bounds(for:.mediaBox)
            precondition(abs(paper.width-(i==0 ? 297 : 210)*mm)<0.01)
            let target=sheet.target
            let notes=page.annotations.filter { $0.contents != nil && !$0.bounds.intersects(target) && !$0.bounds.isEmpty }
            precondition(notes.count==4)
            for j in bodies.indices {
                let box=notes.first{$0.contents==bodies[j]}!.bounds
                precondition(paper.contains(box))
                if i==0 { precondition(j%2==0 ? box.maxX<target.minX : box.minX>target.maxX) }
                else { precondition(j<2 ? box.minY>target.maxY : box.maxY<target.minY) }
                precondition(notes.filter{$0.bounds.intersects(box)}.count==1)
            }
        }
        let saved=try A3Exporter.export(model)
        try saved.write(to:URL(fileURLWithPath:"tmp/pdfs/paper-matrix.pdf"))
        let pdf=PDFDocument(data:saved)!
        let restored=ReviewDocument(pdf:pdf)
        let folded=try A3Exporter.renderOriginal(restored)
        for i in 0...1 {
            for version in [pdf,restored.pdf,folded.pdf] {
                precondition(version.page(at:i)!.annotations.filter(\.isReviewStrike).count==1)
            }
            let source=restored.pdf.page(at:i)!
            precondition(restored.comments(on:source).count==4)
            let original=model.pdf.page(at:i)!
            precondition(restored.comments(on:source).map(\.commentFont)==model.comments(on:original).map(\.commentFont))
            let mark=source.annotations.first(where: \.isReviewStrike)!
            source.removeAnnotation(mark)
            let removed=try A3Exporter.render(restored)
            precondition(!removed.pdf.page(at:i)!.annotations.contains(where: \.isReviewStrike))
        }
        // A small trimmed page uses a scaled layout. Verify that the hit
        // rectangles and standard strikeouts still land in physical PDF space.
        let small=ReviewDocument()
        let page=small.pdf.page(at:0)!
        page.setBounds(CGRect(x:14,y:20,width:180,height:250),for:.cropBox)
        let anchor=CGRect(x:44,y:82,width:8,height:8)
        small.add(on:page,selection:anchor,kind:.point).contents="確認"
        let lines=[CGRect(x:85,y:110,width:13,height:92),CGRect(x:66,y:130,width:13,height:72)]
        small.strike(on:page,lines:lines,vertical:true,color:.systemRed)
        for rotation in [0,90,180,270] {
            page.rotation=rotation
            let rendered=try A3Exporter.render(small)
            let sheet=rendered.sheets[0]
            let outputPage=rendered.pdf.page(at:0)!
            let strike=outputPage.annotations.first(where: \.isReviewStrike)!
            precondition(strike.strikeVertical == (rotation%180 == 0))
            precondition(strike.reviewLines.count==2)
            for line in lines {
                precondition(strike.reviewLines.contains { $0.contains(line.center.applying(sheet.transform)) })
            }
            precondition(outputPage.annotations.contains {
                $0.contents=="確認" && $0.bounds.contains(anchor.center.applying(sheet.transform))
            })
            precondition(abs(sheet.target.width-page.reviewSize.width)<0.01)
        }
        print("PASS: paper sizes, mixed orientation, eight combinations of edge and writing, independent strikeout round trip")
    }
}
