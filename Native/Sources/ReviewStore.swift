import Foundation
import CryptoKit
import PDFKit

extension PDFAnnotation {
    private static let idKey=PDFAnnotationKey(rawValue:"TensakuAnnotationID")
    var reviewID:UUID? {
        get { (value(forAnnotationKey:Self.idKey) as? String).flatMap(UUID.init(uuidString:)) }
        set { if let newValue { setValue(newValue.uuidString,forAnnotationKey:Self.idKey) } }
    }

    func sourceIndex(in page:PDFPage) -> Int? {
        let notes=page.annotations
        let index=value(forAnnotationKey:A3Exporter.sourceIndexKey) as? Int
        if let index, notes.indices.contains(index), reviewID == nil || notes[index].reviewID == reviewID {
            return index
        }
        guard let reviewID else { return nil }
        return notes.firstIndex { $0.reviewID == reviewID }
    }
}

extension ReviewDocument {
    static let documentKey=PDFAnnotationKey(rawValue:"TensakuOriginalSHA256")
    static let quoteKey=PDFAnnotationKey(rawValue:"TensakuQuote")

    static func digest(_ bytes:Data) -> String {
        SHA256.hash(data:bytes).map { String(format:"%02x",$0) }.joined()
    }

    func identify(_ input:PDFDocument, bytes:Data?) {
        inputDigest=Self.digest(bytes ?? input.dataRepresentation() ?? Data(UUID().uuidString.utf8))
        documentID=inputDigest
        if input !== pdf, let key=input.page(at:0)?.annotations.compactMap({
            $0.value(forAnnotationKey:Self.documentKey) as? String
        }).first, key.utf8.count == 64, key.allSatisfy({ $0.isASCII && $0.isHexDigit }) {
            documentID=key.lowercased()
        }
        assignIDs()
    }

    // Old annotations have no app ID. The same original must get the same
    // IDs on another device even before the first edited PDF is written.
    func assignIDs() {
        var used=Set<UUID>()
        for i in 0..<pdf.pageCount {
            guard let page=pdf.page(at:i) else { continue }
            for (j,note) in page.annotations.enumerated() where note.isReviewable {
                if let id=note.reviewID, used.insert(id).inserted { continue }
                let hash=SHA256.hash(data:Data("\(documentID):\(i):\(j)".utf8))
                var id=hash.withUnsafeBytes { UUID(uuid:$0.loadUnaligned(as:uuid_t.self)) }
                while !used.insert(id).inserted { id=UUID() }
                note.reviewID=id
            }
        }
    }
}

// Only sessions opened by the viewer use disk. Fixtures, previews and PDF
// conversions must not read or write a user's drafts.
final class ReviewStore {
    static let shared=ReviewStore(directory:URL.applicationSupportDirectory
        .appendingPathComponent("TensakuNote/Reviews",isDirectory:true))
    private let directory:URL
    private let sessions=NSMapTable<NSString, ReviewDocument>.strongToWeakObjects()
    init(directory:URL) { self.directory=directory }

    // Only local byte-for-byte export receipts may link an incoming file
    // to a local draft. Never follow a path or a draft key supplied by a PDF.
    private func receipt(_ digest:String) -> URL {
        directory.appendingPathComponent(digest+".link")
    }
    private func draft(_ key:String) -> URL {
        directory.appendingPathComponent(key+".json")
    }

    func open(_ source:ReviewDocument) -> ReviewDocument {
        let digest=source.inputDigest
        let link=try? String(contentsOf:receipt(digest),encoding:.utf8)
        let key=link.flatMap { $0.utf8.count == 64 && $0.allSatisfy({ $0.isASCII && $0.isHexDigit }) ? $0 : nil } ?? digest
        if let existing=sessions.object(forKey:key as NSString) { return existing }
        let copy:PDFDocument
        if let bytes=source.inputBytes, let input=PDFDocument(data:bytes) {
            copy=ReviewDocument.original(from:input)
        } else if let bytes=source.pdf.dataRepresentation(), let input=PDFDocument(data:bytes) {
            copy=input
        } else {
            let failed=ReviewDocument(workingPDF:PDFDocument(),source:source)
            failed.persistenceError="編集用のコピーを作成できませんでした。原稿を確認してください。"
            return failed
        }
        let work=ReviewDocument(workingPDF:copy,source:source)
        work.assignIDs()
        work.inputDigest=key
        sessions.setObject(work,forKey:key as NSString)
        let url=draft(key)
        do {
            if FileManager.default.fileExists(atPath:url.path) {
                let saved=try ReviewData.read(Data(contentsOf:url))
                try work.apply(saved,restore:true)
                work.restoredDraft=true
            }
            work.store=self
        } catch {
            // Preserve an unreadable or future-version draft for recovery.
            work.persistenceError="自動保存した添削を復元できませんでした。元の記録を保護するため、今回は添削済PDFに書き出してください。\n"+error.localizedDescription
        }
        return work
    }

    private func write(_ data:Data,to url:URL) throws {
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        try data.write(to:url,options:.atomic)
    }

    func save(_ work:ReviewDocument) throws {
        let data=try work.reviewData(forExchange:false)
        try write(data.encoded(),to:draft(work.inputDigest))
    }

    func registerExport(_ bytes:Data, of work:ReviewDocument) throws {
        try write(Data(work.inputDigest.utf8),to:receipt(ReviewDocument.digest(bytes)))
    }
}
