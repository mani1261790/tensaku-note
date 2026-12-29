import AppKit
import PDFKit

@main struct SelectionSmoke {
    static func main() throws {
        let data=NSMutableData()
        var media=CGRect(x:0,y:0,width:595,height:842)
        let context=CGContext(consumer:CGDataConsumer(data:data)!,mediaBox:&media,nil)!
        context.beginPDFPage(nil)
        CommentTypesetter.draw("選択した部分へコメントを追加します。",direction:.horizontalLTR,rect:CGRect(x:50,y:650,width:480,height:80),color:CGColor(gray:0,alpha:1),context:context,fontSize:18)
        CommentTypesetter.draw("二行目の途中まで選びます。",direction:.horizontalLTR,rect:CGRect(x:50,y:610,width:480,height:80),color:CGColor(gray:0,alpha:1),context:context,fontSize:18)
        context.endPDFPage();context.closePDF()
        try checkDrag(data as Data)
        checkEditing(data as Data)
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
            let size=WorkspaceState.actionSize
            let button=CGRect(x:location.x-size.width/2,y:location.y-size.height/2,width:size.width,height:size.height)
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

    static func checkEditing(_ data:Data) {
        for strike in [false,true] {
            let model=ReviewDocument(pdf:PDFDocument(data:data)!)
            let page=model.pdf.page(at:0)!
            let state=WorkspaceState()
            let view=ReviewPDFView(frame:CGRect(x:0,y:0,width:1000,height:800))
            let coordinator=PDFCoordinator(state:state)
            configure(view,coordinator:coordinator)
            func refresh() {
                state.rebuild(model)
                update(view,state:state)
            }
            func selectText() {
                let selection=state.rendered!.pdf.findString("選択した部分",withOptions:[]).first!
                precondition(state.captureText(selection,in:view))
            }
            func openNote() {
                refresh()
                let display=state.rendered!.pdf.page(at:0)!
                let mark=display.annotations.first { $0.value(forAnnotationKey:A3Exporter.sourceIndexKey) != nil }!
                state.hit(mark)
                precondition(state.active === page.annotations.first && state.draft?.isStrike == strike)
            }
            refresh()
            selectText()
            state.beginComment()
            state.draft!.text="  \n"
            state.commitEditing()
            precondition(!state.editing && page.annotations.isEmpty && model.revision == 0)
            selectText()
            if strike {
                state.strikeSelection()
            } else {
                state.beginComment()
                state.draft!.text="確認"
                state.commitEditing()
            }
            state.commitEditing()
            precondition(!state.editing && page.annotations.count == 1)
            let note=page.annotations[0]
            if !strike { note.setValue("left",forAnnotationKey:ReviewDocument.sideKey) }
            let revision=model.revision
            openNote()
            state.draft!.color = .blue
            state.endEditing()
            state.commitEditing()
            precondition(model.revision == revision)
            openNote()
            state.commitEditing()
            precondition(model.revision == revision)
            if !strike {
                openNote()
                state.draft!.text=""
                state.commitEditing()
                precondition(note.contents == "確認" && model.revision == revision)
            }
            openNote()
            state.draft!.color = .green
            state.commitEditing()
            precondition(model.revision > revision && page.annotations.count == 1)
            if !strike { precondition(note.value(forAnnotationKey:ReviewDocument.sideKey) as? String == "left") }
            openNote()
            state.deleteActive()
            state.commitEditing()
            precondition(!state.editing && page.annotations.isEmpty && state.removal?.annotation === note)
            refresh()
            state.undoDeletion()
            state.undoDeletion()
            precondition(page.annotations.count == 1 && page.annotations.first === note && state.removal == nil)
            openNote()
            state.endEditing()
        }
        print("PASS: blank and unchanged drafts, cancel, recolor, common deletion and undo for both annotation types")
    }

    static func checkDrag(_ data:Data) throws {
        let model=ReviewDocument(pdf:PDFDocument(data:data)!)
        let state=WorkspaceState()
        let view=ReviewPDFView(frame:CGRect(x:0,y:0,width:1000,height:800))
        let coordinator=PDFCoordinator(state:state)
        configure(view,coordinator:coordinator)
        state.rebuild(model)
        update(view,state:state)
        let pdf=state.rendered!.pdf
        let page=pdf.page(at:0)!
        func center(_ text:String) -> CGPoint {
            let rect=pdf.findString(text,withOptions:[]).first!.bounds(for:page)
            return view.convert(rect.center,from:page)
        }
        let start=center("部"),end=center("途")
        precondition(view.reviewCursor(at:start) == .iBeam)
        let button=NSView(frame:CGRect(x:start.x-18,y:start.y-18,width:36,height:36))
        view.addSubview(button)
        view.selectionButton=button
        precondition(view.reviewCursor(at:start) == .pointingHand)
        precondition(!view.handlePointer(.leftMouseDown,at:start) && !state.draggingRegion)
        precondition(view.reviewCursor(at:CGPoint(x:button.frame.maxX+1,y:start.y)) != .pointingHand)
        button.setFrameOrigin(CGPoint(x:start.x+50,y:start.y))
        precondition(view.reviewCursor(at:start) == .iBeam)
        precondition(view.reviewCursor(at:button.frame.center) == .pointingHand)
        button.setFrameOrigin(CGPoint(x:start.x-18,y:start.y-18))
        button.isHidden=true
        precondition(view.reviewCursor(at:start) == .iBeam)
        button.isHidden=false
        button.removeFromSuperview()
        precondition(view.reviewCursor(at:start) == .iBeam)
        let outside=view.convert(CGPoint(x:-20,y:50),from:page)
        precondition(state.dragTarget(at:outside) == nil)
        precondition(state.dragTarget(at:start)?.glyph != nil)
        let firstLine=pdf.findString("選択した部分へコメントを追加します。",withOptions:[]).first!.bounds(for:page)
        let blank=view.convert(CGPoint(x:firstLine.minX-1,y:firstLine.midY),from:page)
        let target=state.dragTarget(at:blank)!
        precondition(view.reviewCursor(at:blank) == .crosshair)
        precondition(target.glyph == nil,"whitespace next to a character should start a rectangle")
        view.setCurrentSelection(pdf.findString("選択",withOptions:[]).first!,animate:false)
        coordinator.captureSelection(view)
        precondition(view.handlePointer(.leftMouseDown,at:blank))
        precondition(view.handlePointer(.leftMouseDragged,at:start))
        precondition(state.draggingRegion && !state.choosingRegion && !state.editing)
        precondition(view.handlePointer(.leftMouseUp,at:end))
        precondition(state.editing && state.selectedKind == .area && !state.draggingRegion)
        precondition(state.selectedText == nil && state.selectedLines.isEmpty)
        state.endEditing()
        precondition(view.handlePointer(.leftMouseDown,at:blank))
        precondition(view.handlePointer(.leftMouseUp,at:blank))
        precondition(!state.editing && !state.draggingRegion && state.selectedBounds == nil)
        precondition(!view.handlePointer(.leftMouseDown,at:start))
        precondition(!view.handlePointer(.leftMouseDragged,at:blank))
        precondition(!view.handlePointer(.leftMouseUp,at:blank))
        precondition(!state.draggingRegion && !state.editing)
        state.beginAreaDrag()
        state.dragArea(on:target.page,from:blank,to:end,finished:false)
        state.clearSelection()
        state.dragArea(on:target.page,from:blank,to:end,finished:true)
        precondition(!state.editing && state.selectedBounds == nil)
        state.startRegionSelection()
        state.selectRegion(from:end,to:start,finished:false)
        coordinator.captureSelection(view)
        precondition(state.draggingRegion && !state.editing && state.selectedKind == .text)
        precondition(view.currentSelection!.string!.hasPrefix("部分"))
        precondition(view.currentSelection!.string!.hasSuffix("途"))
        state.selectRegion(from:end,to:start,finished:true)
        precondition(!state.editing && !state.choosingRegion && state.selectedLines.count == 2)
        state.beginComment()
        precondition(state.selectedText == "部分へコメントを追加します。\n二行目の途")
        let lines=state.selectedLines
        let note=model.add(on:model.pdf.page(at:0)!,selection:state.selectedBounds,lines:lines)
        note.contents="二行にまたがる選択"
        precondition(note.type == "Underline" && note.quadrilateralPoints?.count == 8)
        state.endEditing()
        state.startRegionSelection()
        state.forceRectangle=true
        state.selectRegion(from:start,to:end,finished:true)
        precondition(state.editing && state.selectedKind == .area && state.selectedLines.isEmpty)
        state.endEditing()
        state.startRegionSelection()
        let singleEnd=center("追")
        state.selectRegion(from:start,to:singleEnd,finished:true)
        precondition(!state.editing && state.selectedText == "部分へコメントを追")
        state.beginComment()
        state.endEditing()
        precondition(state.selectedText == nil && state.selectedLines.isEmpty)
        view.setCurrentSelection(pdf.findString("二行目",withOptions:[]).first!,animate:false)
        state.beginComment()
        precondition(state.editing && state.selectedText == "二行目")
        state.endEditing()
        let restored=ReviewDocument(pdf:PDFDocument(data:try A3Exporter.export(model))!)
        let saved=restored.pdf.page(at:0)!.annotations[0]
        precondition(saved.reviewLines.count == 2)
        for (actual,expected) in zip(saved.reviewLines,lines) {
            precondition(actual.insetBy(dx:-0.1,dy:-0.1).contains(expected) && expected.insetBy(dx:-0.1,dy:-0.1).contains(actual))
        }
        for output in try [A3Exporter.renderOriginal(restored),A3Exporter.render(restored)] {
            let sheet=output.sheets[0], displayed=output.pdf.page(at:0)!
            for line in lines {
                precondition(displayed.reviewComment(at:line.center.applying(sheet.transform))?.contents == note.contents)
            }
            let outside=CGPoint(x:lines[1].minX+5,y:lines[0].midY)
            precondition(displayed.reviewComment(at:outside.applying(sheet.transform)) == nil)
        }
        print("PASS: direct area drag across text, cancellation, reverse text drag, separate underline quads, exact line hits, forced rectangle and A3 reopening")
    }
}
