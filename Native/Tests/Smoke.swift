import Foundation
import PDFKit

@main
struct Smoke {
    static func checkLandscapeSlides() throws {
        let data=NSMutableData()
        var slide=CGRect(x:0,y:0,width:960,height:540)
        let context=CGContext(consumer:CGDataConsumer(data:data)!,mediaBox:&slide,nil)!
        for _ in 0..<3 { context.beginPDFPage(nil); context.endPDFPage() }
        context.closePDF()
        let model=ReviewDocument(pdf:PDFDocument(data:data as Data)!)
        let baseline=try A3Exporter.render(model).sheets[0]
        let region=CGRect(x:780,y:230,width:50,height:120)
        let note=model.add(on:model.pdf.page(at:0)!,selection:region,kind:.area)
        note.contents="図の説明"
        let third=model.pdf.page(at:2)!
        let text=model.add(on:third,selection:CGRect(x:60,y:60,width:250,height:20))
        text.setValue(WritingDirection.horizontalLTR.rawValue,forAnnotationKey:ReviewDocument.writingKey)
        text.contents="本文"
        model.add(on:third,selection:region,kind:.point).contents=String(repeating:"補足行\n",count:80)
        let result=try A3Exporter.render(model)
        precondition(result.sheets.count>3,"long slide comments continue onto another sheet")
        precondition(result.pdf.string!.components(separatedBy:"補足行").count-1 == 80,
                     "all comment lines must remain visible on continuation sheets")
        for (index,sheet) in result.sheets.enumerated() {
            let paper=result.pdf.page(at:index)!.bounds(for:.mediaBox)
            precondition(abs(paper.width-960)<0.01 && abs(paper.height-1080)<0.01)
            let boxes=result.pdf.page(at:index)!.annotations.filter { $0.contents != nil && !$0.bounds.intersects(sheet.target) }
            precondition(boxes.allSatisfy { $0.bounds.minY>=sheet.target.maxY || $0.bounds.maxY<=sheet.target.minY })
            if index==2 { precondition(boxes.contains { $0.contents == text.contents && $0.bounds.maxY<=sheet.target.minY }) }
            precondition(sheet.target == baseline.target && sheet.transform == baseline.transform,
                         "automatic, blank, mixed and continuation sheets must use the same slide scale")
            precondition(abs(sheet.target.width-paper.width)<0.01 && abs(sheet.target.width/sheet.target.height-16.0/9)<0.001)
        }
        let first=result.pdf.page(at:0)!
        precondition(first.annotations.contains { $0.contents == note.contents && $0.bounds.minY > baseline.target.maxY && $0.bounds.maxY < baseline.target.maxY+60 })
        let restored=ReviewDocument(pdf:PDFDocument(data:try A3Exporter.export(model))!)
        precondition(restored.pdf.pageCount == 3 && restored.pdf.page(at:0)!.bounds(for:.cropBox) == slide)
        precondition(restored.comments(on:restored.pdf.page(at:0)!).first?.bounds == region)
        let rotatedPage=model.pdf.page(at:1)!
        let vertical=model.add(on:rotatedPage,selection:region)
        vertical.setValue(WritingDirection.verticalRTL.rawValue,forAnnotationKey:ReviewDocument.writingKey)
        vertical.contents="縦書き"
        for rotation in [0,90,180,270] {
            rotatedPage.rotation=rotation
            let rotated=try A3Exporter.render(model)
            let box=rotated.sheets[1].target
            let paper=rotated.pdf.page(at:1)!
            let margin=paper.annotations.first { $0.contents==vertical.contents && !$0.bounds.intersects(box) }!.bounds
            if rotation % 180 == 0 {
                precondition(abs(box.minX)<0.01 && (margin.minY>=box.maxY || margin.maxY<=box.minY))
            } else {
                precondition(abs(box.minY)<0.01 && (margin.minX>=box.maxX || margin.maxX<=box.minX))
            }
        }
        print("PASS: page orientation controls margins for text, figures, points, blank and continuation sheets")
    }

