import SwiftUI
import PDFKit
import CoreText

enum WritingDirection: String, Codable, CaseIterable, Identifiable {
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

enum CommentFont: String, Codable, CaseIterable {
    case textbook, mincho, gothic, rounded

    var title:String {
        switch self {
        case .textbook: return "教科書体"
        case .mincho: return "明朝体"
        case .gothic: return "ゴシック体"
        case .rounded: return "丸ゴシック体"
        }
    }

    // Record the user's choice, even when a receiving device needs a substitute.
    // Core Graphics loses kana during PDF text extraction with YuKyo_Yoko-Medium.
    // Use the standard face in both orientations and let Core Text shape it.
    private static let textbookFaces = ["YuKyo-Medium", "UDDigiKyokashoN-R",
                                        "UDDigiKyokashoNP-R", "UDDigiKyokashoNK-R"]
        .filter { PlatformFont(name:$0,size:10) != nil }
    var usesSubstitute:Bool { self == .textbook && Self.textbookFaces.isEmpty }

    func font(size:CGFloat) -> PlatformFont {
        let name:String
        switch self {
        case .textbook: name=Self.textbookFaces.first ?? "HiraMinProN-W3"
        case .mincho: name="HiraMinProN-W3"
        case .gothic: name="HiraginoSans-W3"
        case .rounded: name="HiraMaruProN-W4"
        }
        return PlatformFont(name:name,size:size) ?? PlatformFont.systemFont(ofSize:size)
    }
}

extension PDFAnnotation {
    var commentFont:CommentFont {
        // Files saved before the font chooser used Hiragino Sans.
        get { (value(forAnnotationKey:ReviewDocument.commentFontKey) as? String).flatMap(CommentFont.init(rawValue:)) ?? .gothic }
        set { setValue(newValue.rawValue,forAnnotationKey:ReviewDocument.commentFontKey) }
    }
}

extension WritingDirection {
    func commentDirection(for annotation:PDFAnnotation?) -> WritingDirection {
        if let raw=annotation?.value(forAnnotationKey:ReviewDocument.commentWritingKey) as? String,
           let saved=WritingDirection(rawValue:raw), saved != .unknown { return saved }
        return self == .unknown ? .horizontalLTR : self
    }
}

extension ReviewDocument {
    static let commentFontKey=PDFAnnotationKey(rawValue:"TensakuCommentFont")
    static let writingKey=PDFAnnotationKey(rawValue:"TensakuSourceWriting")
    static let commentWritingKey=PDFAnnotationKey(rawValue:"TensakuCommentWriting")
    func sourceWriting(of note:PDFAnnotation,on page:PDFPage) -> WritingDirection {
        if let raw=note.value(forAnnotationKey:Self.writingKey) as? String, let direction=WritingDirection(rawValue:raw) { return direction }
        if let kind=note.value(forAnnotationKey:Self.anchorKindKey) as? String, kind != CommentAnchorKind.text.rawValue { return .horizontalLTR }
        return WritingDirection.infer(page:page,bounds:note.bounds)
    }
    func commentWriting(of note:PDFAnnotation,on page:PDFPage) -> WritingDirection {
        sourceWriting(of:note,on:page).commentDirection(for:note)
    }
}

struct CommentTypesetter {
    static func frame(_ string:String, direction:WritingDirection, rect:CGRect, color:CGColor, fontSize:CGFloat=10,style:CommentFont = .gothic) -> CTFrame {
        let paragraph=NSMutableParagraphStyle()
        paragraph.baseWritingDirection=direction == .horizontalRTL ? .rightToLeft : .leftToRight
        paragraph.lineSpacing=4
        let attributed=NSAttributedString(string:string,attributes:[
            .font:style.font(size:fontSize),
            .paragraphStyle:paragraph,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String):color,
            NSAttributedString.Key(kCTVerticalFormsAttributeName as String):direction.vertical
        ])
        let setter=CTFramesetterCreateWithAttributedString(attributed)
        let progression:CTFrameProgression=direction.vertical ? (direction == .verticalLTR ? .leftToRight : .rightToLeft) : .topToBottom
        return CTFramesetterCreateFrame(setter,CFRange(location:0,length:0),CGPath(rect:rect,transform:nil),[kCTFrameProgressionAttributeName:progression.rawValue] as CFDictionary)
    }
    static func chunks(_ string:String,direction:WritingDirection,size:CGSize,style:CommentFont = .gothic) -> [String] {
        var remaining=string as NSString
        var result:[String]=[]
        while remaining.length > 0 {
            let frame=frame(remaining as String,direction:direction,rect:CGRect(origin:.zero,size:size),color:CGColor(gray:0,alpha:1),style:style)
            let length=CTFrameGetVisibleStringRange(frame).length
            guard length > 0 else { return result + [remaining as String] }
            result.append(remaining.substring(to:length)); remaining=remaining.substring(from:length) as NSString
        }
        return result.isEmpty ? [""] : result
    }
    // Measure both axes. Recheck the visible range after tightening the frame:
    // punctuation, ruby-sized glyphs or a final newline can change a line break.
    static func fittedSize(_ string:String,direction:WritingDirection,limit:CGSize,style:CommentFont = .gothic) -> CGSize {
        let color=CGColor(gray:0,alpha:1)
        let full=frame(string,direction:direction,rect:CGRect(origin:.zero,size:limit),color:color,style:style)
        let lines=CTFrameGetLines(full) as! [CTLine]
        guard !lines.isEmpty else { return CGSize(width:20,height:20) }
        var origins=Array(repeating:CGPoint.zero,count:lines.count)
        CTFrameGetLineOrigins(full,CFRange(location:0,length:0),&origins)
        let span=lines.map { CGFloat(CTLineGetTypographicBounds($0,nil,nil,nil)) }.max() ?? 0
        let depth=direction.vertical ? abs(origins.last!.x-origins.first!.x) : abs(origins.last!.y-origins.first!.y)
        let along=max(20,ceil(span)+3), across=max(20,ceil(depth)+18)
        let size=CGSize(width:min(limit.width,direction.vertical ? across : along),
                        height:min(limit.height,direction.vertical ? along : across))
        let tight=frame(string,direction:direction,rect:CGRect(origin:.zero,size:size),color:color,style:style)
        return CTFrameGetVisibleStringRange(tight).length == (string as NSString).length ? size : limit
    }

    static func draw(_ string:String,direction:WritingDirection,rect:CGRect,color:CGColor,context:CGContext,fontSize:CGFloat=10,style:CommentFont = .gothic) {
        context.saveGState(); context.textMatrix = .identity
        CTFrameDraw(frame(string,direction:direction,rect:rect,color:color,fontSize:fontSize,style:style),context)
        context.restoreGState()
    }
}
