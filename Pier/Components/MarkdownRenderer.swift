import UIKit

protocol PierSelectionContextProviding: AnyObject {
    var canQuoteSelection: Bool { get }
    var canStartSideChatFromSelection: Bool { get }
}

final class PierSelectionMenuDelegate: NSObject, UITextViewDelegate {
    static let shared = PierSelectionMenuDelegate()

    private static func resolveContext(from view: UIView) -> PierSelectionContextProviding? {
        var responder: UIResponder? = view
        while let current = responder {
            if let provider = current as? PierSelectionContextProviding {
                return provider
            }
            responder = current.next
        }
        return nil
    }

    static func buildSelectionMenu(
        for textView: UITextView,
        range: NSRange,
        suggestedActions: [UIMenuElement]
    ) -> UIMenu? {
        guard range.length > 0,
              let ctx = resolveContext(from: textView),
              ctx.canQuoteSelection else {
            return UIMenu(children: suggestedActions)
        }
        let ns = (textView.text ?? "") as NSString
        guard range.location != NSNotFound, range.location + range.length <= ns.length else {
            return UIMenu(children: suggestedActions)
        }
        let selected = ns.substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !selected.isEmpty else {
            return UIMenu(children: suggestedActions)
        }

        var customActions: [UIAction] = [
            UIAction(title: "引用", image: UIImage(systemName: "text.quote")) { [weak textView] _ in
                textView?.selectedTextRange = nil
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                NotificationCenter.default.post(
                    name: .pierQuoteSelectionRequested,
                    object: textView,
                    userInfo: ["text": selected]
                )
            }
        ]
        if ctx.canStartSideChatFromSelection {
            customActions.append(
                UIAction(title: "Side Chat", image: UIImage(systemName: "sidebar.right")) { [weak textView] _ in
                    textView?.selectedTextRange = nil
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    NotificationCenter.default.post(
                        name: .pierStartSideChatRequested,
                        object: textView,
                        userInfo: ["text": selected]
                    )
                }
            )
        }

        let leadingGroup = UIMenu(title: "", options: .displayInline, children: customActions)
        return UIMenu(children: [leadingGroup] + suggestedActions)
    }

    func textView(
        _ textView: UITextView,
        editMenuForTextIn range: NSRange,
        suggestedActions: [UIMenuElement]
    ) -> UIMenu? {
        Self.buildSelectionMenu(for: textView, range: range, suggestedActions: suggestedActions)
    }
}

extension NSAttributedString.Key {
    static let pierInlineCode = NSAttributedString.Key("pierInlineCode")
}

/// UITextView subclass that draws crisp rounded-corner pills behind `.pierInlineCode` spans
/// (matching Claude iOS / native Markdown style instead of harsh 90° NSAttributedString background boxes).
final class PierMarkdownTextView: UITextView, UITextViewDelegate {
    private let pillsLayer = CAShapeLayer()

