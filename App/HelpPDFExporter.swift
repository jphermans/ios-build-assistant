import AppKit
import CoreText
import Foundation

/// Renders the complete bundled Help Center into a multi-page A4 PDF using
/// CoreText, so the whole manual can be saved, printed or shared offline.
enum HelpPDFExporter {
    static let pageSize = CGSize(width: 595.2, height: 841.8)
    static let margin: CGFloat = 46
    static let headerFontSize: CGFloat = 22
    static let bodyFontSize: CGFloat = 11.5

    static func pdfData(docs: [HelpDoc] = HelpMarkdown.loadDocs(), generatedAt: Date = Date(), includeDiagrams: Bool = true) -> Data {
        let data = NSMutableData()
        guard !docs.isEmpty else { return Data() }
        var box = CGRect(origin: .zero, size: pageSize)
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { return Data() }
        let pageRect = CGRect(origin: .zero, size: pageSize)
        let textRect = CGRect(
            x: margin,
            y: margin + 18,
            width: pageSize.width - margin * 2,
            height: pageSize.height - margin * 2 - 18
        )
        var pageNumber = 1
        let maxPages = 500

        func drawFlow(_ attributed: NSAttributedString) {
            guard attributed.length > 0 else { return }
            let framesetter = CTFramesetterCreateWithAttributedString(attributed as CFAttributedString)
            var offset = 0
            while offset < attributed.length && pageNumber <= maxPages {
                context.beginPDFPage(nil)
                let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: offset, length: 0), CGPath(rect: textRect, transform: nil), nil)
                CTFrameDraw(frame, context)
                drawFooter(context: context, page: pageNumber)
                context.endPDFPage()
                let visible = CTFrameGetVisibleStringRange(frame)
                if visible.length <= 0 { break }
                offset += visible.length
                pageNumber += 1
            }
        }

        // Cover page (manual title).
        let cover = attributedString(docs: [], generatedAt: generatedAt)
        let coverSetter = CTFramesetterCreateWithAttributedString(cover as CFAttributedString)
        context.beginPDFPage(nil)
        let coverFrame = CTFramesetterCreateFrame(coverSetter, CFRange(location: 0, length: 0), CGPath(rect: textRect, transform: nil), nil)
        CTFrameDraw(coverFrame, context)
        drawFooter(context: context, page: pageNumber)
        context.endPDFPage()
        pageNumber += 1

        for doc in docs where pageNumber <= maxPages {
            if includeDiagrams, let diagram = HelpDiagramCatalog.diagram(for: doc.id) {
                context.beginPDFPage(nil)
                HelpDiagramRenderer.drawPage(diagram: diagram, doc: doc, pageRect: pageRect, context: context)
                drawFooter(context: context, page: pageNumber)
                context.endPDFPage()
                pageNumber += 1
            }
            let body = attributedString(docs: [doc], generatedAt: generatedAt, includeManualHeader: false)
            drawFlow(body)
        }
        context.closePDF()
        return data as Data
    }

    private static func drawFooter(context: CGContext, page: Int) {
        let text = "iOS Build Assistant Help · Version \(AppWindows.marketingVersion) (\(AppWindows.buildNumber)) · page \(page)"
        let attributed = NSAttributedString(
            string: text,
            attributes: [
                .font: NSFont.systemFont(ofSize: 8.5, weight: .regular),
                .foregroundColor: NSColor(white: 0.42, alpha: 1)
            ]
        )
        let line = CTLineCreateWithAttributedString(attributed as CFAttributedString)
        let width = CTLineGetTypographicBounds(line, nil, nil, nil)
        context.textPosition = CGPoint(x: (pageSize.width - CGFloat(width)) / 2, y: margin - 6)
        CTLineDraw(line, context)
    }

    static func attributedString(docs: [HelpDoc], generatedAt: Date, includeManualHeader: Bool = true) -> NSAttributedString {
        let output = NSMutableAttributedString()
        let ink = NSColor(white: 0.10, alpha: 1)
        let secondary = NSColor(white: 0.40, alpha: 1)
        let accent = NSColor(red: 0.0, green: 0.42, blue: 0.86, alpha: 1)
        func para(_ text: String, font: NSFont, color: NSColor, spacing: CGFloat = 4, before: CGFloat = 0, after: CGFloat = 6) {
            let style = NSMutableParagraphStyle()
            style.lineSpacing = spacing
            style.paragraphSpacingBefore = before
            style.paragraphSpacing = after
            output.append(NSAttributedString(string: text + "\n", attributes: [.font: font, .foregroundColor: color, .paragraphStyle: style]))
        }
        if includeManualHeader {
            let titleStyle = NSMutableParagraphStyle()
            titleStyle.paragraphSpacing = 4
            output.append(NSAttributedString(string: "iOS Build Assistant — Complete Help\n", attributes: [.font: NSFont.systemFont(ofSize: 28, weight: .bold), .foregroundColor: ink, .paragraphStyle: titleStyle]))
            para("Version \(AppWindows.marketingVersion) (build \(AppWindows.buildNumber)) · JPHsystems", font: .systemFont(ofSize: 11, weight: .medium), color: secondary, after: 2)
            let guideCount = HelpDiagramCatalog.all.filter { definition in docs.contains(where: { $0.id == definition.docID }) }.count
            para("Plain-language manual covering every feature, with \(guideCount) hand-drawn Excalidraw-style visual guides to explain each topic. Export generated \(ISO8601DateFormatter().string(from: generatedAt)).", font: .systemFont(ofSize: 10, weight: .regular), color: secondary, after: 18)
        }
        for doc in docs {
            let style = NSMutableParagraphStyle()
            style.paragraphSpacingBefore = 16
            style.paragraphSpacing = 2
            output.append(NSAttributedString(string: "\(doc.category.uppercased()) — \(doc.title)\n", attributes: [.font: NSFont.systemFont(ofSize: headerFontSize - 2, weight: .bold), .foregroundColor: ink, .paragraphStyle: style]))
            if !doc.subtitle.isEmpty {
                para(doc.subtitle, font: .systemFont(ofSize: 11.5, weight: .medium), color: accent, after: 8)
            }
            for block in doc.blocks {
                switch block {
                case .heading(let level, let text):
                    let size: CGFloat = level <= 2 ? 14.5 : (level == 3 ? 12.5 : 11.5)
                    para(plainInline(text), font: .systemFont(ofSize: size, weight: .bold), color: ink, before: 8, after: 3)
                case .paragraph(let text):
                    para(plainInline(text), font: .systemFont(ofSize: bodyFontSize), color: ink, spacing: 3.2, after: 6)
                case .bullets(let items):
                    for item in items { para("• " + plainInline(item), font: .systemFont(ofSize: bodyFontSize), color: ink, spacing: 2.8, after: 3) }
                case .numbered(let items):
                    for (index, item) in items.enumerated() { para("\(index + 1). " + plainInline(item), font: .systemFont(ofSize: bodyFontSize), color: ink, spacing: 2.8, after: 3) }
                case .quote(let text):
                    para("Note: " + plainInline(text), font: .systemFont(ofSize: bodyFontSize - 0.5, weight: .medium), color: secondary, spacing: 3, before: 4, after: 8)
                case .code(let code):
                    para(code.trimmingCharacters(in: .newlines), font: .monospacedSystemFont(ofSize: 9.5, weight: .regular), color: ink, spacing: 2, before: 3, after: 8)
                case .image(_, let caption):
                    if !caption.isEmpty { para("Image: " + caption, font: .systemFont(ofSize: 9.5, weight: .regular), color: secondary, after: 5) }
                case .divider:
                    para("────────────────────────────────────────────────────────", font: .systemFont(ofSize: 8), color: NSColor(white: 0.78, alpha: 1), after: 4)
                }
            }
        }
        return output
    }

    /// Removes inline Markdown markers for clean PDF text while keeping the
    /// readable wording. Links keep their label and bare URLs stay intact.
    static func plainInline(_ text: String) -> String {
        var value = text
        // Markdown links [label](url) → label (url)
        if let regex = try? NSRegularExpression(pattern: #"\[([^\]]+)\]\(([^)]+)\)"#) {
            value = regex.stringByReplacingMatches(in: value, range: NSRange(value.startIndex..., in: value), withTemplate: "$1 ($2)")
        }
        value = value.replacingOccurrences(of: "**", with: "")
        value = value.replacingOccurrences(of: "__", with: "")
        value = value.replacingOccurrences(of: "`", with: "")
        return value.replacingOccurrences(of: "\\*", with: "*")
    }
}
