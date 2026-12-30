import AppKit
import QuartzCore

// MARK: - 1:1 Port of iOS `UserMessageCell` (Pure Apple iMessage Blue Bubble + Crisp White Text)

private final class MacSelectableBubbleTextView: NSTextView {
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

final class MacUserMessageCellView: NSTableCellView {
    private static var textFont: NSFont {
        MacTypography.font(size: MacTypography.userMessageFontSize, weight: .regular)
    }
    private static var quoteFont: NSFont {
        MacTypography.font(size: max(12.0, MacTypography.secondaryFontSize - 0.5), weight: .regular)
    }

    static func measureSize(
        cacheId: String,
        text: String,
        tableWidth: CGFloat,
        useCenteredColumn: Bool = true
    ) -> (quoteSize: NSSize?, bubbleSize: NSSize, rowHeight: CGFloat) {
        let colW = useCenteredColumn ? MacTheme.chatColumnFrame(in: tableWidth).width : max(180, tableWidth - 28)
        let maxBubbleW = max(160, min(floor(colW * 0.78), 590))
        let split = PierUserQuoteParser.split(text)

        var quoteBox: NSSize? = nil
        var extraQuoteH: CGFloat = 0
        if let q = split.quote, !q.isEmpty {
            let maxQuoteTextW = maxBubbleW - 30
            let qp = NSMutableParagraphStyle()
            qp.lineSpacing = 2.5
            let clippedQ = Self.clipQuotePreview(q)
            let qAttr = NSAttributedString(string: clippedQ, attributes: [
                .font: quoteFont,
                .paragraphStyle: qp
            ])
            let qRect = qAttr.boundingRect(
                with: NSSize(width: maxQuoteTextW, height: 96),
                options: [.usesLineFragmentOrigin, .usesFontLeading]
            )
            let qw = min(maxBubbleW, max(120, ceil(qRect.width) + 32))
            let qh = min(102, max(28, ceil(qRect.height) + 14))
            quoteBox = NSSize(width: qw, height: qh)
            extraQuoteH = qh + 5
        }

        let bodyStr = split.body.isEmpty ? (split.quote != nil ? "（仅引用）" : " ") : split.body
        let maxTextW = maxBubbleW - 28
        let p = NSMutableParagraphStyle()
        p.lineSpacing = 3
        let attr = NSAttributedString(string: bodyStr, attributes: [
            .font: textFont,
            .paragraphStyle: p
        ])
        let rect = attr.boundingRect(
            with: NSSize(width: maxTextW, height: CGFloat.greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        let textW = min(maxTextW, max(24, ceil(rect.width) + 6))
        let textH = max(19, ceil(rect.height) + 2)
        let bubbleW = textW + 28
        let bubbleH = textH + 18
        let rowH = extraQuoteH + bubbleH + 26
        return (quoteBox, NSSize(width: bubbleW, height: bubbleH), rowH)
    }

    private static func clipQuotePreview(_ q: String) -> String {
        let lines = q.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let joined = lines.prefix(3).joined(separator: "\n")
        if joined.count > 220 {
            return String(joined.prefix(220)) + "…"
        }
        return lines.count > 3 ? (joined + "…") : joined
    }

    var useCenteredChatColumn: Bool = true

    private let quoteCard = MacThemedView()
    private let quoteRail = MacThemedView()
    private let quoteLabel = NSTextField.makeLabel("", font: .systemFont(ofSize: 12.5), color: MacTheme.textSecondary, lines: 4)
    private let bubble = MacThemedView()
    private let textView = MacSelectableBubbleTextView()
    private let timeLabel = NSTextField.makeLabel("", font: .monospacedDigitSystemFont(ofSize: 10.5, weight: .regular), color: MacTheme.textTertiary)
    private var currentText = ""
    private var currentCacheId = ""
    private var renderedTypographyRev: Int = -1

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        quoteCard.backgroundFillColor = MacTheme.cardElevatedFill
        quoteCard.borderStrokeColor = MacTheme.hairlineSeparator
        quoteCard.borderWidthValue = 0.5
        quoteCard.cornerRadiusValue = 12
        quoteCard.isHidden = true

        quoteRail.backgroundFillColor = MacTheme.accent
        quoteRail.cornerRadiusValue = 1.5
        quoteCard.addSubview(quoteRail)
        quoteCard.addSubview(quoteLabel)

        bubble.backgroundFillColor = MacTheme.imessageBlue
        bubble.cornerRadiusValue = 18

        textView.drawsBackground = false
        textView.isEditable = false
        textView.isSelectable = true
        textView.isVerticallyResizable = false
        textView.isHorizontallyResizable = false
        textView.textContainerInset = .zero
        textView.textContainer?.lineFragmentPadding = 0
        textView.linkTextAttributes = [
            .foregroundColor: NSColor.white,
            .underlineStyle: NSUnderlineStyle.single.rawValue
        ]

        bubble.addSubview(textView)
        addSubview(quoteCard)
        addSubview(bubble)
        addSubview(timeLabel)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(id: String, text: String, at: String?) {
        currentCacheId = id
        if currentText != text || renderedTypographyRev != MacTypography.revision {
            currentText = text
            renderedTypographyRev = MacTypography.revision
            let split = PierUserQuoteParser.split(text)
            if let q = split.quote, !q.isEmpty {
                quoteLabel.font = Self.quoteFont
                quoteLabel.stringValue = Self.clipQuotePreview(q)
                quoteCard.isHidden = false
            } else {
                quoteLabel.stringValue = ""
                quoteCard.isHidden = true
            }

            let bodyStr = split.body.isEmpty ? (split.quote != nil ? "（仅引用）" : "") : split.body
            let p = NSMutableParagraphStyle()
            p.lineSpacing = 3
            textView.textStorage?.setAttributedString(NSAttributedString(
                string: bodyStr,
                attributes: [
                    .font: Self.textFont,
                    .foregroundColor: NSColor.white,
                    .paragraphStyle: p
                ]
            ))
        }
        timeLabel.stringValue = PierDateFormatter.clockString(from: at)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let col = useCenteredChatColumn
            ? MacTheme.chatColumnFrame(in: bounds.width)
            : (x: CGFloat(14), width: max(180, bounds.width - 28))
        let measured = Self.measureSize(
            cacheId: currentCacheId,
            text: currentText,
            tableWidth: bounds.width,
            useCenteredColumn: useCenteredChatColumn
        )

        var currentY: CGFloat = 6
        if let qSize = measured.quoteSize, !quoteCard.isHidden {
            let qx = max(col.x, col.x + col.width - qSize.width)
            quoteCard.frame = NSRect(x: qx, y: currentY, width: qSize.width, height: qSize.height)
            quoteRail.frame = NSRect(x: 10, y: 7, width: 3, height: max(12, qSize.height - 14))
            quoteLabel.frame = NSRect(x: 19, y: 6, width: max(60, qSize.width - 28), height: max(16, qSize.height - 12))
            currentY += qSize.height + 5
        }

        let bSize = measured.bubbleSize
        let bx = max(col.x, col.x + col.width - bSize.width)
        bubble.frame = NSRect(x: bx, y: currentY, width: bSize.width, height: bSize.height)
        textView.frame = NSRect(x: 14, y: 9, width: bSize.width - 28, height: bSize.height - 18)

        let tw = timeLabel.exactFittingWidth
        timeLabel.frame = NSRect(x: max(col.x, bubble.frame.maxX - tw), y: bubble.frame.maxY + 3, width: tw, height: 14)
    }
}

// MARK: - 1:1 Port of iOS `AssistantMessageCell`

final class MacAssistantMessageCellView: NSTableCellView {
    static func measureHeight(
        cacheId: String,
        markdown: String,
        hasStatus: Bool,
        tableWidth: CGFloat,
        fontSize: CGFloat = MacTypography.bodyFontSize,
        useCenteredColumn: Bool = true
    ) -> CGFloat {
        let contentW = useCenteredColumn
            ? MacTheme.chatColumnFrame(in: tableWidth).width
            : max(120, floor(tableWidth) - 28)
        let mdH = MacMarkdownRenderer.measureMarkdownHeight(
            cacheId: cacheId,
            markdown: markdown,
            width: contentW,
            fontSize: fontSize
        )
        let statusH: CGFloat = hasStatus ? 20 : 0
        return mdH + statusH + 18
    }

    var useCenteredChatColumn: Bool = true
    private let markdownView = MacMarkdownContentView()
    private let statusLabel = NSTextField.makeLabel("", font: .systemFont(ofSize: 11.5, weight: .medium), color: MacTheme.accent)

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(markdownView)
        addSubview(statusLabel)
        statusLabel.isHidden = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(
        markdown: String,
        isStreaming: Bool = false,
        isInterrupted: Bool = false,
        fontSize: CGFloat = MacTypography.bodyFontSize
    ) {
        markdownView.configure(markdown: markdown, fontSize: fontSize)

        if isInterrupted {
            statusLabel.stringValue = "输出已中断，仅保留已收到内容"
            statusLabel.textColor = MacTheme.approvalAmber
            statusLabel.isHidden = false
        } else if isStreaming {
            statusLabel.stringValue = "● 正在接收回复…"
            statusLabel.textColor = MacTheme.accent
            statusLabel.isHidden = false
        } else {
            statusLabel.stringValue = ""
            statusLabel.isHidden = true
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let col = useCenteredChatColumn
            ? MacTheme.chatColumnFrame(in: bounds.width)
            : (x: CGFloat(14), width: max(120, bounds.width - 28))
        let statusH: CGFloat = statusLabel.isHidden ? 0 : 18
        let mdH = max(18, bounds.height - 18 - (statusLabel.isHidden ? 0 : 20))
        markdownView.frame = NSRect(x: col.x, y: 8, width: col.width, height: mdH)
        if !statusLabel.isHidden {
            statusLabel.frame = NSRect(x: col.x, y: markdownView.frame.maxY + 4, width: col.width, height: statusH)
        }
    }
}

// MARK: - 1:1 Port of iOS `CreatingStatusCell` (Pulsing Waiting / Creating Card with Brand Logo & Spinner)

final class MacCreatingStatusCellView: NSTableCellView {
    static let rowHeight: CGFloat = 66

    private let card = MacThemedView()
    private let logoView = NSImageView()
    private let errorIcon = NSImageView()
    private let titleLabel = NSTextField.makeLabel("", font: .systemFont(ofSize: 13.5, weight: .semibold), color: MacTheme.textPrimary)
    private let subtitleLabel = NSTextField.makeLabel("", font: .systemFont(ofSize: 12), color: MacTheme.textSecondary)
    private let spinner = NSProgressIndicator()
    private let retryBtn = NSButton(title: "重试创建", target: nil, action: nil)
    private var onRetry: (() -> Void)?

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        card.cornerRadiusValue = 18
        card.borderWidthValue = 0.5
        titleLabel.wantsLayer = true

        errorIcon.image = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: nil)
        errorIcon.contentTintColor = MacTheme.dangerRed

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false

        retryBtn.bezelStyle = .rounded
        retryBtn.controlSize = .small
        retryBtn.target = self
        retryBtn.action = #selector(didTapRetry)

        [logoView, errorIcon, titleLabel, subtitleLabel, spinner, retryBtn].forEach { card.addSubview($0) }
        addSubview(card)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func prepareForReuse() {
        super.prepareForReuse()
        titleLabel.layer?.removeAnimation(forKey: "pierPulse")
        spinner.stopAnimation(nil)
    }

    func configure(
        isError: Bool,
        title: String,
        subtitle: String?,
        logo: NSImage?,
        onRetry: (() -> Void)?
    ) {
        self.onRetry = onRetry
        titleLabel.stringValue = title
        subtitleLabel.stringValue = subtitle ?? ""
        subtitleLabel.isHidden = (subtitle?.isEmpty != false)
        logoView.image = logo

        if isError {
            card.backgroundFillColor = MacTheme.glassRedTint
            card.borderStrokeColor = MacTheme.dangerRed.withAlphaComponent(0.35)
            logoView.isHidden = true
            errorIcon.isHidden = false
            spinner.stopAnimation(nil)
            titleLabel.textColor = MacTheme.dangerRed
            titleLabel.layer?.removeAnimation(forKey: "pierPulse")
            retryBtn.isHidden = (onRetry == nil)
        } else {
            card.backgroundFillColor = MacTheme.glassBlueTint
            card.borderStrokeColor = MacTheme.accent.withAlphaComponent(0.30)
            logoView.isHidden = false
            errorIcon.isHidden = true
            spinner.startAnimation(nil)
            titleLabel.textColor = MacTheme.textPrimary
            retryBtn.isHidden = true
            if titleLabel.layer?.animation(forKey: "pierPulse") == nil {
                let pulse = CABasicAnimation(keyPath: "opacity")
                pulse.fromValue = 1.0
                pulse.toValue = 0.55
                pulse.duration = 0.95
                pulse.autoreverses = true
                pulse.repeatCount = .infinity
                pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                titleLabel.layer?.add(pulse, forKey: "pierPulse")
            }
        }
        needsLayout = true
    }

    @objc private func didTapRetry() { onRetry?() }

    override func layout() {
        super.layout()
        let col = MacTheme.chatColumnFrame(in: bounds.width)
        let textW = max(titleLabel.exactFittingWidth, subtitleLabel.isHidden ? 0 : subtitleLabel.exactFittingWidth)
        let cardW = min(col.width, 14 + 18 + 10 + textW + 38 + (retryBtn.isHidden ? 0 : 80))
        card.frame = NSRect(x: col.x, y: 6, width: max(210, cardW), height: 54)

        logoView.frame = NSRect(x: 14, y: 18, width: 18, height: 18)
        errorIcon.frame = NSRect(x: 14, y: 18, width: 18, height: 18)
        spinner.frame = NSRect(x: card.bounds.width - 30, y: 19, width: 16, height: 16)

        if !retryBtn.isHidden {
            retryBtn.frame = NSRect(x: card.bounds.width - 84, y: 16, width: 72, height: 22)
        }

        let rightLimit = card.bounds.width - (retryBtn.isHidden ? 38 : 92)
        if subtitleLabel.isHidden {
            titleLabel.frame = NSRect(x: 41, y: 18, width: max(80, rightLimit - 41), height: 18)
        } else {
            titleLabel.frame = NSRect(x: 41, y: 10, width: max(80, rightLimit - 41), height: 18)
            subtitleLabel.frame = NSRect(x: 41, y: 29, width: max(80, rightLimit - 41), height: 15)
        }
    }
}

// MARK: - 1:1 Port of iOS `DiffSummaryCell`

final class MacDiffSummaryCellView: NSTableCellView {
    static let rowHeight: CGFloat = 48

    private let card = MacThemedView()
    private let iconView = NSImageView()
    private let summaryLabel = NSTextField.makeLabel("", font: .systemFont(ofSize: 13, weight: .semibold))
    private let statsLabel = NSTextField.makeLabel("", font: .monospacedSystemFont(ofSize: 12, weight: .semibold))
    private let actionLabel = NSTextField.makeLabel("查看 Diff ›", font: .systemFont(ofSize: 12.5, weight: .semibold), color: MacTheme.accent)
    private let clickButton = NSButton()
    var onOpenDiff: (() -> Void)?

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        card.backgroundFillColor = MacTheme.cardElevatedFill
        card.borderStrokeColor = MacTheme.hairlineSeparator
        card.borderWidthValue = 0.5
        card.cornerRadiusValue = 16

        iconView.image = NSImage(systemSymbolName: "doc.text.magnifyingglass", accessibilityDescription: nil)
        iconView.contentTintColor = MacTheme.accent

        clickButton.title = ""
        clickButton.isBordered = false
        clickButton.isTransparent = true
        clickButton.target = self
        clickButton.action = #selector(didClick)

        [iconView, summaryLabel, statsLabel, actionLabel, clickButton].forEach { card.addSubview($0) }
        addSubview(card)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(changes: [PierFileChange]) {
        if changes.count == 1, let path = changes.first?.path {
            summaryLabel.stringValue = (path as NSString).lastPathComponent
        } else {
            summaryLabel.stringValue = "变更文件 · \(changes.count) 个"
        }

        var added = 0
        var removed = 0
        for ch in changes {
            let s = Self.countDiffLines(ch.diff)
            added += s.added
            removed += s.removed
        }

        let attr = NSMutableAttributedString()
        if added > 0 {
            attr.append(NSAttributedString(string: "+\(added) ", attributes: [
                .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .semibold),
                .foregroundColor: MacTheme.codexGreen
            ]))
        }
        if removed > 0 {
            attr.append(NSAttributedString(string: "-\(removed)", attributes: [
                .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .semibold),
                .foregroundColor: MacTheme.dangerRed
            ]))
        }
        statsLabel.attributedStringValue = attr
        statsLabel.isHidden = (added == 0 && removed == 0)
        needsLayout = true
    }

