import AppKit
import PDFKit

@main struct FocusSmoke {
    static func main() throws {
        let root=CommandLine.arguments[1]
        let data=NSMutableData()
        var media=CGRect(x:0,y:0,width:595,height:842)
        let context=CGContext(consumer:CGDataConsumer(data:data)!,mediaBox:&media,nil)!
        for number in 1...2 {
            context.beginPDFPage(nil)
            CommentTypesetter.draw("原稿を大きく表示 \(number)",direction:.horizontalLTR,rect:CGRect(x:60,y:650,width:450,height:80),color:CGColor(gray:0,alpha:1),context:context,fontSize:22)
            context.endPDFPage()
        }
        context.closePDF()
        let model=ReviewDocument(pdf:PDFDocument(data:data as Data)!)
        let page=model.pdf.page(at:0)!
        let textBounds=page.selection(for:page.bounds(for:.cropBox))!.bounds(for:page)
        let textNote=model.add(on:page,selection:textBounds)
        textNote.contents=String(repeating:"本文の表現を具体的にしましょう。",count:250)
        let area=model.add(on:page,selection:CGRect(x:70,y:300,width:150,height:100),kind:.area)
        area.contents="図の注釈"
        let point=model.add(on:page,selection:CGRect(x:100,y:320,width:8,height:8),kind:.point)
        point.contents="一点の注釈"
        let revision=model.revision
        let state=WorkspaceState();state.rebuild(model)
        precondition(!state.showsMargins && state.rendered!.pdf.pageCount == 2)
        precondition(state.rendered!.pdf.page(at:0)!.bounds(for:.mediaBox).size == CGSize(width:595,height:842))
        precondition(state.rendered!.pdf.findString("原稿を大きく表示",withOptions:[]).count == 2)
        precondition(!(state.rendered!.pdf.string ?? "").contains("図の注釈"),"margin body is not painted over the original")
        let hidden=state.rendered!.pdf.page(at:0)!.reviewComment(at:CGPoint(x:104,y:324))!
        state.hit(hidden)
        precondition(state.active === point && state.editing)
        state.toggleMargins()
        precondition(!state.showsMargins,"cannot hide an active draft by switching presentation")
        state.editing=false;state.active=nil
        state.pageIndex=1
        state.toggleMargins()
        precondition(state.showsMargins && state.sourcePageIndex == 1)
        precondition(state.rendered!.pdf.pageCount > 2,"expanded export includes overflow")
        // A continuation sheet still folds back to the correct original page.
        let continuation=state.rendered!.sheets.indices.filter { state.rendered!.sheets[$0].sourcePage == 0 }.last!
        state.pageIndex=continuation
        state.toggleMargins()
        precondition(!state.showsMargins && state.pageIndex == 0 && state.rendered!.pdf.pageCount == 2)
        precondition(model.revision == revision && page.annotations.count == 3)
        let saved=PDFDocument(data:try A3Exporter.export(model))!
        precondition(saved.page(at:0)!.bounds(for:.mediaBox).width > 1000,"folded UI still exports A3")
        let restored=ReviewDocument(pdf:saved)
        precondition(restored.comments(on:restored.pdf.page(at:0)!).count == 3)
        for rotation in [0,90,180,270] {
            page.rotation=rotation
            page.setBounds(CGRect(x:20,y:30,width:550,height:780),for:.cropBox)
            let rendered=try A3Exporter.renderOriginal(model)
            let sheet=rendered.sheets[0]
            let mapped=point.bounds.applying(sheet.transform)
            let roundtrip=mapped.applying(sheet.transform.inverted())
            precondition(abs(roundtrip.minX-point.bounds.minX)<0.01 && abs(roundtrip.minY-point.bounds.minY)<0.01)
            let hit=rendered.pdf.page(at:0)!.reviewComment(at:mapped.center)!
            precondition(hit.value(forAnnotationKey:A3Exporter.sourceIndexKey) as? Int == 2)
            let box=rendered.pdf.page(at:0)!.bounds(for:.mediaBox)
            precondition(box.size == (rotation % 180 == 0 ? CGSize(width:550,height:780) : CGSize(width:780,height:550)))
        }
        try saved.dataRepresentation()!.write(to:URL(fileURLWithPath:root+"/tmp/pdfs/focus-overflow.pdf"))
        print("PASS: default original-size view, selection text, compact comment hit targets, margin toggle, continuation-page mapping, source preservation, folded A3 export, rotated crop coordinates")
    }
}
