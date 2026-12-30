import AppKit

private extension NSAttributedString.Key {
    static let macInlineCode = NSAttributedString.Key("pier.macInlineCode")
}

enum MacMarkdownBlock: Equatable {
    case prose(String)
    case codeBlock(language: String?, code: String)
    case table(headers: [String], rows: [[String]])
    case blockquote(String)
}

// MARK: - Antigravity-Style Subtle Neutral Inline Code Pill Layout Manager

private final class MacCodePillLayoutManager: NSLayoutManager {
    override func drawBackground(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        super.drawBackground(forGlyphRange: glyphsToShow, at: origin)
        guard let storage = textStorage,
              let container = textContainers.first else { return }

        let charRange = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
        NSGraphicsContext.saveGraphicsState()
        MacTheme.inlineCodeFill.setFill()
        MacTheme.inlineCodeBorder.setStroke()

        storage.enumerateAttribute(.macInlineCode, in: charRange, options: []) { val, attrRange, _ in
            guard (val as? Bool) == true, attrRange.length > 0 else { return }
            let runFont = (storage.attribute(.font, at: attrRange.location, effectiveRange: nil) as? NSFont)
                ?? MacTypography.codeFont()
            let codeGlyphRange = self.glyphRange(forCharacterRange: attrRange, actualCharacterRange: nil)
            self.enumerateLineFragments(forGlyphRange: codeGlyphRange) { lineRect, _, textContainer, lineGlyphRange, _ in
                guard textContainer === container else { return }
                let subRange = NSIntersectionRange(codeGlyphRange, lineGlyphRange)
                guard subRange.length > 0 else { return }
                let rect = self.boundingRect(forGlyphRange: subRange, in: container)
                guard rect.width > 1, rect.height > 1 else { return }
                // Exclude paragraphStyle.lineSpacing from bottom of rect by centering around the exact glyph baseline!
                let baselineY = lineRect.origin.y + self.location(forGlyphAt: subRange.location).y
                let glyphMidY = baselineY - (runFont.ascender + runFont.descender) * 0.5
                let pillH = max(15, ceil(runFont.ascender - runFont.descender) + 2.0)
                let pill = NSRect(
                    x: origin.x + rect.origin.x - 1.5,
                    y: origin.y + floor((glyphMidY - pillH * 0.5) * 2.0) * 0.5,
                    width: rect.width + 3.0,
                    height: pillH
                )
                let path = NSBezierPath(roundedRect: pill, xRadius: 5.5, yRadius: 5.5)
                path.lineWidth = 0.5
                path.fill()
                path.stroke()
            }
        }
        NSGraphicsContext.restoreGraphicsState()
    }
}

// MARK: - Non-Scrolling Selectable Markdown Prose View (Supports file:// & https:// Click)

