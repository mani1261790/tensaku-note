import AppKit
import PDFKit
import CoreText

@main struct WritingSmoke {
 static func main() throws {
    let data=NSMutableData(); var media=CGRect(x:0,y:0,width:595,height:842)
    let context=CGContext(consumer:CGDataConsumer(data:data)!,mediaBox:&media,nil)!
    context.beginPDFPage(nil)
    let heading=CGRect(x:60,y:745,width:475,height:40)
    let body=CGRect(x:300,y:300,width:230,height:390)
    CommentTypesetter.draw("地域の学びをつなぐ新聞　横書きの見出し",direction:.horizontalLTR,rect:heading,color:CGColor(gray:0.1,alpha:1),context:context,fontSize:18)
    let article="地域の図書館では、新しい学びの取り組みが始まっています。子どもたちは身近な自然を観察し、気づいたことを文章にまとめました。『発見を伝える』ことを通して、互いの考えを深めています。"
    CommentTypesetter.draw(String(repeating:article,count:3),direction:.verticalRTL,rect:body,color:CGColor(gray:0.1,alpha:1),context:context,fontSize:16)
    CommentTypesetter.draw("編集部から\n開催日と参加方法は、図書館の窓口で確認できます。",direction:.horizontalLTR,rect:CGRect(x:60,y:400,width:180,height:120),color:CGColor(gray:0.2,alpha:1),context:context,fontSize:14)
    context.endPDFPage();context.closePDF()
    let source=PDFDocument(data:data as Data)!
    try (data as Data).write(to:URL(fileURLWithPath:"tmp/pdfs/mixed-writing-source.pdf"))
    let page=source.page(at:0)!
    let h=WritingDirection.infer(page:page,bounds:heading)
    let v=WritingDirection.infer(page:page,bounds:body)
    print("detected: heading=\(h), body=\(v)")
    precondition(h == .horizontalLTR,"heading=\(h)")
    precondition(v == .verticalRTL,"body=\(v)")
    precondition(WritingDirection.infer(page:page,bounds:CGRect(x:0,y:0,width:20,height:20)) == .unknown)
    let model=ReviewDocument(pdf:source)
    func add(_ rect:CGRect,_ direction:WritingDirection,_ text:String,_ comment:String="auto") -> PDFAnnotation {
        let note=model.add(on:page,selection:rect)
        note.contents=text
        note.setValue(direction.rawValue,forAnnotationKey:ReviewDocument.writingKey)
        note.setValue(comment,forAnnotationKey:ReviewDocument.commentWritingKey)
        return note
    }
    let headline=add(CGRect(x:60,y:773,width:210,height:12),h,"何を紹介する記事か、見出しで具体的に伝えましょう。")
    let vertical=add(CGRect(x:514,y:550,width:12,height:130),v,"「新しい取り組み」の内容を、具体例とともに説明しましょう。句読点や括弧も縦書きで表示します。")
    vertical.color=NSColor(red:0.18,green:0.4,blue:0.62,alpha:1)
    let override=add(CGRect(x:486,y:420,width:12,height:150),v,"開催日は2026年12月。URLや英数字を含む説明は、このコメントだけ横書きにできます。",WritingDirection.horizontalLTR.rawValue)
    precondition(headline.commentFont == .textbook)
    precondition(WritingDirection.unknown.commentDirection(for:nil) == .horizontalLTR)
    precondition(WritingDirection.verticalLTR.commentDirection(for:nil) == .verticalLTR)
    // An old annotation has no font key and should keep its original appearance.
    headline.removeValue(forAnnotationKey:ReviewDocument.commentFontKey)
    precondition(headline.commentFont == .gothic)
    override.commentFont = .mincho
    let automatic=try A3Exporter.render(model)
    let original=automatic.sheets[0].target
    let margins=automatic.pdf.page(at:0)!.annotations.filter { $0.contents != nil && !$0.bounds.intersects(original) }
    precondition(margins.count==3 && margins.allSatisfy { $0.bounds.maxX<=original.minX || $0.bounds.minX>=original.maxX })
    precondition(abs(original.minY)<0.01,"no top/bottom reserve for vertical text on a portrait sheet")
    override.setValue("top",forAnnotationKey:ReviewDocument.sideKey)
    let rendered=try A3Exporter.render(model)
    precondition(model.commentWriting(of:vertical,on:page) == .verticalRTL)
    precondition(model.commentWriting(of:override,on:page) == .horizontalLTR)
    let output=try A3Exporter.export(model)
    try output.write(to:URL(fileURLWithPath:"output/pdf/混在原稿_添削済.pdf"))
    let restored=ReviewDocument(pdf:PDFDocument(data:output)!)
    let restoredPage=restored.pdf.page(at:0)!
    precondition(restored.comments(on:restoredPage).count == 3)
    precondition(restored.commentWriting(of:restoredPage.annotations[1],on:restoredPage) == .verticalRTL)
    precondition(restored.commentWriting(of:restoredPage.annotations[2],on:restoredPage) == .horizontalLTR)
    precondition(restored.comments(on:restoredPage).map(\.commentFont) == [.gothic,.textbook,.mincho])
    let target=rendered.sheets[0].target
    let boxes=rendered.pdf.page(at:0)!.annotations.filter { $0.contents != nil && !$0.bounds.intersects(target) }
    precondition(boxes.count==3)
    precondition(boxes.contains { $0.bounds.maxX<=target.minX || $0.bounds.minX>=target.maxX })
    precondition(boxes.contains { $0.bounds.minY>=target.maxY || $0.bounds.maxY<=target.minY })
    for i in boxes.indices { for j in boxes.indices where j>i { precondition(!boxes[i].bounds.intersects(boxes[j].bounds)) } }
    let text=String(repeating:"縦書きの長文です。「保存」後にも全文を保持します。ABC123。\n",count:40)
    for direction in [WritingDirection.verticalRTL,.verticalLTR,.horizontalLTR,.horizontalRTL] {
        for style in CommentFont.allCases {
            let limit=CGSize(width:100,height:120)
            let chunks=CommentTypesetter.chunks(text,direction:direction,size:limit,style:style)
            precondition(chunks.count>1 && chunks.joined()==text)
            for chunk in chunks {
                let size=CommentTypesetter.fittedSize(chunk,direction:direction,limit:limit,style:style)
                let frame=CommentTypesetter.frame(chunk,direction:direction,rect:CGRect(origin:.zero,size:size),color:CGColor(gray:0,alpha:1),style:style)
                precondition(CTFrameGetVisibleStringRange(frame).length == (chunk as NSString).length)
            }
        }
    }
    model.rotate(pageAt:0,clockwise:true)
    precondition(model.sourceWriting(of:vertical,on:page) == .verticalRTL)
    precondition(model.commentWriting(of:vertical,on:page) == .verticalRTL)
    _=try A3Exporter.export(model)
    let thumb=rendered.pdf.page(at:0)!.thumbnail(of:CGSize(width:1191,height:842),for:.mediaBox)
    try NSBitmapImageRep(data:thumb.tiffRepresentation!)!.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"output/pdf/混在原稿_添削済.png"))
    print("PASS: mixed direction inference, per-comment override, four-edge layout, no overlap, pagination text preservation, PDF roundtrip, rotation stability")
    _=headline
 }
}