    static func countDiffLines(_ diff: String?) -> (added: Int, removed: Int) {
        guard let diff, !diff.isEmpty else { return (0, 0) }
        var added = 0
        var removed = 0
        for line in diff.components(separatedBy: "\n") {
            if line.hasPrefix("+") && !line.hasPrefix("+++") { added += 1 }
            else if line.hasPrefix("-") && !line.hasPrefix("---") { removed += 1 }
        }
        return (added, removed)
    }

    @objc private func didClick() { onOpenDiff?() }

    override func layout() {
        super.layout()
        let col = MacTheme.chatColumnFrame(in: bounds.width)
        let w = col.width
        card.frame = NSRect(x: col.x, y: 4, width: w, height: 38)
        iconView.frame = NSRect(x: 13, y: 11, width: 16, height: 16)
        let actionW = actionLabel.exactFittingWidth
        actionLabel.frame = NSRect(x: w - 13 - actionW, y: 10.5, width: actionW, height: 17)

        let statsW: CGFloat = statsLabel.isHidden ? 0 : (ceil(statsLabel.intrinsicContentSize.width) + 12)
        if !statsLabel.isHidden {
            statsLabel.frame = NSRect(x: actionLabel.frame.minX - statsW, y: 10.5, width: statsW - 4, height: 17)
        }
        summaryLabel.frame = NSRect(x: 36, y: 10.5, width: max(60, w - 36 - actionW - statsW - 18), height: 17)
        clickButton.frame = card.bounds
    }
}

// MARK: - 1:1 Port of iOS `ApprovalCardCell`

final class MacApprovalCellView: NSTableCellView {
    static let rowHeight: CGFloat = 114