final class MacMarkdownProseView: NSTextView, NSTextViewDelegate {
    init() {
        let storage = NSTextStorage()
        let layoutMgr = MacCodePillLayoutManager()
        storage.addLayoutManager(layoutMgr)
        let container = NSTextContainer(containerSize: NSSize(width: 400, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        container.lineFragmentPadding = 0
        layoutMgr.addTextContainer(container)

        super.init(frame: .zero, textContainer: container)
        drawsBackground = false
        backgroundColor = .clear
        isEditable = false
        isSelectable = true
        isRichText = true
        isVerticallyResizable = false
        isHorizontallyResizable = false
        textContainerInset = .zero
        delegate = self
        linkTextAttributes = [
            .foregroundColor: MacTheme.linkBlue,
            .cursor: NSCursor.pointingHand
        ]
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setAttributedMarkdown(_ attr: NSAttributedString) {
        textStorage?.setAttributedString(attr)
        needsDisplay = true
    }

    private var didHandleLinkInMouseDown = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    private static func parseURL(from link: Any) -> URL? {
        if let u = link as? URL { return u }
        if let s = link as? String {
            if let u = URL(string: s) { return u }
            if let enc = s.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed),
               let u = URL(string: enc) {
                return u
            }
        }
        return nil
    }

    @discardableResult
    private func handleActivatedLink(_ link: Any) -> Bool {
        guard let url = Self.parseURL(from: link) else { return false }
        let scheme = url.scheme?.lowercased() ?? ""
        if scheme == "conversation" {
            let rawTarget = (url.host ?? "") + url.path
            let convId = rawTarget.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
            if !convId.isEmpty {
                NotificationCenter.default.post(
                    name: .pierOpenConversationLinkRequested,
                    object: nil,
                    userInfo: ["conversationId": convId]
                )
                return true
            }
        }
        if url.isFileURL || scheme == "file" {
            NotificationCenter.default.post(
                name: .pierOpenFileLinkRequested,
                object: nil,
                userInfo: [
                    "url": url.absoluteString,
                    "path": url.path,
                    "fragment": url.fragment ?? ""
                ]
            )
            return true
        }
        NSWorkspace.shared.open(url)
        return true
    }

    private func linkAttribute(atPoint pt: NSPoint) -> Any? {
        guard let lm = layoutManager, let tc = textContainer, let ts = textStorage, ts.length > 0 else {
            return nil
        }
        let origin = textContainerOrigin
        let containerPt = NSPoint(x: pt.x - origin.x, y: pt.y - origin.y)
        let used = lm.usedRect(for: tc)
        guard used.insetBy(dx: -4, dy: -4).contains(containerPt) else { return nil }

        var frac: CGFloat = 0
        let glyphIdx = lm.glyphIndex(for: containerPt, in: tc, fractionOfDistanceThroughGlyph: &frac)
        guard glyphIdx < lm.numberOfGlyphs else { return nil }
        let glyphRect = lm.boundingRect(forGlyphRange: NSRange(location: glyphIdx, length: 1), in: tc)
        guard glyphRect.insetBy(dx: -4, dy: -3).contains(containerPt) else { return nil }

        let charIdx = lm.characterIndexForGlyph(at: glyphIdx)
        guard charIdx < ts.length else { return nil }
        return ts.attribute(.link, at: charIdx, effectiveRange: nil)
    }

    func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
        didHandleLinkInMouseDown = true
        return handleActivatedLink(link)
    }

    func textView(
        _ textView: NSTextView,
        clickedOn cell: any NSTextAttachmentCellProtocol,
        in cellFrame: NSRect,
        at charIndex: Int
    ) {
        guard let ts = textStorage, charIndex < ts.length,
              let link = ts.attribute(.link, at: charIndex, effectiveRange: nil) else {
            return
        }
        didHandleLinkInMouseDown = true
        _ = handleActivatedLink(link)
    }

    override func scrollWheel(with event: NSEvent) {
        nextResponder?.scrollWheel(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        let downPt = convert(event.locationInWindow, from: nil)
        didHandleLinkInMouseDown = false
        MacSelectionActionBar.shared.dismiss()
        super.mouseDown(with: event)
        if !didHandleLinkInMouseDown && selectedRange().length == 0,
           let linkVal = linkAttribute(atPoint: downPt) {
            _ = handleActivatedLink(linkVal)
            return
        }
        // `super.mouseDown` runs an internal drag-tracking loop until mouse-up, so selection is finalized right here!
        MacSelectionActionBar.shared.showIfSelected(in: self)
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        if NSEvent.pressedMouseButtons == 0 {
            MacSelectionActionBar.shared.showIfSelected(in: self)
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .command, selectedRange().length > 0 {
            let ch = event.charactersIgnoringModifiers?.lowercased()
            if ch == "l" && MacSelectionActionBar.shared.triggerQuoteFromShortcut() {
                return true
            }
            if ch == "e" && MacSelectionActionBar.shared.triggerSideQuestionFromShortcut() {
                return true
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        MacSelectionActionBar.shared.decorateContextMenu(super.menu(for: event), for: self)
    }
}

private final class MacSelectableCodeTextView: NSTextView {
    override func mouseDown(with event: NSEvent) {
        MacSelectionActionBar.shared.dismiss()
        super.mouseDown(with: event)
        MacSelectionActionBar.shared.showIfSelected(in: self)
    }

    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting stillSelectingFlag: Bool) {
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelectingFlag)
        if !stillSelectingFlag && NSEvent.pressedMouseButtons == 0 {
            MacSelectionActionBar.shared.showIfSelected(in: self)
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .command, selectedRange().length > 0 {
            let ch = event.charactersIgnoringModifiers?.lowercased()
            if ch == "l" && MacSelectionActionBar.shared.triggerQuoteFromShortcut() {
                return true
            }
            if ch == "e" && MacSelectionActionBar.shared.triggerSideQuestionFromShortcut() {
                return true
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        MacSelectionActionBar.shared.decorateContextMenu(super.menu(for: event), for: self)
    }
}

// MARK: - Cached Native AppKit Markdown Parser, Renderer & Deterministic Height Measurer

private final class CachedBlocksBox: NSObject {
    let blocks: [MacMarkdownBlock]
    init(_ blocks: [MacMarkdownBlock]) { self.blocks = blocks }
}

enum MacMarkdownRenderer {
    private static let blocksCache: NSCache<NSString, CachedBlocksBox> = {
        let c = NSCache<NSString, CachedBlocksBox>()
        c.countLimit = 1024
        return c
    }()

    private static let proseCache: NSCache<NSString, NSAttributedString> = {
        let c = NSCache<NSString, NSAttributedString>()
        c.countLimit = 2048
        return c
    }()

    private static var heightCache: [String: CGFloat] = [:]
    private static let heightLock = NSLock()
    fileprivate static let tableLayoutCache: NSCache<NSString, MacComputedTableLayout> = {
        let c = NSCache<NSString, MacComputedTableLayout>()
        c.countLimit = 512
        return c
    }()

    static func clearHeightCache() {
        heightLock.lock()
        heightCache.removeAll(keepingCapacity: true)
        heightLock.unlock()
        tableLayoutCache.removeAllObjects()
    }

    static func clearAllCaches() {
        proseCache.removeAllObjects()
        tableLayoutCache.removeAllObjects()
        clearHeightCache()
    }

    private static let measureStorage = NSTextStorage()
    private static let measureLayoutManager: NSLayoutManager = {
        let lm = MacCodePillLayoutManager()
        measureStorage.addLayoutManager(lm)
        return lm
    }()
    private static let measureContainer: NSTextContainer = {
        let tc = NSTextContainer(containerSize: NSSize(width: 400, height: CGFloat.greatestFiniteMagnitude))
        tc.lineFragmentPadding = 0
        measureLayoutManager.addTextContainer(tc)
        return tc
    }()

    static func measureAttributedHeight(_ attr: NSAttributedString, width: CGFloat) -> CGFloat {
        guard attr.length > 0 else { return 0 }
        let safeW = max(40, floor(width))
        measureContainer.containerSize = NSSize(width: safeW, height: CGFloat.greatestFiniteMagnitude)
        measureStorage.setAttributedString(attr)
        measureLayoutManager.ensureLayout(for: measureContainer)
        let used = measureLayoutManager.usedRect(for: measureContainer)
        return ceil(used.height) + 2
    }

    static func parseBlocks(_ markdown: String) -> [MacMarkdownBlock] {
        let key = markdown as NSString
        if let cached = blocksCache.object(forKey: key) {
            return cached.blocks
        }

        let trimmed = markdown.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        let lines = trimmed.components(separatedBy: "\n")
        var blocks: [MacMarkdownBlock] = []
        var proseLines: [String] = []

        func flushProse() {
            let text = proseLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty {
                blocks.append(.prose(text))
            }
            proseLines.removeAll()
        }

        var i = 0
        while i < lines.count {
            let line = lines[i]
            let stripped = line.trimmingCharacters(in: .whitespaces)

            if stripped.hasPrefix("```") || stripped.hasPrefix("~~~") {
                flushProse()
                let fenceChar = stripped.first!
                let fenceLen = stripped.prefix(while: { $0 == fenceChar }).count
                let fencePrefix = String(repeating: fenceChar, count: max(3, fenceLen))
                let langRaw = String(stripped.dropFirst(fenceLen)).trimmingCharacters(in: .whitespaces)
                let language = langRaw.isEmpty ? nil : langRaw
                var codeLines: [String] = []
                i += 1
                while i < lines.count {
                    let cur = lines[i]
                    let curStripped = cur.trimmingCharacters(in: .whitespaces)
                    if curStripped.hasPrefix(fencePrefix) &&
                       curStripped.dropFirst(fencePrefix.count).trimmingCharacters(in: .whitespaces).isEmpty {
                        i += 1
                        break
                    }
                    codeLines.append(cur)
                    i += 1
                }
                blocks.append(.codeBlock(language: language, code: codeLines.joined(separator: "\n")))
                continue
            }

            if i + 1 < lines.count,
               isPipeTableRow(stripped),
               isPipeTableSeparator(lines[i + 1].trimmingCharacters(in: .whitespaces)) {
                flushProse()
                let headers = splitPipeRow(stripped)
                i += 2
                var dataRows: [[String]] = []
                while i < lines.count {
                    let rowLine = lines[i].trimmingCharacters(in: .whitespaces)
                    guard isPipeTableRow(rowLine), !rowLine.isEmpty else { break }
                    dataRows.append(splitPipeRow(rowLine))
                    i += 1
                }
                blocks.append(.table(headers: headers, rows: dataRows))
                continue
            }

            if stripped.hasPrefix(">") && (stripped.count == 1 || stripped.hasPrefix("> ")) {
                flushProse()
                var quoteLines: [String] = []
                while i < lines.count {
                    let cur = lines[i].trimmingCharacters(in: .whitespaces)
                    if cur.hasPrefix("> ") {
                        quoteLines.append(String(cur.dropFirst(2)))
                        i += 1
                    } else if cur == ">" {
                        quoteLines.append("")
                        i += 1
                    } else {
                        break
                    }
                }
                let quoteText = quoteLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                if !quoteText.isEmpty {
                    blocks.append(.blockquote(quoteText))
                }
                continue
            }

            proseLines.append(line)
            i += 1
        }

        flushProse()
        blocksCache.setObject(CachedBlocksBox(blocks), forKey: key)
        return blocks
    }

    private static func isPipeTableRow(_ line: String) -> Bool {
        guard line.contains("|") else { return false }
        return splitPipeRow(line).count >= 2
    }

    private static func isPipeTableSeparator(_ line: String) -> Bool {
        guard line.contains("|") && line.contains("-") else { return false }
        let cleaned = line.replacingOccurrences(of: "|", with: "")
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: ":", with: "")
            .trimmingCharacters(in: .whitespaces)
        return cleaned.isEmpty
    }

    private static func splitPipeRow(_ line: String) -> [String] {
        var s = line.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("|") { s.removeFirst() }
        if s.hasSuffix("|") { s.removeLast() }
        return s.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private static let numberedListRegex = try? NSRegularExpression(pattern: #"^(\s*)(\d+\.)\s+(.*)$"#)
    private static let bulletListRegex = try? NSRegularExpression(pattern: #"^(\s*)[-*+]\s+(.*)$"#)
    private static let fallbackBoldRegex = try? NSRegularExpression(pattern: #"\*\*([^\*\n]+?)\*\*"#)

    static func renderProse(
        _ markdown: String,
        isSecondary: Bool = false,
        fontSize: CGFloat = MacTypography.bodyFontSize
    ) -> NSAttributedString {
        let cacheKey = "v3|r\(MacTypography.revision)|\(isSecondary ? "S" : "P")|\(Int(fontSize * 10))|\(markdown)" as NSString
        if let hit = proseCache.object(forKey: cacheKey) {
            return hit
        }

        let baseColor = isSecondary ? MacTheme.textSecondary : MacTheme.textPrimary
        let trimmed = markdown.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return NSAttributedString(string: "") }

        let result = NSMutableAttributedString()
        let lines = trimmed.components(separatedBy: "\n")
        var pendingParagraphBreak = false
        let bodyFont = MacTypography.font(size: fontSize, weight: .regular)

        for line in lines {
            let trimmedLine = line.trimmingCharacters(in: .whitespaces)
            if trimmedLine.isEmpty {
                if !result.string.isEmpty { pendingParagraphBreak = true }
                continue
            }

            if !result.string.isEmpty {
                result.append(NSAttributedString(string: "\n"))
            }

            let extraTopSpacing: CGFloat = pendingParagraphBreak ? 8 : 0
            pendingParagraphBreak = false

            if trimmedLine == "---" || trimmedLine == "***" || trimmedLine == "___" {
                let p = NSMutableParagraphStyle()
                p.paragraphSpacingBefore = 8 + extraTopSpacing
                p.paragraphSpacing = 8
                result.append(NSAttributedString(string: "────────────────────────────────────────", attributes: [
                    .font: MacTypography.font(size: 10),
                    .foregroundColor: MacTheme.hairlineSeparator,
                    .paragraphStyle: p
                ]))
            } else if trimmedLine.hasPrefix("#### ") {
                appendHeading(String(trimmedLine.dropFirst(5)), size: fontSize + 1.0, topSpacing: 10 + extraTopSpacing, baseColor: baseColor, to: result)
            } else if trimmedLine.hasPrefix("### ") {
                appendHeading(String(trimmedLine.dropFirst(4)), size: fontSize + 2.0, topSpacing: 12 + extraTopSpacing, baseColor: baseColor, to: result)
            } else if trimmedLine.hasPrefix("## ") {
                appendHeading(String(trimmedLine.dropFirst(3)), size: fontSize + 3.5, topSpacing: 14 + extraTopSpacing, baseColor: baseColor, to: result)
            } else if trimmedLine.hasPrefix("# ") {
                appendHeading(String(trimmedLine.dropFirst(2)), size: fontSize + 5.0, topSpacing: 16 + extraTopSpacing, baseColor: baseColor, to: result)
            } else if let m = matchRegex(bulletListRegex, in: line) {
                let indentSpaces = m.1.count
                let level = min(max(0, (indentSpaces + 1) / 2), 4)
                let baseIndent = CGFloat(level) * 18
                let bulletChar = "•"
                let p = NSMutableParagraphStyle()
                p.lineSpacing = 5.5
                p.firstLineHeadIndent = baseIndent
                p.headIndent = baseIndent + 16
                p.paragraphSpacingBefore = extraTopSpacing > 0 ? 6 : 3
                p.paragraphSpacing = 3.5

                let item = NSMutableAttributedString(string: "\(bulletChar)  ", attributes: [
                    .font: MacTypography.font(size: fontSize, weight: .semibold),
                    .foregroundColor: MacTheme.textSecondary,
                    .paragraphStyle: p
                ])
                item.append(renderInline(m.2, font: bodyFont, color: baseColor, paragraphStyle: p))
                result.append(item)
            } else if let m = matchRegex3(numberedListRegex, in: line) {
                let indentSpaces = m.1.count
                let level = min(indentSpaces / 2, 4)
                let baseIndent = CGFloat(level) * 18
                let numLabel = m.2
                let p = NSMutableParagraphStyle()
                p.lineSpacing = 5.5
                p.firstLineHeadIndent = baseIndent
                p.headIndent = baseIndent + (numLabel.count >= 3 ? 27 : 21)
                p.paragraphSpacingBefore = extraTopSpacing > 0 ? 8 : 5
                p.paragraphSpacing = 4

                let item = NSMutableAttributedString(string: "\(numLabel) ", attributes: [
                    .font: MacTypography.monospacedDigitsFont(size: fontSize, weight: .semibold),
                    .foregroundColor: MacTheme.textPrimary,
                    .paragraphStyle: p
                ])
                item.append(renderInline(m.3, font: bodyFont, color: baseColor, paragraphStyle: p))
                result.append(item)
            } else {
                let p = NSMutableParagraphStyle()
                p.lineSpacing = 5.5
                p.paragraphSpacingBefore = extraTopSpacing
                p.paragraphSpacing = 4
                result.append(renderInline(line, font: bodyFont, color: baseColor, paragraphStyle: p))
            }
        }

        proseCache.setObject(result, forKey: cacheKey)
        return result
    }

    private static func appendHeading(_ text: String, size: CGFloat, topSpacing: CGFloat, baseColor: NSColor, to dest: NSMutableAttributedString) {
        let p = NSMutableParagraphStyle()
        p.lineSpacing = 4
        p.paragraphSpacingBefore = topSpacing
        p.paragraphSpacing = 6
        let font = MacTypography.font(size: size, weight: .bold)
        dest.append(renderInline(text, font: font, color: baseColor, paragraphStyle: p))
    }

    private static func matchRegex(_ regex: NSRegularExpression?, in line: String) -> (String, String, String)? {
        guard let regex else { return nil }
        let ns = line as NSString
        guard let m = regex.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)),
              m.numberOfRanges >= 3 else { return nil }
        return (line, ns.substring(with: m.range(at: 1)), ns.substring(with: m.range(at: 2)))
    }

    private static func matchRegex3(_ regex: NSRegularExpression?, in line: String) -> (String, String, String, String)? {
        guard let regex else { return nil }
        let ns = line as NSString
        guard let m = regex.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)),
              m.numberOfRanges >= 4 else { return nil }
        return (line, ns.substring(with: m.range(at: 1)), ns.substring(with: m.range(at: 2)), ns.substring(with: m.range(at: 3)))
    }

    static func renderInline(
        _ text: String,
        font: NSFont,
        color: NSColor,
        paragraphStyle: NSParagraphStyle? = nil
    ) -> NSAttributedString {
        let p: NSParagraphStyle
        if let provided = paragraphStyle {
            p = provided
        } else {
            let def = NSMutableParagraphStyle()
            def.lineSpacing = 5.5
            p = def
        }

        let baseAttrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color,
            .paragraphStyle: p
        ]

        var options = AttributedString.MarkdownParsingOptions()
        options.interpretedSyntax = .inlineOnlyPreservingWhitespace

        guard let parsed = try? AttributedString(markdown: text, options: options) else {
            return applyCJKBoldFallback(text, font: font, baseAttrs: baseAttrs)
        }

        let mutable = NSMutableAttributedString()
        var previousLink: URL?
        for run in parsed.runs {
            let segment = String(parsed[run.range].characters)
            guard !segment.isEmpty else { continue }
            let intent = run.inlinePresentationIntent ?? []
            let currentLink = run.link
            let isFirstRunOfLink = (currentLink != nil) && (currentLink != previousLink)
            previousLink = currentLink

            if isFirstRunOfLink,
               let link = currentLink,
               let assetName = PierFileIcon.resolvedIconAssetName(forLink: link, linkText: segment),
               let iconPrefix = PierFileIcon.inlineAttachmentString(
                   forAssetName: assetName,
                   font: font,
                   link: link,
                   paragraphStyle: p
               ) {
                mutable.append(iconPrefix)
            }

            if intent.contains(.code) {
                var codeAttrs = baseAttrs
                let monoSize = max(11.5, font.pointSize - 1.0)
                codeAttrs[.font] = MacTypography.codeFont(size: monoSize, weight: .regular)
                codeAttrs[.foregroundColor] = currentLink != nil ? MacTheme.linkBlue : MacTheme.inlineCodeText
                codeAttrs[.macInlineCode] = true
                if let link = currentLink {
                    codeAttrs[.link] = link
                }
                mutable.append(NSAttributedString(string: "\u{202F}\(segment)\u{202F}", attributes: codeAttrs))
                continue
            }

            var runAttrs = baseAttrs
            if intent.contains(.stronglyEmphasized) && intent.contains(.emphasized) {
                runAttrs[.font] = MacTypography.font(size: font.pointSize, weight: .bold, italic: true)
                runAttrs[.foregroundColor] = MacTheme.textPrimary
            } else if intent.contains(.stronglyEmphasized) {
                runAttrs[.font] = MacTypography.font(size: font.pointSize, weight: .bold)
                runAttrs[.foregroundColor] = MacTheme.textPrimary
            } else if intent.contains(.emphasized) {
                runAttrs[.font] = MacTypography.font(size: font.pointSize, weight: .regular, italic: true)
            }

            if intent.contains(.strikethrough) {
                runAttrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
                runAttrs[.foregroundColor] = MacTheme.textSecondary
            }

            if let link = run.link {
                runAttrs[.link] = link
                runAttrs[.foregroundColor] = MacTheme.linkBlue
                // Clean Antigravity link style: crisp blue, no harsh underline clutter
            }

            if intent.isEmpty && run.link == nil && segment.contains("**") {
                mutable.append(applyCJKBoldFallback(segment, font: font, baseAttrs: runAttrs))
            } else {
                mutable.append(NSAttributedString(string: segment, attributes: runAttrs))
            }
        }
        return mutable
    }

    private static func applyCJKBoldFallback(
        _ segment: String,
        font: NSFont,
        baseAttrs: [NSAttributedString.Key: Any]
    ) -> NSAttributedString {
        guard let regex = fallbackBoldRegex else {
            return NSAttributedString(string: segment, attributes: baseAttrs)
        }
        let ns = segment as NSString
        let matches = regex.matches(in: segment, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else {
            return NSAttributedString(string: segment, attributes: baseAttrs)
        }

        let out = NSMutableAttributedString()
        var cursor = 0
        var boldAttrs = baseAttrs
        boldAttrs[.font] = MacTypography.font(size: font.pointSize, weight: .bold)
        boldAttrs[.foregroundColor] = MacTheme.textPrimary

        for m in matches {
            if m.range.location > cursor {
                let prefix = ns.substring(with: NSRange(location: cursor, length: m.range.location - cursor))
                out.append(NSAttributedString(string: prefix, attributes: baseAttrs))
            }
            let inner = ns.substring(with: m.range(at: 1))
            out.append(NSAttributedString(string: inner, attributes: boldAttrs))
            cursor = m.range.location + m.range.length
        }
        if cursor < ns.length {
            out.append(NSAttributedString(string: ns.substring(from: cursor), attributes: baseAttrs))
        }
        return out
    }

    static var codeFont: NSFont {
        MacTypography.codeFont()
    }

    fileprivate static func computeTableLayout(
        headers: [String],
        rows: [[String]],
        availableWidth: CGFloat,
        fontSize: CGFloat
    ) -> MacComputedTableLayout {
        let safeW = max(220, floor(availableWidth))
        let colCount = max(1, max(headers.count, rows.map(\.count).max() ?? 0))
        var hasher = Hasher()
        hasher.combine(headers)
        for r in rows { hasher.combine(r) }
        let cacheKey = "tbl|r\(MacTypography.revision)|w\(Int(safeW))|f\(Int(fontSize * 10))|h\(hasher.finalize())" as NSString
        if let hit = tableLayoutCache.object(forKey: cacheKey) {
            return hit
        }

        let cellPt = max(12.0, fontSize - 1.5)
        let headerFont = MacTypography.font(size: cellPt, weight: .semibold)
        let cellFont = MacTypography.font(size: cellPt, weight: .regular)
        let cellP = NSMutableParagraphStyle()
        cellP.lineSpacing = 3.5

        let padX: CGFloat = 12
        let padY: CGFloat = 8

        var allRenderedRows: [[NSAttributedString]] = []
        var naturalColWidths = Array(repeating: CGFloat(88), count: colCount)

        func buildRenderedRow(_ vals: [String], isHeader: Bool) -> [NSAttributedString] {
            var rendered: [NSAttributedString] = []
            for c in 0..<colCount {
                let raw = c < vals.count ? vals[c] : ""
                let attr = renderInline(
                    raw,
                    font: isHeader ? headerFont : cellFont,
                    color: isHeader ? MacTheme.textPrimary : MacTheme.textSecondary,
                    paragraphStyle: cellP
                )
                rendered.append(attr)
                let singleW = ceil(attr.size().width) + padX * 2 + 4
                naturalColWidths[c] = max(naturalColWidths[c], singleW)
            }
            return rendered
        }

        allRenderedRows.append(buildRenderedRow(headers, isHeader: true))
        for r in rows {
            allRenderedRows.append(buildRenderedRow(r, isHeader: false))
        }

        let minColW: CGFloat = colCount <= 3 ? 110 : 124
        var colWidths = Array(repeating: minColW, count: colCount)
        let naturalSum = naturalColWidths.reduce(0, +)

        if naturalSum <= safeW {
            let extra = safeW - naturalSum
            let weights = naturalColWidths.map { max(1, $0) }
            let wSum = weights.reduce(0, +)
            for c in 0..<colCount {
                colWidths[c] = floor(naturalColWidths[c] + extra * (weights[c] / wSum))
            }
            colWidths[colCount - 1] += safeW - colWidths.reduce(0, +)
        } else if CGFloat(colCount) * minColW <= safeW {
            // Fit 100% of available card width with damped proportional column weights & multi-line cell wrapping
            let weights = naturalColWidths.map { pow(Double(min(max($0, minColW), 760)), 0.62) }
            let wSum = max(1e-3, weights.reduce(0, +))
            var assigned: CGFloat = 0
            for c in 0..<colCount {
                let rawShare = safeW * CGFloat(weights[c] / wSum)
                let clamped = max(min(naturalColWidths[c], minColW), floor(rawShare))
                colWidths[c] = clamped
                assigned += clamped
            }
            // Normalize sum cleanly to `safeW`
            if assigned != safeW {
                let diff = safeW - assigned
                if let widestIdx = colWidths.indices.max(by: { colWidths[$0] < colWidths[$1] }) {
                    colWidths[widestIdx] = max(minColW, colWidths[widestIdx] + diff)
                }
            }
        } else {
            // Wide 6+ column table: horizontal scrolling, ensuring totalW >= safeW
            for c in 0..<colCount {
                colWidths[c] = min(max(minColW, naturalColWidths[c]), 320)
            }
            let sum = colWidths.reduce(0, +)
            if sum < safeW {
                colWidths[colCount - 1] += (safeW - sum)
            }
        }

        let totalW = colWidths.reduce(0, +)
        var rowHeights: [CGFloat] = []
        rowHeights.reserveCapacity(allRenderedRows.count)

        for renderedRow in allRenderedRows {
            var maxCellH: CGFloat = 18
            for c in 0..<colCount {
                let textW = max(36, colWidths[c] - padX * 2)
                let h = measureAttributedHeight(renderedRow[c], width: textW)
                maxCellH = max(maxCellH, h)
            }
            rowHeights.append(max(36, ceil(maxCellH) + padY * 2))
        }

        let computed = MacComputedTableLayout(
            colCount: colCount,
            colWidths: colWidths,
            rowHeights: rowHeights,
            totalWidth: totalW,
            totalHeight: rowHeights.reduce(0, +),
            renderedRows: allRenderedRows,
            padX: padX,
            padY: padY
        )
        tableLayoutCache.setObject(computed, forKey: cacheKey)
        return computed
    }

    static func measureBlock(_ block: MacMarkdownBlock, width: CGFloat, fontSize: CGFloat = MacTypography.bodyFontSize) -> CGFloat {
        let safeW = max(100, floor(width))
        switch block {
        case .prose(let md):
            let attr = renderProse(md, isSecondary: false, fontSize: fontSize)
            return measureAttributedHeight(attr, width: safeW)

        case .blockquote(let quote):
            let attr = renderProse(quote, isSecondary: true, fontSize: max(12.5, fontSize - 0.5))
            return measureAttributedHeight(attr, width: max(60, safeW - 36)) + 18

        case .codeBlock(_, let code):
            let display = code.isEmpty ? " " : code
            let lines = display.components(separatedBy: "\n")
            let cf = codeFont
            let singleLineH = ceil(cf.ascender - cf.descender + max(0, cf.leading))
            let lineCount = max(1, lines.count)
            let textH = CGFloat(lineCount) * singleLineH + CGFloat(max(0, lineCount - 1)) * 3.0
            return 30 + 1 + textH + 22

        case .table(let headers, let rows):
            let tbl = computeTableLayout(headers: headers, rows: rows, availableWidth: safeW - 2, fontSize: fontSize)
            return tbl.totalHeight + 2
        }
    }

    static func measureMarkdownHeight(cacheId: String, markdown: String, width: CGFloat, fontSize: CGFloat = MacTypography.bodyFontSize) -> CGFloat {
        let wBucket = Int(max(100, floor(width)))
        let key = "v3|r\(MacTypography.revision)|\(cacheId)|\(markdown.hashValue)|\(wBucket)|\(Int(fontSize * 10))"
        heightLock.lock()
        if let hit = heightCache[key] {
            heightLock.unlock()
            return hit
        }
        heightLock.unlock()

        let blocks = parseBlocks(markdown)
        guard !blocks.isEmpty else { return 22 }
        var total: CGFloat = 0
        for (idx, b) in blocks.enumerated() {
            if idx > 0 { total += 10 }
            total += measureBlock(b, width: CGFloat(wBucket), fontSize: fontSize)
        }

        heightLock.lock()
        if heightCache.count > 4096 { heightCache.removeAll(keepingCapacity: true) }
        heightCache[key] = total
        heightLock.unlock()
        return total
    }
}

// MARK: - Block Views

final class MacCodeBlockView: MacThemedView {
    private let codeLanguage: String?
    private let codeText: String
    private let headerBar = MacThemedView()
    private let langLabel = NSTextField.makeLabel("", font: .monospacedSystemFont(ofSize: 11, weight: .semibold), color: MacTheme.textSecondary)
    private let copyButton = NSButton()
    private let divider = MacHairlineView()
    private let scrollView = MacNestedScrollView()
    private let codeTextView = MacSelectableCodeTextView()

    init(language: String?, code: String) {
        self.codeLanguage = language
        self.codeText = code
        super.init(frame: .zero)
        backgroundFillColor = MacTheme.codeBlockFill
        borderStrokeColor = MacTheme.hairlineSeparator
        borderWidthValue = 1
        cornerRadiusValue = 10

        headerBar.backgroundFillColor = MacTheme.chipFill
        langLabel.stringValue = ((language?.isEmpty == false) ? language! : "text").lowercased()

        copyButton.bezelStyle = .inline
        copyButton.isBordered = false
        copyButton.title = "复制"
        copyButton.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: "复制")
        copyButton.imagePosition = .imageLeading
        copyButton.font = .systemFont(ofSize: 11.5, weight: .medium)
        copyButton.contentTintColor = MacTheme.textSecondary
        copyButton.target = self
        copyButton.action = #selector(didTapCopy)

        scrollView.drawsBackground = false
        scrollView.hasHorizontalScroller = true
        scrollView.hasVerticalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.allowVerticalScroll = false

        codeTextView.drawsBackground = false
        codeTextView.isEditable = false
        codeTextView.isSelectable = true
        codeTextView.isHorizontallyResizable = true
        codeTextView.isVerticallyResizable = true
        codeTextView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        codeTextView.textContainerInset = NSSize(width: 12, height: 10)
        codeTextView.textContainer?.widthTracksTextView = false
        codeTextView.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        applyHighlightedCode()
        scrollView.documentView = codeTextView

        [headerBar, divider, scrollView].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            addSubview($0)
        }
        [langLabel, copyButton].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            headerBar.addSubview($0)
        }

        NSLayoutConstraint.activate([
            headerBar.topAnchor.constraint(equalTo: topAnchor),
            headerBar.leadingAnchor.constraint(equalTo: leadingAnchor),
            headerBar.trailingAnchor.constraint(equalTo: trailingAnchor),
            headerBar.heightAnchor.constraint(equalToConstant: 30),

            langLabel.leadingAnchor.constraint(equalTo: headerBar.leadingAnchor, constant: 12),
            langLabel.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),

            copyButton.trailingAnchor.constraint(equalTo: headerBar.trailingAnchor, constant: -10),
            copyButton.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),

            divider.topAnchor.constraint(equalTo: headerBar.bottomAnchor),
            divider.leadingAnchor.constraint(equalTo: leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: trailingAnchor),

            scrollView.topAnchor.constraint(equalTo: divider.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyHighlightedCode()
    }

    private func applyHighlightedCode() {
        let p = NSMutableParagraphStyle()
        p.lineSpacing = 3
        let match = effectiveAppearance.bestMatch(from: [.darkAqua, .vibrantDark, .aqua, .vibrantLight])
        let isDark = (match == .darkAqua || match == .vibrantDark || match == nil)
        let attr = PierSyntaxHighlighter.highlightAttributedString(
            code: codeText,
            languageHint: codeLanguage,
            font: MacMarkdownRenderer.codeFont,
            baseColor: MacTheme.textPrimary,
            paragraphStyle: p,
            isDark: isDark
        )
        codeTextView.textStorage?.setAttributedString(attr)
    }

    @objc private func didTapCopy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(codeText, forType: .string)
        copyButton.title = "已复制"
        copyButton.image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: nil)
        copyButton.contentTintColor = MacTheme.codexGreen
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) { [weak self] in
            self?.copyButton.title = "复制"
            self?.copyButton.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil)
            self?.copyButton.contentTintColor = MacTheme.textSecondary
        }
    }
}

