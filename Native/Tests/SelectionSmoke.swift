import AppKit
import PDFKit

@main struct SelectionSmoke {
    static func main() throws {
        let data=NSMutableData()
        var media=CGRect(x:0,y:0,width:595,height:842)
        let context=CGContext(consumer:CGDataConsumer(data:data)!,mediaBox:&media,nil)!
        context.beginPDFPage(nil)
        CommentTypesetter.draw("選択した部分へコメントを追加します。",direction:.horizontalLTR,rect:CGRect(x:50,y:650,width:480,height:80),color:CGColor(gray:0,alpha:1),context:context,fontSize:18)
        context.endPDFPage();context.closePDF()
        let model=ReviewDocument(pdf:PDFDocument(data:data as Data)!)
        let state=WorkspaceState();state.rebuild(model)
        let view=ReviewPDFView(frame:CGRect(x:0,y:0,width:1000,height:800))
        let coordinator=PDFCoordinator(state:state)
        configure(view,coordinator:coordinator)
        update(view,state:state)
        let selection=state.rendered!.pdf.findString("選択した部分",withOptions:[]).first!
        view.setCurrentSelection(selection,animate:false)
        coordinator.captureSelection(view)
        precondition(state.selectedBounds != nil && state.selectionAnchor != nil)
        precondition(state.selectedWriting == .horizontalLTR)
        let bounds=state.selectedBounds!, anchor=state.selectionAnchor!
        state.beginComment()
        precondition(state.editing && state.active == nil && state.editorAnchor == anchor.intersection(view.bounds))
        view.clearSelection()
        coordinator.captureSelection(view)
        precondition(state.selectedBounds == bounds,"opening editor must preserve selection")
        let note=model.add(on:model.pdf.page(at:0)!,side:"auto",selection:state.selectedBounds)
        precondition(note.bounds == bounds,"comment must target selected source coordinates")
        state.endEditing()
        coordinator.captureSelection(view)
        precondition(state.selectedBounds == nil && state.selectionAnchor == nil)
        state.beginComment()
        precondition(!state.editing && state.choosingRegion && state.selectedBounds == nil)
        let viewport=CGRect(x:0,y:0,width:800,height:500)
        for selection in [CGRect(x:760,y:475,width:60,height:25),CGRect(x:-80,y:-80,width:100,height:160),
                          CGRect(x:0,y:455,width:820,height:55),CGRect(x:0,y:0,width:800,height:42)] {
            let location=WorkspaceState.actionPosition(for:selection,in:viewport.size)!
            let button=CGRect(x:location.x-22,y:location.y-22,width:44,height:44)
            precondition(viewport.contains(button) && !selection.intersects(button))
        }
        precondition(WorkspaceState.actionPosition(for:viewport.offsetBy(dx:801,dy:0),in:viewport.size) == nil)
        let line=CGRect(x:79,y:52,width:244,height:57)
        let rest=CGRect(x:323,y:52,width:135,height:57)
        let free=WorkspaceState.actionPosition(for:line,in:viewport.size,occupied:rest.intersects)!
        precondition(free.y < line.minY,"avoid covering the next character")
        view.autoScales=false
        view.scaleFactor=2.4
        let originalScale=view.scaleFactor
        state.toggleMargins()
        update(view,state:state)
        state.fitPage()
        state.toggleMargins()
        precondition(state.pendingScale==originalScale)
        print("PASS: selection action, anchor, source direction, focus-safe selection retention, clearing and fallback")
    }
}