    override init(frame: CGRect, textContainer: NSTextContainer?) {
        super.init(frame: frame, textContainer: textContainer)
        setup()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func setup() {
        backgroundColor = .clear
        isEditable = false
        isScrollEnabled = false
        textContainerInset = .zero
        textContainer.lineFragmentPadding = 0
        delegate = self
        linkTextAttributes = [.foregroundColor: PierTheme.accent]

        pillsLayer.lineWidth = 0.5
        layer.insertSublayer(pillsLayer, at: 0)
    }

    func textView(_ textView: UITextView, primaryActionFor textItem: UITextItem, defaultAction: UIAction) -> UIAction? {
        guard case .link(let url) = textItem.content else {
            return defaultAction
        }
        let scheme = url.scheme?.lowercased() ?? ""
        if scheme == "conversation" {
            return UIAction { _ in
                let rawTarget = (url.host ?? "") + url.path
                let convId = rawTarget.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
                if !convId.isEmpty {
                    NotificationCenter.default.post(
                        name: .pierOpenConversationLinkRequested,
                        object: nil,
                        userInfo: ["conversationId": convId]
                    )
                }
            }
        }
        if url.isFileURL || scheme == "file" {
            return UIAction { _ in
                NotificationCenter.default.post(
                    name: .pierOpenFileLinkRequested,
                    object: nil,
                    userInfo: [
                        "url": url.absoluteString,
                        "path": url.path,
                        "fragment": url.fragment ?? ""
                    ]
                )
            }
        }
        return defaultAction
    }

    func textView(
        _ textView: UITextView,
        editMenuForTextIn range: NSRange,
        suggestedActions: [UIMenuElement]
    ) -> UIMenu? {
        PierSelectionMenuDelegate.buildSelectionMenu(for: textView, range: range, suggestedActions: suggestedActions)
    }

    override var attributedText: NSAttributedString! {
        didSet {
            setNeedsLayout()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        updateCodePills()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        updateCodePills()
    }

    private func updateCodePills() {
        pillsLayer.frame = bounds
        pillsLayer.fillColor = PierTheme.inlineCodeFill.cgColor
        pillsLayer.strokeColor = PierTheme.inlineCodeBorder.cgColor

        guard let attr = attributedText, attr.length > 0, bounds.width > 0 else {
            pillsLayer.path = nil
            return
        }

        let combined = UIBezierPath()
        let fullRange = NSRange(location: 0, length: attr.length)
        let insetX = textContainerInset.left
        let insetY = textContainerInset.top

        if let tlm = textLayoutManager, let tcm = tlm.textContentManager {
            let docStart = tcm.documentRange.location
            attr.enumerateAttribute(.pierInlineCode, in: fullRange, options: []) { value, range, _ in
                guard (value as? Bool) == true, range.length > 0 else { return }
                guard let startLoc = tcm.location(docStart, offsetBy: range.location),
                      let endLoc = tcm.location(startLoc, offsetBy: range.length),
                      let textRange = NSTextRange(location: startLoc, end: endLoc) else { return }

                let font = (attr.attribute(.font, at: range.location, effectiveRange: nil) as? UIFont)
                    ?? UIFont.monospacedSystemFont(ofSize: 13.5, weight: .regular)
                let maxPillHeight = ceil(font.lineHeight) + 2.5

                tlm.ensureLayout(for: textRange)
                // `.standard` returns exact tight typographic bounds per wrapped line (never stretches to right margin!)
                tlm.enumerateTextSegments(in: textRange, type: .standard, options: .rangeNotRequired) { _, frame, _, _ in
                    var r = frame.offsetBy(dx: insetX, dy: insetY)
                    guard r.width > 1, r.height > 1 else { return true }
                    if r.height > maxPillHeight {
                        r.size.height = maxPillHeight
                    }
                    let pill = CGRect(
                        x: r.origin.x - 1.5,
                        y: r.origin.y + 0.5,
                        width: r.size.width + 3.0,
                        height: r.size.height - 0.5
                    )
                    combined.append(UIBezierPath(roundedRect: pill, cornerRadius: 5.5))
                    return true
                }
            }
        }
        pillsLayer.path = combined.cgPath
    }
}

enum MarkdownBlock: Equatable {
    case prose(String)
    case codeBlock(language: String?, code: String)
    case table(headers: [String], rows: [[String]])
    case blockquote(String)
}

enum MarkdownRenderer {
    /// Splits Markdown into structured blocks so code blocks, tables, and blockquotes render in dedicated native UIKit views.
    static func parseBlocks(_ markdown: String) -> [MarkdownBlock] {
        let trimmed = markdown.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        let lines = trimmed.components(separatedBy: "\n")
        var blocks: [MarkdownBlock] = []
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

            // 1) Fenced code block: ```lang or ~~~lang
            if stripped.hasPrefix("```") || stripped.hasPrefix("~~~") {
                flushProse()
                let fenceChar = stripped.first!
                let fencePrefix = String(repeating: fenceChar, count: 3)
                let langRaw = String(stripped.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                let language = langRaw.isEmpty ? nil : langRaw
                var codeLines: [String] = []
                i += 1
                while i < lines.count {
                    let cur = lines[i]
                    if cur.trimmingCharacters(in: .whitespaces).hasPrefix(fencePrefix) {
                        i += 1
                        break
                    }
                    codeLines.append(cur)
                    i += 1
                }
                blocks.append(.codeBlock(language: language, code: codeLines.joined(separator: "\n")))
                continue
            }

            // 2) Markdown pipe table: header row + separator row (|---|---|)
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

            // 3) Blockquote block: consecutive `> ...` lines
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

    /// Renders prose Markdown with true headings, bold/italic/strikethrough, inline code pills, links, nested bullets & numbered lists.
    static func renderProse(_ markdown: String, baseColor: UIColor = PierTheme.textPrimary, fontSize: CGFloat = 15) -> NSAttributedString {
        let trimmed = markdown.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return NSAttributedString(string: "") }

        let result = NSMutableAttributedString()
        let lines = trimmed.components(separatedBy: "\n")
        var pendingParagraphBreak = false

        for line in lines {
            let trimmedLine = line.trimmingCharacters(in: .whitespaces)
            if trimmedLine.isEmpty {
                if !result.string.isEmpty { pendingParagraphBreak = true }
                continue
            }

            if !result.string.isEmpty {
                result.append(NSAttributedString(string: "\n"))
            }

            let extraTopSpacing: CGFloat = pendingParagraphBreak ? 7 : 0
            pendingParagraphBreak = false

            if trimmedLine == "---" || trimmedLine == "***" || trimmedLine == "___" {
                let p = NSMutableParagraphStyle()
                p.paragraphSpacingBefore = 6 + extraTopSpacing
                p.paragraphSpacing = 6
                result.append(NSAttributedString(string: "────────────────────────", attributes: [
                    .font: UIFont.systemFont(ofSize: 10),
                    .foregroundColor: PierTheme.hairlineSeparator,
                    .paragraphStyle: p
                ]))
            } else if trimmedLine.hasPrefix("#### ") {
                appendHeading(String(trimmedLine.dropFirst(5)), size: fontSize + 0.5, topSpacing: 8 + extraTopSpacing, baseColor: baseColor, to: result)
            } else if trimmedLine.hasPrefix("### ") {
                appendHeading(String(trimmedLine.dropFirst(4)), size: fontSize + 1.5, topSpacing: 10 + extraTopSpacing, baseColor: baseColor, to: result)
            } else if trimmedLine.hasPrefix("## ") {
                appendHeading(String(trimmedLine.dropFirst(3)), size: fontSize + 3, topSpacing: 12 + extraTopSpacing, baseColor: baseColor, to: result)
            } else if trimmedLine.hasPrefix("# ") {
                appendHeading(String(trimmedLine.dropFirst(2)), size: fontSize + 4.5, topSpacing: 14 + extraTopSpacing, baseColor: baseColor, to: result)
            } else if let m = matchRegex(bulletListRegex, in: line) {
                let indentSpaces = m.1.count
                let level = min(indentSpaces / 2, 3)
                let baseIndent = CGFloat(level) * 14
                let bulletChar = level == 0 ? "•" : "◦"
                let p = NSMutableParagraphStyle()
                p.lineSpacing = 4.5
                p.firstLineHeadIndent = baseIndent
                p.headIndent = baseIndent + 15
                p.paragraphSpacingBefore = extraTopSpacing > 0 ? 5 : 2
                p.paragraphSpacing = 3

                let item = NSMutableAttributedString(string: "\(bulletChar)  ", attributes: [
                    .font: UIFont.systemFont(ofSize: fontSize, weight: .semibold),
                    .foregroundColor: PierTheme.textSecondary,
                    .paragraphStyle: p
                ])
                item.append(renderInline(m.2, font: .systemFont(ofSize: fontSize), color: baseColor, paragraphStyle: p))
                result.append(item)
            } else if let m = matchRegex3(numberedListRegex, in: line) {
                let indentSpaces = m.1.count
                let level = min(indentSpaces / 2, 3)
                let baseIndent = CGFloat(level) * 14
                let numLabel = m.2
                let p = NSMutableParagraphStyle()
                p.lineSpacing = 4.5
                p.firstLineHeadIndent = baseIndent
                p.headIndent = baseIndent + (numLabel.count >= 3 ? 24 : 18)
                p.paragraphSpacingBefore = extraTopSpacing > 0 ? 5 : 2
                p.paragraphSpacing = 3

                let item = NSMutableAttributedString(string: "\(numLabel) ", attributes: [
                    .font: UIFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .semibold),
                    .foregroundColor: PierTheme.textSecondary,
                    .paragraphStyle: p
                ])
                item.append(renderInline(m.3, font: .systemFont(ofSize: fontSize), color: baseColor, paragraphStyle: p))
                result.append(item)
            } else {
                let p = NSMutableParagraphStyle()
                p.lineSpacing = 4.5
                p.paragraphSpacingBefore = extraTopSpacing
                p.paragraphSpacing = 3
                result.append(renderInline(line, font: .systemFont(ofSize: fontSize), color: baseColor, paragraphStyle: p))
            }
        }
        return result
    }

    static func render(_ markdown: String, baseColor: UIColor = PierTheme.textPrimary) -> NSAttributedString {
        renderProse(markdown, baseColor: baseColor)
    }

    private static func matchRegex(_ regex: NSRegularExpression?, in line: String) -> (String, String, String)? {
        guard let regex = regex else { return nil }
        let ns = line as NSString
        guard let m = regex.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)),
              m.numberOfRanges >= 3 else { return nil }
        return (line, ns.substring(with: m.range(at: 1)), ns.substring(with: m.range(at: 2)))
    }