    private let card = MacThemedView()
    private let titleLabel = NSTextField.makeLabel("", font: .systemFont(ofSize: 13.5, weight: .bold), color: MacTheme.approvalAmber)
    private let descLabel = NSTextField.makeLabel("", font: .systemFont(ofSize: 12.5), color: MacTheme.textPrimary, lines: 2)
    private let declineBtn = NSButton(title: "拒绝", target: nil, action: nil)
    private let alwaysBtn = NSButton(title: "始终允许", target: nil, action: nil)
    private let acceptBtn = NSButton(title: "允许一次", target: nil, action: nil)
    var onDecision: ((String) -> Void)?

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        card.backgroundFillColor = MacTheme.glassAmberTint
        card.borderStrokeColor = MacTheme.approvalAmber.withAlphaComponent(0.35)
        card.borderWidthValue = 0.5
        card.cornerRadiusValue = 18

        [declineBtn, alwaysBtn, acceptBtn].forEach {
            $0.bezelStyle = .rounded
            $0.font = .systemFont(ofSize: 12, weight: .medium)
            $0.target = self
        }
        declineBtn.action = #selector(didDecline)
        alwaysBtn.action = #selector(didAlways)
        acceptBtn.action = #selector(didAccept)
        acceptBtn.keyEquivalent = "\r"