final class MacBlockquoteView: MacThemedView {
    let proseView = MacMarkdownProseView()
    private let rail = MacThemedView()

    init(text: String, fontSize: CGFloat = 13.5) {
        super.init(frame: .zero)
        backgroundFillColor = MacTheme.codeBlockFill
        cornerRadiusValue = 9
        rail.backgroundFillColor = MacTheme.textTertiary
        rail.cornerRadiusValue = 1.5
        proseView.setAttributedMarkdown(MacMarkdownRenderer.renderProse(text, isSecondary: true, fontSize: fontSize))

        [rail, proseView].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            addSubview($0)
        }

        NSLayoutConstraint.activate([
            rail.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            rail.topAnchor.constraint(equalTo: topAnchor, constant: 9),
            rail.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -9),
            rail.widthAnchor.constraint(equalToConstant: 3),

            proseView.leadingAnchor.constraint(equalTo: rail.trailingAnchor, constant: 11),
            proseView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            proseView.topAnchor.constraint(equalTo: topAnchor, constant: 9),
            proseView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -9)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

fileprivate final class MacComputedTableLayout: NSObject {
    let colCount: Int
    let colWidths: [CGFloat]
    let rowHeights: [CGFloat]
    let totalWidth: CGFloat
    let totalHeight: CGFloat
    let renderedRows: [[NSAttributedString]]
    let padX: CGFloat
    let padY: CGFloat

    init(
        colCount: Int,
        colWidths: [CGFloat],
        rowHeights: [CGFloat],
        totalWidth: CGFloat,
        totalHeight: CGFloat,
        renderedRows: [[NSAttributedString]],
        padX: CGFloat,
        padY: CGFloat
    ) {
        self.colCount = colCount
        self.colWidths = colWidths
        self.rowHeights = rowHeights
        self.totalWidth = totalWidth
        self.totalHeight = totalHeight
        self.renderedRows = renderedRows
        self.padX = padX
        self.padY = padY
    }
}

final class MacMarkdownTableView: MacThemedView {
    private let headers: [String]
    private let rows: [[String]]
    private let fontSize: CGFloat
    private let scroll = MacNestedScrollView()
    private let doc = MacThemedView()
    private var lastBuiltWidth: Int = 0
    private var lastBuiltRev: Int = -1