    private static func matchRegex3(_ regex: NSRegularExpression?, in line: String) -> (String, String, String, String)? {
        guard let regex = regex else { return nil }
        let ns = line as NSString
        guard let m = regex.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)),
              m.numberOfRanges >= 4 else { return nil }
        return (line, ns.substring(with: m.range(at: 1)), ns.substring(with: m.range(at: 2)), ns.substring(with: m.range(at: 3)))
    }

    private static func appendHeading(_ text: String, size: CGFloat, topSpacing: CGFloat, baseColor: UIColor, to dest: NSMutableAttributedString) {
        let p = NSMutableParagraphStyle()
        p.lineSpacing = 3
        p.paragraphSpacingBefore = topSpacing
        p.paragraphSpacing = 4
        let font = UIFont.systemFont(ofSize: size, weight: .bold)
        dest.append(renderInline(text, font: font, color: baseColor, paragraphStyle: p))
    }

    /// Parses inline Markdown properly via `AttributedString.runs` and `run.inlinePresentationIntent`
    /// (with a CJK flanking fallback for `**bold（...）**text` patterns that CommonMark leaves unparsed).
    static func renderInline(
        _ text: String,
        font: UIFont,
        color: UIColor,
        paragraphStyle: NSParagraphStyle? = nil
    ) -> NSAttributedString {
        let p: NSParagraphStyle
        if let provided = paragraphStyle {
            p = provided
        } else {
            let def = NSMutableParagraphStyle()
            def.lineSpacing = 4.5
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
                let mono = UIFont.monospacedSystemFont(ofSize: max(11, font.pointSize - 1.5), weight: .regular)
                codeAttrs[.font] = mono
                codeAttrs[.foregroundColor] = currentLink != nil ? PierTheme.accent : PierTheme.inlineCodeText
                codeAttrs[.pierInlineCode] = true
                if let link = currentLink {
                    codeAttrs[.link] = link
                }
                // Narrow no-break space keeps tight visual padding without orphan wrapping
                mutable.append(NSAttributedString(string: "\u{202F}\(segment)\u{202F}", attributes: codeAttrs))
                continue
            }

            var runAttrs = baseAttrs
            if intent.contains(.stronglyEmphasized) && intent.contains(.emphasized) {
                if let desc = font.fontDescriptor.withSymbolicTraits([.traitBold, .traitItalic]) {
                    runAttrs[.font] = UIFont(descriptor: desc, size: font.pointSize)
                } else {
                    runAttrs[.font] = UIFont.systemFont(ofSize: font.pointSize, weight: .bold)
                }
            } else if intent.contains(.stronglyEmphasized) {
                runAttrs[.font] = UIFont.systemFont(ofSize: font.pointSize, weight: .bold)
                runAttrs[.foregroundColor] = PierTheme.textPrimary
            } else if intent.contains(.emphasized) {
                runAttrs[.font] = UIFont.italicSystemFont(ofSize: font.pointSize)
            }

            if intent.contains(.strikethrough) {
                runAttrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
                runAttrs[.foregroundColor] = PierTheme.textSecondary
            }

            if let link = run.link {
                runAttrs[.link] = link
                runAttrs[.foregroundColor] = PierTheme.accent
                runAttrs[.underlineStyle] = NSUnderlineStyle.single.rawValue
            }

            // Fallback for CommonMark CJK punctuation flanking edge case (e.g. **粗体（括号）**测试)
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
        font: UIFont,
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
        boldAttrs[.font] = UIFont.systemFont(ofSize: font.pointSize, weight: .bold)
        boldAttrs[.foregroundColor] = PierTheme.textPrimary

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
}