        [titleLabel, descLabel, declineBtn, alwaysBtn, acceptBtn].forEach { card.addSubview($0) }
        addSubview(card)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(approval: PierApproval, isSubmitting: Bool) {
        titleLabel.stringValue = "⚠ 等待审批 · \(approval.displayTitle)"
        descLabel.stringValue = approval.displayDescription
        let choices = approval.choices ?? ["accept", "decline"]
        acceptBtn.isHidden = !choices.contains("accept")
        alwaysBtn.isHidden = !choices.contains("always")
        declineBtn.isHidden = !choices.contains("decline")
        [declineBtn, alwaysBtn, acceptBtn].forEach { $0.isEnabled = !isSubmitting }
        needsLayout = true
    }

    @objc private func didDecline() { onDecision?("decline") }
    @objc private func didAlways() { onDecision?("always") }
    @objc private func didAccept() { onDecision?("accept") }

    override func layout() {
        super.layout()
        let col = MacTheme.chatColumnFrame(in: bounds.width)
        let w = col.width
        card.frame = NSRect(x: col.x, y: 6, width: w, height: 102)
        titleLabel.frame = NSRect(x: 14, y: 12, width: w - 28, height: 18)
        descLabel.frame = NSRect(x: 14, y: 33, width: w - 28, height: 34)
        acceptBtn.frame = NSRect(x: w - 14 - 84, y: 70, width: 84, height: 24)
        alwaysBtn.frame = NSRect(x: acceptBtn.frame.minX - 92, y: 70, width: 86, height: 24)
        declineBtn.frame = NSRect(x: alwaysBtn.frame.minX - 72, y: 70, width: 66, height: 24)
    }
}

// MARK: - 1:1 Port of iOS `QuestionCardCell`

final class MacQuestionCardCellView: NSTableCellView {
    static func measureHeight(presentation: PierMessagePresentation) -> CGFloat {
        let optCount = presentation.questions?.first?.options?.count ?? 0
        return 56 + CGFloat(optCount) * 34 + (presentation.answered == true ? 0 : 28)
    }

