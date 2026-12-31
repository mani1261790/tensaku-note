import Foundation
import PDFKit
import AppKit

// Run the phases as distinct processes so in-memory PDFKit objects and
// the shared-session cache cannot make a broken autosave appear to work.
@main struct ContinuitySmoke {
    static func makePDF(_ title:String) throws -> Data {
        let data=NSMutableData()
        var rect=CGRect(x:0,y:0,width:595,height:842)
        let context=CGContext(consumer:CGDataConsumer(data:data)!,mediaBox:&rect,nil)!
        for _ in 0..<2 {
            context.beginPDFPage(nil)
            CommentTypesetter.draw(title,direction:.horizontalLTR,rect:CGRect(x:50,y:650,width:460,height:80),
                                   color:CGColor(gray:0,alpha:1),context:context,fontSize:18)
            context.endPDFPage()
        }
        context.closePDF()
        let pdf=PDFDocument(data:data as Data)!
        let note=PDFAnnotation(bounds:CGRect(x:65,y:95,width:22,height:22),forType:.text,withProperties:nil)
        note.contents="外部の注釈"
        pdf.page(at:0)!.addAnnotation(note)
        return pdf.dataRepresentation()!
    }

    static func main() throws {
        let dir=URL(fileURLWithPath:CommandLine.arguments[1])
        let original=dir.appendingPathComponent("原稿.pdf")
        let arranged=dir.appendingPathComponent("余白つき.pdf")
        let store=ReviewStore(directory:dir.appendingPathComponent("Local"))
        let json=dir.appendingPathComponent("添削.json")
        let marker=dir.appendingPathComponent("digest")
        func input(_ url:URL) throws -> ReviewDocument {
            let bytes=try Data(contentsOf:url)
            return ReviewDocument(pdf:PDFDocument(data:bytes)!,bytes:bytes)
        }
        func open(_ url:URL) throws -> ReviewDocument {
            let work=store.open(try input(url))
            precondition(work.persistenceError == nil,work.persistenceError ?? "")
            return work
        }
        switch CommandLine.arguments[2] {
        case "edit":
            let bytes=try makePDF("選択した文章です。")
            try bytes.write(to:original)
            try ReviewDocument.digest(bytes).write(to:marker,atomically:true,encoding:.utf8)
            let work=try open(original)
            let page=work.pdf.page(at:1)!
            let rect=page.selection(for:NSRange(location:0,length:4))!.bounds(for:page)
            let note=work.add(on:page,selection:rect,lines:[rect],notify:false)
            note.contents="改善案"
            note.commentFont = .rounded
            note.setValue(WritingDirection.verticalRTL.rawValue,forAnnotationKey:ReviewDocument.commentWritingKey)
            note.color=NSColor(srgbRed:0.13,green:0.54,blue:0.66,alpha:1)
            work.add(on:page,selection:CGRect(x:80,y:300,width:60,height:110),kind:.area,notify:false).contents="図"
            work.add(on:page,selection:CGRect(x:200,y:400,width:10,height:10),kind:.point,notify:false).contents="点"
            work.restoredPage=1
            work.strike(on:page,lines:[rect],vertical:false,color:.blue,quote:"選択した")
            work.rotate(pageAt:1,clockwise:true)
            precondition(work.persistenceError == nil)
            try work.reviewData().encoded(pretty:true).write(to:json)
            let raw=try input(original)
            precondition(raw.pdf.page(at:1)!.annotations.isEmpty)
        case "export":
            let work=try open(original)
            let data=try ReviewData.read(Data(contentsOf:json))
            let resumed=try work.reviewData()
            precondition(work.restoredDraft && work.restoredPage==1 && work.pdf.page(at:1)!.rotation==90)
            precondition(data.annotations.map(\.id)==resumed.annotations.map(\.id) && resumed.annotations.count==5)
            let note=resumed.annotations[1]
            precondition(note.font == .rounded && note.writing == .verticalRTL && note.text=="改善案")
            precondition(note.quote?.contains("選択") == true && abs(note.color[0]-0.13)<0.001)
            precondition(resumed.annotations.last?.quote=="選択した")
            precondition(data.annotations.allSatisfy { $0.author == nil })
            let fresh=ReviewStore(directory:dir.appendingPathComponent("Import")).open(try input(original))
            try fresh.apply(data)
            let imported=try fresh.reviewData()
            precondition(imported.annotations.map(\.id) == data.annotations.map(\.id))
            precondition(imported.annotations.last?.kind == .strike && fresh.pdf.page(at:1)!.rotation==0)
            let output=try A3Exporter.export(work)
            try output.write(to:arranged)
            try store.registerExport(output,of:work)
            let same=try open(arranged)
            precondition(same === work)
            let separate=ReviewStore(directory:dir.appendingPathComponent("Other")).open(try input(arranged))
            let portable=try separate.reviewData()
            precondition(!separate.restoredDraft && separate.documentID==work.documentID)
            precondition(portable.annotations.map(\.id)==data.annotations.map(\.id))
            precondition(separate.pdf.page(at:1)!.rotation==90)
            let foreign=work.pdf.page(at:0)!.annotations[0]
            foreign.page!.removeAnnotation(foreign)
            work.pdf.page(at:1)!.annotations[0].contents="原稿から変更"
            work.changed()
        case "arranged":
            let work=try open(arranged)
            let data=try work.reviewData()
            precondition(work.restoredDraft && work.pdf.pageCount==2)
            precondition(data.annotations.count==4 && data.annotations.first?.text=="原稿から変更")
            let strike=work.pdf.page(at:1)!.annotations.first(where: \.isReviewStrike)!
            strike.page!.removeAnnotation(strike)
            work.pdf.page(at:1)!.annotations[0].contents="余白つきから変更"
            work.changed()
        case "json":
            let work=try open(original)
            let before=try work.reviewData()
            precondition(before.annotations.count==3 && before.annotations[0].text=="余白つきから変更")
            var changes=before
            let first=before.annotations[0]
            var addition=before.annotations[1]
            addition.id=UUID()
            addition.text="追加"
            changes.annotations=[first,addition]
            changes.annotations[0].text="更新"
            changes.deleteIDs=[before.annotations[2].id]
            let preserved=before.annotations[1].id
            func reject(_ bad:ReviewData) throws {
                do { try work.apply(bad); preconditionFailure("invalid import was accepted") }
                catch is ReviewData.Problem {}
                let now=try work.reviewData()
                precondition(now.annotations.count==3 && now.annotations[0].text==first.text)
            }
            var bad=changes; bad.annotations[1].page=0; try reject(bad)
            bad=changes; bad.annotations[1].id=first.id; try reject(bad)
            bad=changes; bad.annotations[1].color=[100]; try reject(bad)
            bad=changes; bad.annotations[1].kind = .strike; bad.annotations[1].lines=[]; try reject(bad)
            bad=changes; bad.annotations[0].kind = .area; try reject(bad)
            bad=changes; bad.annotations[0].text=nil; try reject(bad)
            bad=changes; bad.annotations[1].bounds.origin.x = -200; try reject(bad)
            bad=changes; bad.documentID="x"; try reject(bad)
            bad=changes; bad.deleteIDs=[first.id]; try reject(bad)
            try work.apply(ReviewData.read(changes.encoded()))
            let updated=try work.reviewData()
            precondition(updated.annotations.map(\.id)==[first.id,preserved,addition.id])
            precondition(updated.annotations.map(\.text)==["更新","図","追加"])
            let other=try makePDF("異なる原稿です。")
            let different=store.open(ReviewDocument(pdf:PDFDocument(data:other)!,bytes:other))
            precondition(!different.restoredDraft && different.pdf.page(at:1)!.annotations.isEmpty)
        case "verify":
            let work=try open(arranged)
            let data=try work.reviewData()
            precondition(data.annotations.map(\.text)==["更新","図","追加"])
            let output=try A3Exporter.export(work)
            let restored=ReviewDocument(pdf:PDFDocument(data:output)!,bytes:output)
            let again=try restored.reviewData()
            precondition(again.annotations.map(\.id)==data.annotations.map(\.id))
            let raw=try Data(contentsOf:original)
            let digest=try String(contentsOf:marker,encoding:.utf8)
            precondition(ReviewDocument.digest(raw)==digest)
            let duplicate=dir.appendingPathComponent("別名.pdf")
            try raw.write(to:duplicate)
            let renamed=try open(duplicate)
            precondition(renamed === work)
            let external=PDFDocument(data:try Data(contentsOf:arranged))!
            // Same embedded documentID, but never let a changed PDF load a private draft.
            external.page(at:0)!.rotation=90
            let changed=external.dataRepresentation()!
            let independent=store.open(ReviewDocument(pdf:PDFDocument(data:changed)!,bytes:changed))
            precondition(!independent.restoredDraft && independent !== work)
            let local=dir.appendingPathComponent("Local")
            let file=local.appendingPathComponent(digest+".json")
            let unreadable=Data("broken".utf8)
            try unreadable.write(to:file)
            let failed=ReviewStore(directory:local).open(try input(original))
            precondition(failed.persistenceError != nil && failed.store == nil)
            failed.changed()
            let retained=try Data(contentsOf:file)
            precondition(retained==unreadable)
            print("PASS: relaunch, original and arranged PDF, IDs, imported notes, rotation, page, JSON upsert/delete and rejection, unchanged source")
        default: fatalError("unexpected test phase")
        }
    }
}