// MARK: - Native Blockquote View (Crisp Left Accent Rail)

final class PierBlockquoteView: UIView {
    init(text: String) {
        super.init(frame: .zero)
        backgroundColor = PierTheme.codeBlockFill
        layer.cornerRadius = 10
        layer.cornerCurve = .continuous
        clipsToBounds = true

        let bar = UIView()
        bar.backgroundColor = PierTheme.textTertiary
        bar.layer.cornerRadius = 1.5
        bar.translatesAutoresizingMaskIntoConstraints = false
        addSubview(bar)

        let tv = PierMarkdownTextView()
        tv.attributedText = MarkdownRenderer.renderProse(text, baseColor: PierTheme.textSecondary, fontSize: 13.5)
        tv.translatesAutoresizingMaskIntoConstraints = false
        addSubview(tv)

        NSLayoutConstraint.activate([
            bar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            bar.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            bar.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
            bar.widthAnchor.constraint(equalToConstant: 3),

            tv.topAnchor.constraint(equalTo: topAnchor, constant: 9),
            tv.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -9),
            tv.leadingAnchor.constraint(equalTo: bar.trailingAnchor, constant: 10),
            tv.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

// MARK: - Native Scrollable Code Block View (Zero Line-Wrapping + Language Header + Copy)

private final class PierSelectableCodeTextView: UITextView {
    override var intrinsicContentSize: CGSize {
        guard let attr = attributedText, attr.length > 0 else {
            return CGSize(width: 24, height: 18)
        }
        let rect = attr.boundingRect(
            with: CGSize(width: 24_000, height: 100_000),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            context: nil
        )
        return CGSize(width: ceil(rect.width) + 4, height: ceil(rect.height) + 2)
    }

    override var attributedText: NSAttributedString! {
        didSet { invalidateIntrinsicContentSize() }
    }
}

final class PierCodeBlockView: UIView {
    private let codeLanguage: String?
    private let codeText: String
    private let headerBar = UIView()
    private let langLabel = UILabel()
    private let copyButton = UIButton(type: .system)
    private let headerDivider = UIView()
    private let scrollView = UIScrollView()
    private let codeTextView = PierSelectableCodeTextView()

    init(language: String?, code: String) {
        self.codeLanguage = language
        self.codeText = code
        super.init(frame: .zero)
        setupUI(language: language, code: code)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func setupUI(language: String?, code: String) {
        backgroundColor = PierTheme.codeBlockFill
        layer.cornerRadius = 12
        layer.cornerCurve = .continuous
        layer.borderWidth = 0.5
        layer.borderColor = PierTheme.hairlineSeparator.cgColor
        clipsToBounds = true

        headerBar.backgroundColor = PierTheme.chipFill
        headerBar.translatesAutoresizingMaskIntoConstraints = false
        addSubview(headerBar)

        langLabel.text = (language?.isEmpty == false ? language! : "text").lowercased()
        langLabel.font = .monospacedSystemFont(ofSize: 11, weight: .semibold)
        langLabel.textColor = PierTheme.textSecondary
        langLabel.translatesAutoresizingMaskIntoConstraints = false
        headerBar.addSubview(langLabel)

        var copyCfg = UIButton.Configuration.plain()
        copyCfg.title = "复制"
        copyCfg.image = UIImage(systemName: "doc.on.doc", withConfiguration: UIImage.SymbolConfiguration(pointSize: 10.5, weight: .medium))
        copyCfg.imagePadding = 4
        copyCfg.baseForegroundColor = PierTheme.textSecondary
        copyCfg.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 8, bottom: 4, trailing: 6)
        copyCfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { inc in
            var out = inc
            out.font = .systemFont(ofSize: 11.5, weight: .medium)
            return out
        }
        copyButton.configuration = copyCfg
        copyButton.addTarget(self, action: #selector(didTapCopy), for: .touchUpInside)
        copyButton.translatesAutoresizingMaskIntoConstraints = false
        headerBar.addSubview(copyButton)

        headerDivider.backgroundColor = PierTheme.hairlineSeparator
        headerDivider.translatesAutoresizingMaskIntoConstraints = false
        addSubview(headerDivider)

        scrollView.showsHorizontalScrollIndicator = true
        scrollView.showsVerticalScrollIndicator = false
        scrollView.alwaysBounceHorizontal = false
        scrollView.alwaysBounceVertical = false
        scrollView.bounces = true
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scrollView)

        codeTextView.backgroundColor = .clear
        codeTextView.isEditable = false
        codeTextView.isSelectable = true
        codeTextView.isScrollEnabled = false
        codeTextView.textContainerInset = .zero
        codeTextView.textContainer.lineFragmentPadding = 0
        codeTextView.textContainer.widthTracksTextView = false
        codeTextView.textContainer.size = CGSize(width: 24_000, height: 100_000)
        codeTextView.delegate = PierSelectionMenuDelegate.shared
        applyHighlightedCode()
        codeTextView.setContentCompressionResistancePriority(.required, for: .horizontal)
        codeTextView.setContentCompressionResistancePriority(.required, for: .vertical)
        codeTextView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(codeTextView)

        NSLayoutConstraint.activate([
            headerBar.topAnchor.constraint(equalTo: topAnchor),
            headerBar.leadingAnchor.constraint(equalTo: leadingAnchor),
            headerBar.trailingAnchor.constraint(equalTo: trailingAnchor),
            headerBar.heightAnchor.constraint(equalToConstant: 30),

            langLabel.leadingAnchor.constraint(equalTo: headerBar.leadingAnchor, constant: 12),
            langLabel.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),

            copyButton.trailingAnchor.constraint(equalTo: headerBar.trailingAnchor, constant: -6),
            copyButton.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),

            headerDivider.topAnchor.constraint(equalTo: headerBar.bottomAnchor),
            headerDivider.leadingAnchor.constraint(equalTo: leadingAnchor),
            headerDivider.trailingAnchor.constraint(equalTo: trailingAnchor),
            headerDivider.heightAnchor.constraint(equalToConstant: 0.5),

            scrollView.topAnchor.constraint(equalTo: headerDivider.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),

            codeTextView.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 10),
            codeTextView.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -11),
            codeTextView.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor, constant: 12),
            codeTextView.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor, constant: -12),