    private let card = MacThemedView()
    private let titleLabel = NSTextField.makeLabel("", font: .systemFont(ofSize: 13.5, weight: .semibold))
    private var optionButtons: [NSButton] = []
    private let skipBtn = NSButton(title: "跳过此问题", target: nil, action: nil)
    private var onSelect: ((String, String) -> Void)?
    private var onSkip: (() -> Void)?
    private var currentQId = ""
    private var optionValues: [String] = []

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        card.backgroundFillColor = MacTheme.cardElevatedFill
        card.borderStrokeColor = MacTheme.hairlineSeparator
        card.borderWidthValue = 0.5
        card.cornerRadiusValue = 18

        skipBtn.bezelStyle = .inline
        skipBtn.isBordered = false
        skipBtn.font = .systemFont(ofSize: 12)
        skipBtn.contentTintColor = MacTheme.textSecondary
        skipBtn.target = self
        skipBtn.action = #selector(didTapSkip)

        card.addSubview(titleLabel)
        card.addSubview(skipBtn)
        addSubview(card)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(
        presentation: PierMessagePresentation,
        onSelectOption: @escaping (String, String) -> Void,
        onSkip: @escaping () -> Void
    ) {
        self.onSelect = onSelectOption
        self.onSkip = onSkip
        optionButtons.forEach { $0.removeFromSuperview() }
        optionButtons.removeAll()
        optionValues.removeAll()

        guard let firstQ = presentation.questions?.first else {
            titleLabel.stringValue = presentation.title ?? "Agent 提问"
            skipBtn.isHidden = true
            return
        }

        currentQId = firstQ.id
        titleLabel.stringValue = "❓ \(firstQ.displayPrompt)"
        let answered = (presentation.answered == true)
        skipBtn.isHidden = answered

        for (idx, opt) in (firstQ.options ?? []).enumerated() {
            let btn = NSButton(title: opt.optionTitle, target: self, action: #selector(didTapOption(_:)))
            btn.bezelStyle = .rounded
            btn.alignment = .left
            btn.tag = idx
            btn.isEnabled = !answered
            card.addSubview(btn)
            optionButtons.append(btn)
            optionValues.append(opt.optionValue)
        }
        needsLayout = true
    }

    @objc private func didTapOption(_ sender: NSButton) {
        guard sender.tag >= 0 && sender.tag < optionValues.count else { return }
        onSelect?(currentQId, optionValues[sender.tag])
    }

    @objc private func didTapSkip() { onSkip?() }

    override func layout() {
        super.layout()
        let col = MacTheme.chatColumnFrame(in: bounds.width)
        let w = col.width
        card.frame = NSRect(x: col.x, y: 6, width: w, height: max(50, bounds.height - 12))
        titleLabel.frame = NSRect(x: 14, y: 12, width: w - 28, height: 18)
        var y: CGFloat = 36
        for btn in optionButtons {
            btn.frame = NSRect(x: 14, y: y, width: w - 28, height: 28)
            y += 34
        }
        if !skipBtn.isHidden {
            skipBtn.frame = NSRect(x: 14, y: y + 2, width: 88, height: 20)
        }
    }
}

// MARK: - 1:1 Antigravity App Compact Right-Aligned User Image Thumbnail Strip (No Filenames, Horizontal Row)

private final class MacStripThumbItemView: NSView {
    private var image: NSImage?
    private let hitBtn = NSButton()
    var onTap: (() -> Void)?

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 12
        if #available(macOS 14.0, *) {
            layer?.cornerCurve = .continuous
        }
        layer?.masksToBounds = true
        layer?.borderWidth = 0.75
        layer?.borderColor = MacTheme.hairlineSeparator.cgColor

