import SwiftUI
import PDFKit
import CoreText

enum WritingDirection: String, CaseIterable, Identifiable {
    case unknown, horizontalLTR, horizontalRTL, verticalRTL, verticalLTR
    var id:String { rawValue }
    var vertical:Bool { self == .verticalRTL || self == .verticalLTR }
    var label:String {
        switch self {
        case .unknown: return "判定できません"
        case .horizontalLTR: return "横書き（左→右）"
        case .horizontalRTL: return "横書き（右→左）"
        case .verticalRTL: return "縦書き（右→左の列）"
        case .verticalLTR: return "縦書き（左→右の列）"
        }
    }
    static func infer(page:PDFPage, bounds:CGRect) -> Self {
        guard let string=page.string as NSString?, page.numberOfCharacters > 1 else { return .unknown }
        var samples:[(Int,CGRect)]=[]
        for i in 0..<min(page.numberOfCharacters,string.length) {
            let rect=page.characterBounds(at:i)
            if !rect.isEmpty && bounds.contains(rect.center), string.substring(with:NSRange(location:i,length:1)).trimmingCharacters(in:.whitespacesAndNewlines) != "" { samples.append((i,rect)) }
        }
        guard samples.count >= 3 else { return .unknown }
        var h=0,v=0,dxTotal:CGFloat=0
        for pair in zip(samples,samples.dropFirst()) {
            let (a,b)=pair
            guard b.0-a.0 <= 2 else { continue }
            let dx=b.1.midX-a.1.midX, dy=b.1.midY-a.1.midY
            let unit=max(a.1.height,a.1.width,b.1.height,b.1.width)
            if abs(dx) > abs(dy)*2 && abs(dx) < unit*2.5 { h += 1; dxTotal += dx }
            if abs(dy) > abs(dx)*2 && abs(dy) < unit*2.5 { v += 1 }
        }
        if v >= 2 && v > h*2 { return .verticalRTL }
        if h >= 2 && h > v*2 {
            let selected=samples.map { string.substring(with:NSRange(location:$0.0,length:1)) }.joined()
            let rtl=selected.unicodeScalars.filter { (0x590...0x8ff).contains(Int($0.value)) }.count
            return rtl > selected.unicodeScalars.count/2 || dxTotal < 0 ? .horizontalRTL : .horizontalLTR
        }
        return .unknown
    }
}

extension ReviewDocument {
    static let writingKey=PDFAnnotationKey(rawValue:"TensakuSourceWriting")
    static let commentWritingKey=PDFAnnotationKey(rawValue:"TensakuCommentWriting")
    func sourceWriting(of note:PDFAnnotation,on page:PDFPage) -> WritingDirection {
        if let raw=note.value(forAnnotationKey:Self.writingKey) as? String, let direction=WritingDirection(rawValue:raw) { return direction }
        if let kind=note.value(forAnnotationKey:Self.anchorKindKey) as? String, kind != CommentAnchorKind.text.rawValue { return .horizontalLTR }
        return WritingDirection.infer(page:page,bounds:note.bounds)
    }
    func commentWriting(of note:PDFAnnotation,on page:PDFPage) -> WritingDirection {
        let raw=note.value(forAnnotationKey:Self.commentWritingKey) as? String ?? "auto"
        return raw == "auto" ? sourceWriting(of:note,on:page) : WritingDirection(rawValue:raw) ?? .horizontalLTR
    }
}

struct CommentTypesetter {
    static func frame(_ string:String, direction:WritingDirection, rect:CGRect, color:CGColor, fontSize:CGFloat=10) -> CTFrame {
        let paragraph=NSMutableParagraphStyle()
        paragraph.baseWritingDirection=direction == .horizontalRTL ? .rightToLeft : .leftToRight
        paragraph.lineSpacing=4
        let attributed=NSAttributedString(string:string,attributes:[
            .font:PlatformFont(name:"HiraginoSans-W3",size:fontSize) ?? PlatformFont.systemFont(ofSize:fontSize),
            .paragraphStyle:paragraph,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String):color,
            NSAttributedString.Key(kCTVerticalFormsAttributeName as String):direction.vertical
        ])
        let setter=CTFramesetterCreateWithAttributedString(attributed)
        let progression:CTFrameProgression=direction.vertical ? (direction == .verticalLTR ? .leftToRight : .rightToLeft) : .topToBottom
        return CTFramesetterCreateFrame(setter,CFRange(location:0,length:0),CGPath(rect:rect,transform:nil),[kCTFrameProgressionAttributeName:progression.rawValue] as CFDictionary)
    }
    static func chunks(_ string:String,direction:WritingDirection,size:CGSize) -> [String] {
        var remaining=string as NSString
        var result:[String]=[]
        while remaining.length > 0 {
            let frame=frame(remaining as String,direction:direction,rect:CGRect(origin:.zero,size:size),color:CGColor(gray:0,alpha:1))
            let length=CTFrameGetVisibleStringRange(frame).length
            guard length > 0 else { return result + [remaining as String] }
            result.append(remaining.substring(to:length)); remaining=remaining.substring(from:length) as NSString
        }
        return result.isEmpty ? [""] : result
    }
    static func draw(_ string:String,direction:WritingDirection,rect:CGRect,color:CGColor,context:CGContext,fontSize:CGFloat=10) {
        context.saveGState(); context.textMatrix = .identity
        CTFrameDraw(frame(string,direction:direction,rect:rect,color:color,fontSize:fontSize),context)
        context.restoreGState()
    }
}