            scrollView.frameLayoutGuide.heightAnchor.constraint(equalTo: scrollView.contentLayoutGuide.heightAnchor)
        ])
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) {
            applyHighlightedCode()
        }
    }

    private func applyHighlightedCode() {
        let monoFont = UIFont(name: "Menlo-Regular", size: 12) ?? UIFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        let p = NSMutableParagraphStyle()
        p.lineSpacing = 3
        let isDark = (traitCollection.userInterfaceStyle != .light)
        codeTextView.attributedText = PierSyntaxHighlighter.highlightAttributedString(
            code: codeText,
            languageHint: codeLanguage,
            font: monoFont,
            baseColor: PierTheme.textPrimary,
            paragraphStyle: p,
            isDark: isDark
        )
    }

    @objc private func didTapCopy() {
        UIPasteboard.general.string = codeText
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        var cfg = copyButton.configuration
        cfg?.title = "已复制"
        cfg?.image = UIImage(systemName: "checkmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 10.5, weight: .bold))
        cfg?.baseForegroundColor = PierTheme.codexGreen
        copyButton.configuration = cfg

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { [weak self] in
            guard let self = self else { return }
            var reset = self.copyButton.configuration
            reset?.title = "复制"
            reset?.image = UIImage(systemName: "doc.on.doc", withConfiguration: UIImage.SymbolConfiguration(pointSize: 10.5, weight: .medium))
            reset?.baseForegroundColor = PierTheme.textSecondary
            self.copyButton.configuration = reset
        }
    }
}