        hitBtn.frame = bounds
        hitBtn.autoresizingMask = [.width, .height]
        hitBtn.title = ""
        hitBtn.isBordered = false
        hitBtn.isTransparent = true
        hitBtn.toolTip = "点击查看原图"
        hitBtn.target = self
        hitBtn.action = #selector(didClick)
        addSubview(hitBtn)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setImage(_ img: NSImage?) {
        self.image = img
        needsDisplay = true
    }

    @objc private func didClick() { onTap?() }

    override func draw(_ dirtyRect: NSRect) {
        MacTheme.codeBlockFill.setFill()
        dirtyRect.fill()
        guard let img = image, img.size.width > 1, img.size.height > 1 else { return }
        let scale = max(bounds.width / img.size.width, bounds.height / img.size.height)
        let drawW = img.size.width * scale
        let drawH = img.size.height * scale
        let drawRect = NSRect(
            x: (bounds.width - drawW) * 0.5,
            y: (bounds.height - drawH) * 0.5,
            width: drawW,
            height: drawH
        )
        NSGraphicsContext.current?.imageInterpolation = .high
        img.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1.0, respectFlipped: true, hints: nil)
    }
}

final class MacUserImageStripCellView: NSTableCellView {
    static let rowHeight: CGFloat = 80
    private static let thumbSize: CGFloat = 68
    private static let thumbGap: CGFloat = 8

    private let stripScroll = MacNestedScrollView()
    private let stripDoc = MacThemedView()
    private var currentBatchToken = UUID()
    var onTapAttachment: ((PierMessagePresentation) -> Void)?
    var onTapLocalImage: ((NSImage) -> Void)?

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        stripScroll.drawsBackground = false
        stripScroll.hasHorizontalScroller = false
        stripScroll.hasVerticalScroller = false
        stripScroll.allowVerticalScroll = false
        stripScroll.documentView = stripDoc
        addSubview(stripScroll)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(localImages: [NSImage]) {
        currentBatchToken = UUID()
        stripDoc.subviews.forEach { $0.removeFromSuperview() }
        var x: CGFloat = 0
        for (idx, img) in localImages.enumerated() {
            if idx > 0 { x += Self.thumbGap }
            let itemView = MacStripThumbItemView(frame: NSRect(x: x, y: 0, width: Self.thumbSize, height: Self.thumbSize))
            itemView.setImage(img)
            itemView.onTap = { [weak self] in
                self?.onTapLocalImage?(img)
            }
            stripDoc.addSubview(itemView)
            x += Self.thumbSize
        }
        stripDoc.frame = NSRect(x: 0, y: 0, width: x, height: Self.thumbSize)
        needsLayout = true
    }

    func configure(
        sessionId: String,
        attachments: [PierMessagePresentation],
        cache: NSCache<NSString, NSImage>
    ) {
        let token = UUID()
        self.currentBatchToken = token
        stripDoc.subviews.forEach { $0.removeFromSuperview() }

        var x: CGFloat = 0
        for (idx, pres) in attachments.enumerated() {
            if idx > 0 { x += Self.thumbGap }
            let itemView = MacStripThumbItemView(frame: NSRect(x: x, y: 0, width: Self.thumbSize, height: Self.thumbSize))
            itemView.onTap = { [weak self] in
                self?.onTapAttachment?(pres)
            }
            stripDoc.addSubview(itemView)
            x += Self.thumbSize

            if let key = pres.imageKey, !key.isEmpty {
                let ck = "\(sessionId)/\(key)" as NSString
                if let cached = cache.object(forKey: ck) {
                    itemView.setImage(cached)
                } else {
                    Task {
                        if let data = try? await PierAPIClient.shared.fetchImage(sessionId: sessionId, imageKey: key, full: false),
                           let img = NSImage(data: data) {
                            cache.setObject(img, forKey: ck)
                            await MainActor.run { [weak self, weak itemView] in
                                guard let self, self.currentBatchToken == token else { return }
                                itemView?.setImage(img)
                            }
                        }
                    }
                }
            }
        }
        stripDoc.frame = NSRect(x: 0, y: 0, width: x, height: Self.thumbSize)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let col = MacTheme.chatColumnFrame(in: bounds.width)
        let contentW = stripDoc.frame.width
        let visibleW = min(col.width, contentW)
        let startX = col.x + col.width - visibleW
        stripScroll.frame = NSRect(x: startX, y: 6, width: visibleW, height: Self.thumbSize)
    }
}