    init(headers: [String], rows: [[String]], fontSize: CGFloat = MacTypography.bodyFontSize) {
        self.headers = headers
        self.rows = rows
        self.fontSize = fontSize
        super.init(frame: .zero)
        backgroundFillColor = MacTheme.codeBlockFill
        borderStrokeColor = MacTheme.hairlineSeparator
        borderWidthValue = 1
        cornerRadiusValue = 10
        layer?.masksToBounds = true

        scroll.drawsBackground = false
        scroll.hasHorizontalScroller = true
        scroll.hasVerticalScroller = false
        scroll.autohidesScrollers = true
        scroll.allowVerticalScroll = false
        scroll.documentView = doc
        addSubview(scroll)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        let innerW = max(200, bounds.width - 2)
        let innerH = max(20, bounds.height - 2)
        scroll.frame = NSRect(x: 1, y: 1, width: innerW, height: innerH)

        let wInt = Int(floor(innerW))
        if wInt != lastBuiltWidth || lastBuiltRev != MacTypography.revision {
            lastBuiltWidth = wInt
            lastBuiltRev = MacTypography.revision
            rebuildCells(availableWidth: CGFloat(wInt))
        }
    }

    private func rebuildCells(availableWidth: CGFloat) {
        doc.subviews.forEach { $0.removeFromSuperview() }
        let tbl = MacMarkdownRenderer.computeTableLayout(
            headers: headers,
            rows: rows,
            availableWidth: availableWidth,
            fontSize: fontSize
        )
        doc.frame = NSRect(x: 0, y: 0, width: tbl.totalWidth, height: tbl.totalHeight)

        var y: CGFloat = 0
        for (rIdx, renderedRow) in tbl.renderedRows.enumerated() {
            let rowH = tbl.rowHeights[rIdx]
            let isHeader = (rIdx == 0)

            if isHeader {
                let headerBg = MacThemedView(frame: NSRect(x: 0, y: y, width: tbl.totalWidth, height: rowH))
                headerBg.backgroundFillColor = MacTheme.chipFill
                doc.addSubview(headerBg)
            }

            if rIdx > 0 {
                let hLine = MacThemedView(frame: NSRect(x: 0, y: y, width: tbl.totalWidth, height: 0.5))
                hLine.backgroundFillColor = MacTheme.hairlineSeparator
                doc.addSubview(hLine)
            }

            var x: CGFloat = 0
            for c in 0..<tbl.colCount {
                let colW = tbl.colWidths[c]
                if c > 0 {
                    let vLine = MacThemedView(frame: NSRect(x: x, y: y, width: 0.5, height: rowH))
                    vLine.backgroundFillColor = MacTheme.hairlineSeparator.withAlphaComponent(0.65)
                    doc.addSubview(vLine)
                }

                let cellView = MacMarkdownProseView()
                cellView.setAttributedMarkdown(renderedRow[c])
                cellView.frame = NSRect(
                    x: x + tbl.padX,
                    y: y + tbl.padY,
                    width: max(30, colW - tbl.padX * 2),
                    height: max(18, rowH - tbl.padY * 2)
                )
                doc.addSubview(cellView)
                x += colW
            }
            y += rowH
        }
    }
}

final class MacMarkdownContentView: MacThemedView {
    private var renderedMarkdown: String?
    private var renderedFontSize: CGFloat = 0
    private var renderedTypographyRev: Int = -1
    private var blockEntries: [(block: MacMarkdownBlock, view: NSView)] = []

