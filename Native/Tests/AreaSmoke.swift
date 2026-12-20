import AppKit
import PDFKit

@main struct AreaSmoke {
    static func main() throws {
        let root=CommandLine.arguments[1]
        let data=NSMutableData()
        var media=CGRect(x:0,y:0,width:595,height:842)
        let context=CGContext(consumer:CGDataConsumer(data:data)!,mediaBox:&media,nil)!
        context.beginPDFPage(nil)
        CommentTypesetter.draw("地域の取り組みを伝える",direction:.horizontalLTR,rect:CGRect(x:48,y:740,width:500,height:55),color:CGColor(gray:0.15,alpha:1),context:context,fontSize:25)
        CommentTypesetter.draw("図表・写真にも、その場所からコメントを。",direction:.horizontalLTR,rect:CGRect(x:48,y:690,width:500,height:45),color:CGColor(gray:0.4,alpha:1),context:context,fontSize:13)
        // A raster-only chart deliberately has no selectable text.
        let chart=CGContext(data:nil,width:1000,height:640,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
        chart.setFillColor(CGColor(red:0.95,green:0.97,blue:0.96,alpha:1)); chart.fill(CGRect(x:0,y:0,width:1000,height:640))
        for (i,h) in [190,280,230,390,440].enumerated() {
            chart.setFillColor(CGColor(red:0.18,green:0.48,blue:0.43,alpha:1))
            chart.fill(CGRect(x:90+i*175,y:80,width:85,height:h))
        }
        CommentTypesetter.draw("参加者数の推移",direction:.horizontalLTR,rect:CGRect(x:60,y:540,width:700,height:65),color:CGColor(gray:0.2,alpha:1),context:chart,fontSize:30)
        context.draw(chart.makeImage()!,in:CGRect(x:48,y:320,width:500,height:320))
        CommentTypesetter.draw("図1　地域イベントへの参加者数",direction:.horizontalLTR,rect:CGRect(x:48,y:265,width:500,height:40),color:CGColor(gray:0.3,alpha:1),context:context,fontSize:13)
        context.endPDFPage();context.closePDF()
        try (data as Data).write(to:URL(fileURLWithPath:root+"/tmp/pdfs/figure-source.pdf"))
        for rotation in [0,90,180,270] {
            let model=ReviewDocument(pdf:PDFDocument(data:data as Data)!)
            model.pdf.page(at:0)!.rotation=rotation
            let state=WorkspaceState();state.rebuild(model)
            let view=ReviewPDFView(frame:CGRect(x:0,y:0,width:1000,height:800))
            let coordinator=PDFCoordinator(state:state)
            configure(view,coordinator:coordinator);update(view,state:state)
            let sheet=state.rendered!.sheets[0],page=state.rendered!.pdf.page(at:0)!
            let source=CGRect(x:100,y:350,width:260,height:240)
            // Exercise the same viewport coordinates as the iPad touch layer.
            let target=view.convert(source.applying(sheet.transform),from:page)
            let start=CGPoint(x:target.maxX,y:target.maxY)
            state.startRegionSelection()
            state.selectRegion(from:start,to:start,finished:true)
            precondition(state.editing && state.selectedKind == .point)
            state.endEditing()
            state.startRegionSelection()
            state.selectRegion(from:start,to:target.origin,finished:false)
            precondition(state.draggingRegion && !state.editing)
            state.selectRegion(from:start,to:target.origin,finished:true)
            precondition(state.editing && state.selectedKind == .area)
            precondition(abs(state.selectedBounds!.minX-source.minX)<0.01)
            state.endEditing()
            state.captureRegion(view,page:page,rect:source.applying(sheet.transform),kind:.area)
            precondition(abs(state.selectedBounds!.minX-source.minX)<0.01 && abs(state.selectedBounds!.height-source.height)<0.01)
            precondition(state.selectedKind == .area && state.selectionAnchor != nil)
            state.beginComment();view.clearSelection();coordinator.captureSelection(view)
            precondition(state.editing && state.selectedKind == .area)
            let note=model.add(on:model.pdf.page(at:0)!,side:"auto",selection:state.selectedBounds,kind:state.selectedKind)
            note.contents="縦軸の単位と、集計期間を追記しましょう。"
            precondition(note.type == "Square" && note.border?.lineWidth == 0)
            let exported=try A3Exporter.export(model)
            let reopened=ReviewDocument(pdf:PDFDocument(data:exported)!)
            let restored=reopened.comments(on:reopened.pdf.page(at:0)!)[0]
            precondition(restored.value(forAnnotationKey:ReviewDocument.anchorKindKey) as? String == "area")
            precondition(abs(restored.bounds.minX-source.minX)<0.01 && restored.contents==note.contents)
            if rotation == 0 { try exported.write(to:URL(fileURLWithPath:root+"/tmp/pdfs/figure-source_添削済.pdf")) }
            state.editing=false;state.clearSelection()
            let outside=sheet.target.insetBy(dx:-100,dy:-100)
            state.captureRegion(view,page:page,rect:outside,kind:.area)
            precondition(abs(state.selectedBounds!.width-595)<0.01 && abs(state.selectedBounds!.height-842)<0.01)
            let point=CGRect(x:120,y:440,width:6,height:6)
            state.captureRegion(view,page:page,rect:point.applying(sheet.transform),kind:.point)
            let pointNote=model.add(on:model.pdf.page(at:0)!,side:"auto",selection:state.selectedBounds,kind:.point)
            pointNote.contents="一点へのコメント"
            let rendered=try A3Exporter.render(model)
            let mapped=point.center.applying(rendered.sheets[0].transform)
            let hit=rendered.pdf.page(at:0)!.reviewComment(at:mapped)
            precondition(hit?.value(forAnnotationKey:A3Exporter.sourceIndexKey) as? Int == 1,"point inside an area must win hit testing")
            let roundtrip=ReviewDocument(pdf:PDFDocument(data:try A3Exporter.export(model))!)
            precondition(roundtrip.comments(on:roundtrip.pdf.page(at:0)!).contains { $0.value(forAnnotationKey:ReviewDocument.anchorKindKey) as? String == "point" })
        }
        print("PASS: area/point anchors, four rotations, clipping, borderless PDF annotations and lossless reopening")
    }
}