// MARK: - Assistant Image Attachment Cell (No Filename Clutter)

final class MacAttachmentImageCellView: NSTableCellView {
    static let rowHeight: CGFloat = 192

    private let card = MacThemedView()
    private let photoWrap = MacThemedView()
    private let photoView = NSImageView()
    private let hitBtn = NSButton()
    private var currentKey: String?
    private var isUserMessage: Bool = false
    var onTapImage: (() -> Void)?

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        card.backgroundFillColor = MacTheme.cardElevatedFill
        card.borderStrokeColor = MacTheme.hairlineSeparator
        card.borderWidthValue = 0.5
        card.cornerRadiusValue = 14

        photoWrap.backgroundFillColor = MacTheme.codeBlockFill
        photoWrap.cornerRadiusValue = 10
        photoWrap.layer?.masksToBounds = true

        photoView.imageScaling = .scaleProportionallyUpOrDown
        photoWrap.addSubview(photoView)

        hitBtn.title = ""
        hitBtn.isBordered = false
        hitBtn.isTransparent = true
        hitBtn.toolTip = "点击查看大图"
        hitBtn.target = self
        hitBtn.action = #selector(didClickImage)

        [photoWrap, hitBtn].forEach { card.addSubview($0) }
        addSubview(card)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(
        sessionId: String,
        presentation: PierMessagePresentation,
        isUser: Bool,
        cache: NSCache<NSString, NSImage>
    ) {
        self.isUserMessage = isUser
        guard let key = presentation.imageKey, !key.isEmpty else {
            photoView.image = NSImage(systemSymbolName: "photo", accessibilityDescription: nil)
            needsLayout = true
            return
        }
        currentKey = key
        let ck = "\(sessionId)/\(key)" as NSString
        if let hit = cache.object(forKey: ck) {
            photoView.image = hit
            needsLayout = true
            return
        }
        photoView.image = nil
        needsLayout = true
        Task {
            if let data = try? await PierAPIClient.shared.fetchImage(sessionId: sessionId, imageKey: key, full: false),
               let img = NSImage(data: data) {
                cache.setObject(img, forKey: ck)
                await MainActor.run { [weak self] in
                    guard let self, self.currentKey == key else { return }
                    self.photoView.image = img
                    self.needsLayout = true
                }
            }
        }
    }

    @objc private func didClickImage() { onTapImage?() }

    override func layout() {
        super.layout()
        let col = MacTheme.chatColumnFrame(in: bounds.width)
        let imgH: CGFloat = 166
        let maxCardW = min(col.width * 0.72, 360)
        let minCardW: CGFloat = 140

        let naturalImgW: CGFloat = {
            guard let img = photoView.image, img.size.height > 1 else { return 240 }
            let ratio = img.size.width / img.size.height
            return ceil(imgH * ratio)
        }()
        let cardW = min(maxCardW, max(minCardW, naturalImgW + 12))
        let cardX = isUserMessage ? (col.x + col.width - cardW) : col.x

        card.frame = NSRect(x: cardX, y: 6, width: cardW, height: 178)
        photoWrap.frame = NSRect(x: 6, y: 6, width: cardW - 12, height: imgH)
        photoView.frame = photoWrap.bounds
        hitBtn.frame = card.bounds
    }
}

// MARK: - IME-Safe Multi-Line macOS Composer Input

final class MacSubmitTextView: NSTextView {
    var onSubmit: (() -> Void)?
    var onTextChanged: (() -> Void)?
    var onPasteImage: ((NSImage, Data) -> Void)?
    var placeholderString: String = "发消息…" {
        didSet { needsDisplay = true }
    }