    func configure(markdown: String, fontSize: CGFloat = MacTypography.bodyFontSize) {
        if renderedMarkdown != markdown || abs(renderedFontSize - fontSize) > 0.1 || renderedTypographyRev != MacTypography.revision {
            renderedMarkdown = markdown
            renderedFontSize = fontSize
            renderedTypographyRev = MacTypography.revision
            subviews.forEach { $0.removeFromSuperview() }
            blockEntries.removeAll()

            let blocks = MacMarkdownRenderer.parseBlocks(markdown)
            for block in blocks {
                let v: NSView
                switch block {
                case .prose(let md):
                    let pv = MacMarkdownProseView()
                    pv.setAttributedMarkdown(MacMarkdownRenderer.renderProse(md, isSecondary: false, fontSize: fontSize))
                    v = pv
                case .codeBlock(let lang, let code):
                    v = MacCodeBlockView(language: lang, code: code)
                case .table(let headers, let rows):
                    v = MacMarkdownTableView(headers: headers, rows: rows, fontSize: fontSize)
                case .blockquote(let quote):
                    v = MacBlockquoteView(text: quote, fontSize: max(12.5, fontSize - 0.5))
                }
                addSubview(v)
                blockEntries.append((block, v))
            }
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let w = max(100, bounds.width)
        var y: CGFloat = 0
        for (idx, item) in blockEntries.enumerated() {
            if idx > 0 { y += 10 }
            let h = MacMarkdownRenderer.measureBlock(item.block, width: w, fontSize: renderedFontSize)
            item.view.frame = NSRect(x: 0, y: y, width: w, height: h)
            y += h
        }
    }
}