// MARK: - Native Scrollable Markdown Table View

final class PierMarkdownTableView: UIView {
    private let scrollView = UIScrollView()

    init(headers: [String], rows: [[String]]) {
        super.init(frame: .zero)
        setupUI(headers: headers, rows: rows)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func setupUI(headers: [String], rows: [[String]]) {
        backgroundColor = PierTheme.codeBlockFill
        layer.cornerRadius = 12
        layer.cornerCurve = .continuous
        layer.borderWidth = 0.5
        layer.borderColor = PierTheme.hairlineSeparator.cgColor
        clipsToBounds = true

        scrollView.showsHorizontalScrollIndicator = true
        scrollView.showsVerticalScrollIndicator = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scrollView)

        let colCount = max(headers.count, rows.map { $0.count }.max() ?? 0)
        guard colCount > 0 else { return }

        let headerFont = UIFont.systemFont(ofSize: 12.5, weight: .semibold)
        let cellFont = UIFont.systemFont(ofSize: 12.5, weight: .regular)
        var colWidths = Array(repeating: CGFloat(64), count: colCount)

        for c in 0..<colCount {
            if c < headers.count {
                let plain = MarkdownRenderer.renderInline(headers[c], font: headerFont, color: PierTheme.textPrimary).string
                let w = ceil((plain as NSString).size(withAttributes: [.font: headerFont]).width) + 22
                colWidths[c] = max(colWidths[c], min(w, 260))
            }
            for r in rows where c < r.count {
                let plain = MarkdownRenderer.renderInline(r[c], font: cellFont, color: PierTheme.textSecondary).string
                let w = ceil((plain as NSString).size(withAttributes: [.font: cellFont]).width) + 22
                colWidths[c] = max(colWidths[c], min(w, 260))
            }
        }

        let gridStack = UIStackView()
        gridStack.axis = .vertical
        gridStack.spacing = 0
        gridStack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(gridStack)

        func makeRow(_ values: [String], isHeader: Bool, showTopBorder: Bool) -> UIView {
            let wrap = UIView()
            wrap.backgroundColor = isHeader ? PierTheme.chipFill : .clear

            let rowStack = UIStackView()
            rowStack.axis = .horizontal
            rowStack.alignment = .fill
            rowStack.spacing = 0
            rowStack.translatesAutoresizingMaskIntoConstraints = false
            wrap.addSubview(rowStack)

            for c in 0..<colCount {
                let lbl = UILabel()
                let raw = c < values.count ? values[c] : ""
                let f = isHeader ? headerFont : cellFont
                let col = isHeader ? PierTheme.textPrimary : PierTheme.textSecondary
                lbl.attributedText = MarkdownRenderer.renderInline(raw, font: f, color: col)
                lbl.numberOfLines = 2
                lbl.translatesAutoresizingMaskIntoConstraints = false

                let cellBox = UIView()
                cellBox.addSubview(lbl)
                NSLayoutConstraint.activate([
                    cellBox.widthAnchor.constraint(equalToConstant: colWidths[c]),
                    lbl.topAnchor.constraint(equalTo: cellBox.topAnchor, constant: 8),
                    lbl.bottomAnchor.constraint(equalTo: cellBox.bottomAnchor, constant: -8),
                    lbl.leadingAnchor.constraint(equalTo: cellBox.leadingAnchor, constant: 10),
                    lbl.trailingAnchor.constraint(equalTo: cellBox.trailingAnchor, constant: -10)
                ])
                rowStack.addArrangedSubview(cellBox)
            }

            if showTopBorder {
                let line = UIView()
                line.backgroundColor = PierTheme.hairlineSeparator
                line.translatesAutoresizingMaskIntoConstraints = false
                wrap.addSubview(line)
                NSLayoutConstraint.activate([
                    line.topAnchor.constraint(equalTo: wrap.topAnchor),
                    line.leadingAnchor.constraint(equalTo: wrap.leadingAnchor),
                    line.trailingAnchor.constraint(equalTo: wrap.trailingAnchor),
                    line.heightAnchor.constraint(equalToConstant: 0.5)
                ])
            }

            NSLayoutConstraint.activate([
                rowStack.topAnchor.constraint(equalTo: wrap.topAnchor),
                rowStack.bottomAnchor.constraint(equalTo: wrap.bottomAnchor),
                rowStack.leadingAnchor.constraint(equalTo: wrap.leadingAnchor),
                rowStack.trailingAnchor.constraint(equalTo: wrap.trailingAnchor)
            ])
            return wrap
        }

        gridStack.addArrangedSubview(makeRow(headers, isHeader: true, showTopBorder: false))
        for r in rows {
            gridStack.addArrangedSubview(makeRow(r, isHeader: false, showTopBorder: true))
        }

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),

            gridStack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            gridStack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            gridStack.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            gridStack.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),

            scrollView.frameLayoutGuide.heightAnchor.constraint(equalTo: scrollView.contentLayoutGuide.heightAnchor)
        ])
    }
}