    private static let supportedImageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "webp", "heic", "heif", "gif", "tiff", "tif", "bmp"
    ]

    convenience init() {
        self.init(frame: NSRect(x: 0, y: 0, width: 360, height: 40))
        minSize = NSSize(width: 100, height: 36)
        maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        isVerticallyResizable = true
        isHorizontallyResizable = false
        autoresizingMask = [.width]
        textContainer?.containerSize = NSSize(width: 360, height: CGFloat.greatestFiniteMagnitude)
        textContainer?.widthTracksTextView = true
        registerForDraggedTypes([.png, .tiff, .fileURL])
    }

    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] {
        var base = super.readablePasteboardTypes
        if onPasteImage != nil {
            for extra: NSPasteboard.PasteboardType in [.png, .tiff, .fileURL] where !base.contains(extra) {
                base.append(extra)
            }
        }
        return base
    }

    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(NSText.paste(_:)),
           isEditable,
           onPasteImage != nil,
           Self.pasteboardContainsImage(.general) {
            return true
        }
        return super.validateUserInterfaceItem(item)
    }

    override func paste(_ sender: Any?) {
        if onPasteImage != nil {
            let extracted = Self.extractImages(from: .general)
            if !extracted.isEmpty {
                for (img, jpeg) in extracted.prefix(4) {
                    onPasteImage?(img, jpeg)
                }
                return
            }
        }
        super.pasteAsPlainText(sender)
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        if onPasteImage != nil && Self.pasteboardContainsImage(sender.draggingPasteboard) {
            return .copy
        }
        return super.draggingEntered(sender)
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        if onPasteImage != nil {
            let extracted = Self.extractImages(from: sender.draggingPasteboard)
            if !extracted.isEmpty {
                for (img, jpeg) in extracted.prefix(4) {
                    onPasteImage?(img, jpeg)
                }
                return true
            }
        }
        return super.performDragOperation(sender)
    }

    static func pasteboardContainsImage(_ pb: NSPasteboard) -> Bool {
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           urls.contains(where: { supportedImageExtensions.contains($0.pathExtension.lowercased()) }) {
            return true
        }
        let plain = (pb.string(forType: .string) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if plain.isEmpty {
            if pb.data(forType: .png) != nil || pb.data(forType: .tiff) != nil {
                return true
            }
            if pb.canReadObject(forClasses: [NSImage.self], options: nil) {
                return true
            }
        }
        return false
    }

    static func extractImages(from pb: NSPasteboard) -> [(NSImage, Data)] {
        var results: [(NSImage, Data)] = []

        // 1. Copied or dragged local image files (Finder Cmd+C / Drag)
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] {
            let imgURLs = urls.filter { supportedImageExtensions.contains($0.pathExtension.lowercased()) }
            for url in imgURLs {
                if let data = try? Data(contentsOf: url),
                   let pair = makeJPEGPair(fromRawData: data, fallbackImage: NSImage(data: data)) {
                    results.append(pair)
                }
            }
            if !results.isEmpty { return results }
        }

        // 2. Raw screenshot / copied bitmap on pasteboard (macOS screenshot, CleanShot, browser "Copy Image")
        let plain = (pb.string(forType: .string) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if plain.isEmpty {
            if let png = pb.data(forType: .png),
               let pair = makeJPEGPair(fromRawData: png, fallbackImage: NSImage(data: png)) {
                return [pair]
            }
            if let tiff = pb.data(forType: .tiff),
               let pair = makeJPEGPair(fromRawData: tiff, fallbackImage: NSImage(data: tiff)) {
                return [pair]
            }
            if let imgs = pb.readObjects(forClasses: [NSImage.self], options: nil) as? [NSImage] {
                for img in imgs {
                    if let pair = makeJPEGPair(fromRawData: nil, fallbackImage: img) {
                        results.append(pair)
                    }
                }
            }
        }
        return results
    }

    private static func makeJPEGPair(fromRawData raw: Data?, fallbackImage: NSImage?) -> (NSImage, Data)? {
        if let raw,
           let rep = NSBitmapImageRep(data: raw),
           let jpeg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.82]) {
            let img = fallbackImage ?? {
                let i = NSImage(size: NSSize(width: rep.pixelsWide, height: rep.pixelsHigh))
                i.addRepresentation(rep)
                return i
            }()
            return (img, jpeg)
        }
        if let img = fallbackImage,
           let tiff = img.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff),
           let jpeg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.82]) {
            return (img, jpeg)
        }
        return nil
    }

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        // Direct Cmd+V safeguard in case menu validation wasn't invoked first
        if flags == .command && event.charactersIgnoringModifiers?.lowercased() == "v" {
            paste(nil)
            return
        }
        let isReturn = (event.keyCode == 36 || event.keyCode == 76)
        if isReturn && !hasMarkedText() {
            if flags.contains(.shift) || flags.contains(.option) {
                super.insertNewline(nil)
                return
            }
            onSubmit?()
            return
        }
        super.keyDown(with: event)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if string.isEmpty && !hasMarkedText() {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font ?? MacTypography.font(size: MacTypography.bodyFontSize),
                .foregroundColor: MacTheme.textTertiary
            ]
            let inset = textContainerInset
            let pad = textContainer?.lineFragmentPadding ?? 0
            (placeholderString as NSString).draw(
                at: NSPoint(x: inset.width + pad, y: inset.height),
                withAttributes: attrs
            )
        }
    }

    override func didChangeText() {
        super.didChangeText()
        needsDisplay = true
        onTextChanged?()
    }
}