    static func main() throws {
        try checkLandscapeSlides()
        precondition(ReviewDocument.reviewFilename(for:URL(fileURLWithPath:"/tmp/推薦書類.pdf")) == "推薦書類_添削済")
        precondition(ReviewDocument.reviewFilename(for:URL(fileURLWithPath:"/tmp/推薦書類_添削済.pdf")) == "推薦書類_添削済")
        let root=URL(fileURLWithPath:CommandLine.arguments[1])
        let data=NSMutableData()
        var bounds=CGRect(x:0,y:0,width:595.2756,height:841.8898)
        let context=CGContext(consumer:CGDataConsumer(data:data)!,mediaBox:&bounds,nil)!
        for _ in 0..<2 { context.beginPDFPage(nil); context.endPDFPage() }
        context.closePDF()
        let pdf=PDFDocument(data:data as Data)!, page=pdf.page(at:0)!
        let model=ReviewDocument(pdf:pdf)
        let a=model.add(on:page,side:"left",selection:CGRect(x:55,y:675,width:350,height:20))
        a.contents="具体的な経験を一つ挙げると、より伝わります。"
        let b=model.add(on:page,side:"right",selection:nil)
        b.contents="よい視点です。自分の言葉で説明できています。"
        let saved=try model.snapshot(contentType:.pdf)
        let savedURL=root.appendingPathComponent("tmp/pdfs/native-comments.pdf")
        try saved.write(to:savedURL)
        let reopened=PDFDocument(data:saved)!
        let second=ReviewDocument(pdf:reopened)
        let imported=second.comments(on:reopened.page(at:0)!)
        precondition(imported.count==2,"round trip comment count")
        precondition(imported[0].contents==a.contents,"round trip content")
        precondition(second.placement(of:imported[0])=="left","side persistence")
        precondition(second.placement(of:imported[1])=="right","side persistence")
        let output=try A3Exporter.export(model)
        try output.write(to:root.appendingPathComponent("tmp/pdfs/native-a3.pdf"))
        let exported=PDFDocument(data:output)!
        precondition(exported.pageCount==2)
        precondition(abs(exported.page(at:0)!.bounds(for:.mediaBox).width-A3Exporter.size.width)<0.01)
        precondition(exported.string!.contains("具体的な経験"))
        let restored=ReviewDocument(pdf:exported)
        precondition(restored.pdf.pageCount==2,"arranged PDF restores original pages")
        precondition(abs(restored.pdf.page(at:0)!.bounds(for:.mediaBox).width-595.2756)<0.01,"does not wrap A3 again")
        precondition(restored.comments(on:restored.pdf.page(at:0)!).count==2,"standard comments survive arranged reopen")
        let standard=exported.page(at:0)!.annotations.filter { $0.contents != nil }
        precondition(standard.contains { $0.contents==a.contents },"export keeps standard PDF annotation contents")
        precondition(standard.contains { $0.bounds.maxX < 105*A3Exporter.mm },"comment hit area lies on the paper margin")
        let rendered=try A3Exporter.render(model)
        let originalRect=CGRect(x:55,y:675,width:350,height:20)
        let back=originalRect.applying(rendered.sheets[0].transform).applying(rendered.sheets[0].transform.inverted())
        precondition(abs(back.minX-originalRect.minX)<0.001,"selection transform round trip")
        let beforeRotation=page.rotation
        let secondRotation=model.pdf.page(at:1)!.rotation
        let originalAnnotationBounds=a.bounds
        model.rotate(pageAt:0,clockwise:true)
        precondition(page.rotation == (beforeRotation+90)%360)
        precondition(model.pdf.page(at:1)!.rotation == secondRotation,"only current page rotates")
        let rotatedRender=try A3Exporter.render(model)
        precondition(abs(rotatedRender.sheets[0].transform.b)>0.1,"render transform rotates original and annotations")
        precondition(rotatedRender.sheets[0].target.width > rotatedRender.sheets[0].target.height)
        let rotatedTarget=rotatedRender.sheets[0].target
        let autoA4=ReviewDocument()
        autoA4.rotate(pageAt:0,clockwise:true)
        let autoTarget=try A3Exporter.render(autoA4).sheets[0].target
        precondition(abs(autoTarget.width-297*A3Exporter.mm)<0.01,"rotated A4 stays at full size with automatic margins")
        let marginNotes=rotatedRender.pdf.page(at:0)!.annotations.filter { $0.contents != nil && !$0.bounds.intersects(rotatedTarget) }
        precondition(!marginNotes.isEmpty,"landscape margin comments exist")
        precondition(marginNotes.allSatisfy { $0.bounds.maxX <= rotatedTarget.minX || $0.bounds.minX >= rotatedTarget.maxX },"explicit left/right placement survives rotation")
        let rotatedSaved=ReviewDocument(pdf:PDFDocument(data:try A3Exporter.export(model))!)
        precondition(rotatedSaved.pdf.page(at:0)!.rotation == page.rotation,"rotation survives export/reopen")
        precondition(a.bounds == originalAnnotationBounds,"annotation remains in source coordinates")
        model.rotate(pageAt:0,clockwise:false)
        precondition(page.rotation == beforeRotation,"opposite rotation restores page")
        b.contents=(0..<160).map{ "長文確認 \($0)" }.joined(separator:"\n")
        let long=try A3Exporter.export(model)
        try long.write(to:root.appendingPathComponent("tmp/pdfs/native-overflow.pdf"))
        let longDoc=PDFDocument(data:long)!
        precondition(longDoc.pageCount>3)
        for i in 0..<160 { precondition(longDoc.string!.contains("長文確認 \(i)"),"missing line \(i)") }
        for i in 0..<longDoc.pageCount { precondition(abs(longDoc.page(at:i)!.bounds(for:.mediaBox).height-A3Exporter.size.height)<0.01) }
        print("PASS: standard annotation save/reopen, sides, A3 size, Japanese, overflow completeness")
    }
}
