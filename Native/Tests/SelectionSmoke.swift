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
        precondition(state.editing && state.active == nil && state.editorAnchor == anchor)
        view.clearSelection()
        coordinator.captureSelection(view)
        precondition(state.selectedBounds == bounds,"opening editor must preserve selection")
        let note=model.add(on:model.pdf.page(at:0)!,side:"auto",selection:state.selectedBounds)
        precondition(note.bounds == bounds,"comment must target selected source coordinates")
        state.editing=false
        coordinator.captureSelection(view)
        precondition(state.selectedBounds == nil && state.selectionAnchor == nil)
        state.beginComment()
        precondition(state.editing && state.editorAnchor.width == 1)
        print("PASS: selection action, anchor, source direction, focus-safe selection retention, clearing and fallback")
    }
}
