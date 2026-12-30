import UIKit

// MARK: - User Message Cell (Pure Apple iMessage Style Bubble + Right-Aligned Quote Card)

final class UserMessageCell: UITableViewCell {
    static let reuseId = "UserMessageCell"

    private let outerStack = UIStackView()
    private let quoteCard = UIView()
    private let quoteRail = UIView()
    private let quoteLabel = UILabel()
    private let bubble = UIView()
    private let textView = UITextView()
    private let timeLabel = UILabel()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        setupUI()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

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

    private func setupUI() {
        backgroundColor = .clear
        contentView.backgroundColor = .clear
        selectionStyle = .none

        outerStack.axis = .vertical
        outerStack.alignment = .trailing
        outerStack.spacing = 4
        outerStack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(outerStack)

        quoteCard.backgroundColor = PierTheme.cardElevatedFill
        quoteCard.layer.cornerRadius = 12
        quoteCard.layer.cornerCurve = .continuous
        quoteCard.layer.borderWidth = 0.5
        quoteCard.layer.borderColor = PierTheme.hairlineSeparator.cgColor
        quoteCard.isHidden = true
        quoteCard.translatesAutoresizingMaskIntoConstraints = false

        quoteRail.backgroundColor = PierTheme.accent
        quoteRail.layer.cornerRadius = 1.5
        quoteRail.translatesAutoresizingMaskIntoConstraints = false
        quoteCard.addSubview(quoteRail)

        quoteLabel.font = .systemFont(ofSize: 13)
        quoteLabel.textColor = PierTheme.textSecondary
        quoteLabel.numberOfLines = 4
        quoteLabel.lineBreakMode = .byTruncatingTail
        quoteLabel.translatesAutoresizingMaskIntoConstraints = false
        quoteCard.addSubview(quoteLabel)

        bubble.backgroundColor = PierTheme.imessageBlue
        bubble.layer.cornerRadius = 18
        bubble.layer.cornerCurve = .continuous
        bubble.translatesAutoresizingMaskIntoConstraints = false

        textView.backgroundColor = .clear
        textView.isEditable = false
        textView.isSelectable = true
        textView.isScrollEnabled = false
        textView.textContainerInset = .zero
        textView.textContainer.lineFragmentPadding = 0
        textView.delegate = PierSelectionMenuDelegate.shared
        textView.dataDetectorTypes = [.link]
        textView.linkTextAttributes = [
            .foregroundColor: UIColor.white,
            .underlineStyle: NSUnderlineStyle.single.rawValue
        ]
        textView.translatesAutoresizingMaskIntoConstraints = false
        bubble.addSubview(textView)

        timeLabel.font = .systemFont(ofSize: 10.5)
        timeLabel.textColor = PierTheme.textTertiary
        timeLabel.textAlignment = .right
        timeLabel.translatesAutoresizingMaskIntoConstraints = false

        outerStack.addArrangedSubview(quoteCard)
        outerStack.addArrangedSubview(bubble)
        outerStack.addArrangedSubview(timeLabel)

        NSLayoutConstraint.activate([
            outerStack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 6),
            outerStack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -4),
            outerStack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -14),
            outerStack.leadingAnchor.constraint(greaterThanOrEqualTo: contentView.leadingAnchor, constant: 54),

            quoteRail.leadingAnchor.constraint(equalTo: quoteCard.leadingAnchor, constant: 10),
            quoteRail.topAnchor.constraint(equalTo: quoteCard.topAnchor, constant: 8),
            quoteRail.bottomAnchor.constraint(equalTo: quoteCard.bottomAnchor, constant: -8),
            quoteRail.widthAnchor.constraint(equalToConstant: 3),

            quoteLabel.leadingAnchor.constraint(equalTo: quoteRail.trailingAnchor, constant: 8),
            quoteLabel.trailingAnchor.constraint(equalTo: quoteCard.trailingAnchor, constant: -11),
            quoteLabel.topAnchor.constraint(equalTo: quoteCard.topAnchor, constant: 7),
            quoteLabel.bottomAnchor.constraint(equalTo: quoteCard.bottomAnchor, constant: -7),

            textView.topAnchor.constraint(equalTo: bubble.topAnchor, constant: 9),
            textView.bottomAnchor.constraint(equalTo: bubble.bottomAnchor, constant: -9),
            textView.leadingAnchor.constraint(equalTo: bubble.leadingAnchor, constant: 14),
            textView.trailingAnchor.constraint(equalTo: bubble.trailingAnchor, constant: -14)
        ])
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) {
            quoteCard.layer.borderColor = PierTheme.hairlineSeparator.cgColor
        }
    }

    func configure(message: PierMessage) {
        let split = PierUserQuoteParser.split(message.safeText)
        if let q = split.quote, !q.isEmpty {
            let qp = NSMutableParagraphStyle()
            qp.lineSpacing = 2.5
            quoteLabel.attributedText = NSAttributedString(
                string: Self.clipQuotePreview(q),
                attributes: [
                    .font: UIFont.systemFont(ofSize: 13, weight: .regular),
                    .foregroundColor: PierTheme.textSecondary,
                    .paragraphStyle: qp
                ]
            )
            quoteCard.isHidden = false
        } else {
            quoteLabel.attributedText = nil
            quoteCard.isHidden = true
        }

        let bodyStr = split.body.isEmpty ? (split.quote != nil ? "（仅引用）" : " ") : split.body
        let p = NSMutableParagraphStyle()
        p.lineSpacing = 3
        textView.attributedText = NSAttributedString(
            string: bodyStr,
            attributes: [
                .font: UIFont.systemFont(ofSize: 15.5, weight: .regular),
                .foregroundColor: UIColor.white,
                .paragraphStyle: p
            ]
        )
        timeLabel.text = PierDateFormatter.clockString(from: message.at)
    }
}

// MARK: - Assistant Message Cell (Native Block Markdown: Crisp Prose + Scrollable Code Blocks & Tables)

final class AssistantMessageCell: UITableViewCell {
    static let reuseId = "AssistantMessageCell"

    private let blocksStack = UIStackView()
    private let statusLabel = UILabel()
    private var lastRenderedText: String?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        setupUI()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func setupUI() {
        backgroundColor = .clear
        contentView.backgroundColor = .clear
        selectionStyle = .none

        blocksStack.axis = .vertical
        blocksStack.spacing = 8
        blocksStack.alignment = .fill

        statusLabel.font = .systemFont(ofSize: 11.5, weight: .medium)
        statusLabel.textColor = PierTheme.accent
        statusLabel.translatesAutoresizingMaskIntoConstraints = false

        let stack = UIStackView(arrangedSubviews: [blocksStack, statusLabel])
        stack.axis = .vertical
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 6),
            stack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -8),
            stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16)
        ])
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        lastRenderedText = nil
    }

    func configure(message: PierMessage, isStreaming: Bool) {
        let raw = message.safeText
        if lastRenderedText != raw {
            lastRenderedText = raw
            blocksStack.arrangedSubviews.forEach {
                blocksStack.removeArrangedSubview($0)
                $0.removeFromSuperview()
            }

            let blocks = MarkdownRenderer.parseBlocks(raw)
            for block in blocks {
                switch block {
                case .prose(let md):
                    let tv = PierMarkdownTextView()
                    tv.attributedText = MarkdownRenderer.renderProse(md, baseColor: PierTheme.textPrimary)
                    blocksStack.addArrangedSubview(tv)
                case .codeBlock(let lang, let code):
                    blocksStack.addArrangedSubview(PierCodeBlockView(language: lang, code: code))
                case .table(let headers, let rows):
                    blocksStack.addArrangedSubview(PierMarkdownTableView(headers: headers, rows: rows))
                case .blockquote(let quote):
                    blocksStack.addArrangedSubview(PierBlockquoteView(text: quote))
                }
            }
        }

        if message.streamInterrupted == true {
            statusLabel.text = "输出已中断，仅保留已收到内容"
            statusLabel.textColor = PierTheme.approvalAmber
            statusLabel.isHidden = false
        } else if isStreaming || message.provisional == true {
            statusLabel.text = "● 正在接收回复…"
            statusLabel.textColor = PierTheme.accent
            statusLabel.isHidden = false
        } else {
            statusLabel.isHidden = true
        }
    }
}

// MARK: - Inline Work Group Row (Antigravity-style minimal monochrome inline activity row, no glass pill)

final class WorkGroupCell: UITableViewCell {
    static let reuseId = "WorkGroupCell"

    private let row = UIStackView()
    private let iconView = UIImageView()
    private let runningDotsView = RunningFourDotsView()
    private let summaryLabel = UILabel()
    private let moreLabel = UILabel()
    private let durationLabel = UILabel()
    private let chevron = UIImageView()
    private var currentTiming: PierWorkGroupTiming?
    private var isGroupRunning = false
    private var liveTimer: Timer?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        contentView.backgroundColor = .clear
        selectionStyle = .none

        iconView.contentMode = .scaleAspectFit
        iconView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 12.5, weight: .regular)
        iconView.tintColor = PierTheme.textTertiary
        iconView.setContentHuggingPriority(.required, for: .horizontal)
        iconView.setContentCompressionResistancePriority(.required, for: .horizontal)

        summaryLabel.font = .systemFont(ofSize: 13.5, weight: .regular)
        summaryLabel.textColor = PierTheme.textSecondary
        summaryLabel.numberOfLines = 1
        summaryLabel.lineBreakMode = .byTruncatingTail
        summaryLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        moreLabel.font = .systemFont(ofSize: 13.5, weight: .regular)
        moreLabel.textColor = PierTheme.textTertiary
        moreLabel.numberOfLines = 1
        moreLabel.setContentHuggingPriority(.required, for: .horizontal)
        moreLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        durationLabel.font = .monospacedDigitSystemFont(ofSize: 13.0, weight: .regular)
        durationLabel.textColor = PierTheme.textTertiary
        durationLabel.numberOfLines = 1
        durationLabel.setContentHuggingPriority(.required, for: .horizontal)
        durationLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        chevron.image = UIImage(systemName: "chevron.right")
        chevron.tintColor = PierTheme.textTertiary
        chevron.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 10.5, weight: .medium)
        chevron.setContentHuggingPriority(.required, for: .horizontal)
        chevron.setContentCompressionResistancePriority(.required, for: .horizontal)

        runningDotsView.translatesAutoresizingMaskIntoConstraints = false
        runningDotsView.isHidden = true

        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 7
        row.addArrangedSubview(runningDotsView)
        row.addArrangedSubview(iconView)
        row.addArrangedSubview(summaryLabel)
        row.addArrangedSubview(moreLabel)
        row.addArrangedSubview(durationLabel)
        row.addArrangedSubview(chevron)
        row.setCustomSpacing(5, after: summaryLabel)
        row.setCustomSpacing(5, after: moreLabel)
        row.setCustomSpacing(6, after: durationLabel)
        row.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(row)

        NSLayoutConstraint.activate([
            runningDotsView.widthAnchor.constraint(equalToConstant: 14),
            runningDotsView.heightAnchor.constraint(equalToConstant: 14),
            row.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 6),
            row.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -6),
            row.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            row.trailingAnchor.constraint(lessThanOrEqualTo: contentView.trailingAnchor, constant: -16)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit {
        liveTimer?.invalidate()
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        liveTimer?.invalidate()
        liveTimer = nil
        row.layer.removeAnimation(forKey: "pierWorkPulse")
        row.alpha = 1
    }

    override func setHighlighted(_ highlighted: Bool, animated: Bool) {
        super.setHighlighted(highlighted, animated: animated)
        let target: CGFloat = highlighted ? 0.45 : 1.0
        if animated {
            UIView.animate(withDuration: 0.14) { self.row.alpha = target }
        } else {
            row.alpha = target
        }
    }

    func configure(steps: [PierMessage], isRunning: Bool, isExpanded: Bool, timing: PierWorkGroupTiming? = nil) {
        self.currentTiming = timing
        self.isGroupRunning = isRunning
        let toolSteps = steps.filter { $0.presentation?.kind == "tool" }
        let planSteps = steps.filter { $0.presentation?.kind == "plan" }
        let reasoningSteps = steps.filter { $0.presentation?.kind == "reasoning" }

        let activeTool = isRunning
            ? (toolSteps.last(where: { $0.presentation?.status == "running" }) ?? toolSteps.last)
            : toolSteps.last
        let summaryText: String
        let symbolName: String

        if let tool = activeTool {
            let desc = Self.describeTool(tool, isRunning: isRunning)
            summaryText = desc.text
            symbolName = isRunning ? "circle.grid.2x2" : (steps.count > 1 ? "square.stack.3d.up" : desc.symbol)
        } else if let plan = planSteps.last, let item = Self.describePlan(plan) {
            summaryText = item
            symbolName = isRunning ? "circle.grid.2x2" : (steps.count > 1 ? "square.stack.3d.up" : "checklist")
        } else if let reasoning = reasoningSteps.last {
            summaryText = Self.describeReasoning(reasoning, isRunning: isRunning)
            symbolName = isRunning ? "circle.grid.2x2" : (steps.count > 1 ? "square.stack.3d.up" : "sparkles")
        } else {
            summaryText = isRunning ? "思考中…" : "已思考"
            symbolName = isRunning ? "circle.grid.2x2" : "square.stack.3d.up"
        }

        let useAnimatedFourDots = isRunning && symbolName == "circle.grid.2x2"
        runningDotsView.configure(isRunning: useAnimatedFourDots, needsAttention: false)
        iconView.isHidden = useAnimatedFourDots
        iconView.image = UIImage(systemName: symbolName)
        iconView.tintColor = isRunning ? PierTheme.textSecondary : PierTheme.textTertiary
        summaryLabel.text = summaryText
        summaryLabel.textColor = isRunning ? PierTheme.textPrimary.withAlphaComponent(0.85) : PierTheme.textSecondary

        let extraCount = steps.count - 1
        if extraCount > 0 {
            moreLabel.text = "等 \(steps.count) 步"
            moreLabel.isHidden = false
        } else {
            moreLabel.text = nil
            moreLabel.isHidden = true
        }

        let updateDurationText = { [weak self] in
            guard let self else { return }
            if let dur = self.currentTiming?.formattedText(isRunning: self.isGroupRunning), !dur.isEmpty {
                self.durationLabel.text = (!self.moreLabel.isHidden) ? "· \(dur)" : dur
                self.durationLabel.isHidden = false
            } else {
                self.durationLabel.text = nil
                self.durationLabel.isHidden = true
            }
        }
        updateDurationText()

        liveTimer?.invalidate()
        liveTimer = nil
        if isRunning {
            if timing?.startDate != nil {
                let timer = Timer(timeInterval: 1.0, repeats: true) { _ in updateDurationText() }
                RunLoop.main.add(timer, forMode: .common)
                liveTimer = timer
            }
            if useAnimatedFourDots {
                row.layer.removeAnimation(forKey: "pierWorkPulse")
                row.alpha = 1
            } else if row.layer.animation(forKey: "pierWorkPulse") == nil {
                let pulse = CABasicAnimation(keyPath: "opacity")
                pulse.fromValue = 1.0
                pulse.toValue = 0.48
                pulse.duration = 0.95
                pulse.autoreverses = true
                pulse.repeatCount = .infinity
                pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                row.layer.add(pulse, forKey: "pierWorkPulse")
            }
        } else {
            row.layer.removeAnimation(forKey: "pierWorkPulse")
            row.alpha = 1
        }

        setExpanded(isExpanded, animated: false)
    }

    func setExpanded(_ expanded: Bool, animated: Bool) {
        let target: CGAffineTransform = expanded ? CGAffineTransform(rotationAngle: .pi / 2) : .identity
        if animated {
            UIView.animate(withDuration: 0.25, delay: 0, usingSpringWithDamping: 0.84, initialSpringVelocity: 0.4) {
                self.chevron.transform = target
            }
        } else {
            chevron.transform = target
        }
    }

    // MARK: - Concise Step Summary Extractors

    private static func singleLine(_ raw: String) -> String {
        let first = raw
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty }) ?? ""
        return first.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
    }

    private static func shortFileName(_ path: String) -> String {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        return (trimmed as NSString).lastPathComponent
    }

    private static func extractInputHint(_ input: AnyJSON?) -> String? {
        guard case .object(let dict) = input else { return nil }
        let keys = ["command", "cmd", "CommandLine", "file_path", "path", "Path", "TargetFile", "pattern", "query", "Query", "url", "toolSummary"]
        for k in keys {
            if case .string(let val) = dict[k] {
                let cleaned = singleLine(val)
                if !cleaned.isEmpty {
                    if k.lowercased().contains("path") || k == "TargetFile" {
                        return shortFileName(cleaned)
                    }
                    return cleaned
                }
            }
        }
        return nil
    }

    private static func describeTool(_ msg: PierMessage, isRunning: Bool) -> (text: String, symbol: String) {
        let pres = msg.presentation
        let rawName = (pres?.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = rawName.lowercased()

        if let cmd = pres?.command?.text, !singleLine(cmd).isEmpty {
            let line = singleLine(cmd)
            return (isRunning ? "运行 \(line)…" : "运行 \(line)", "terminal")
        }

        if let readPath = pres?.readPath, !readPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let fname = shortFileName(readPath)
            return (isRunning ? "查看 \(fname)…" : "查看 \(fname)", "doc.text")
        }

        if let changes = pres?.changes, !changes.isEmpty {
            if changes.count == 1, let p = changes.first?.path, !p.isEmpty {
                let fname = shortFileName(p)
                return (isRunning ? "修改 \(fname)…" : "修改 \(fname)", "pencil")
            }
            return (isRunning ? "修改 \(changes.count) 个文件…" : "修改 \(changes.count) 个文件", "pencil")
        }

        if let title = pres?.title, !singleLine(title).isEmpty {
            let t = singleLine(title)
            return (isRunning ? "\(t)…" : t, "terminal")
        }

        let hint = extractInputHint(pres?.input)
        let symbol: String
        let verb: String
        if lower.contains("bash") || lower.contains("exec") || lower.contains("shell") || lower.contains("command") || lower.contains("terminal") {
            symbol = "terminal"; verb = "运行"
        } else if lower.contains("read") || lower.contains("view") || lower.contains("cat") {
            symbol = "doc.text"; verb = "查看"
        } else if lower.contains("edit") || lower.contains("write") || lower.contains("patch") || lower.contains("replace") {
            symbol = "pencil"; verb = "编辑"
        } else if lower.contains("grep") || lower.contains("search") || lower.contains("find") || lower.contains("glob") {
            symbol = "magnifyingglass"; verb = "搜索"
        } else if lower.contains("web") || lower.contains("fetch") || lower.contains("browse") {
            symbol = "globe"; verb = "检索"
        } else {
            symbol = "wrench"; verb = rawName.isEmpty ? "执行工具" : rawName
        }

        if let h = hint, !h.isEmpty {
            let combined = (symbol == "wrench") ? "\(verb) · \(h)" : "\(verb) \(h)"
            return (isRunning ? "\(combined)…" : combined, symbol)
        }
        return (isRunning ? "\(verb)…" : verb, symbol)
    }

    private static func describePlan(_ msg: PierMessage) -> String? {
        if let steps = msg.presentation?.steps, !steps.isEmpty {
            if let active = steps.first(where: { $0.normalizedStatus == "in_progress" }) {
                return singleLine(active.text)
            }
            if let last = steps.last, !singleLine(last.text).isEmpty {
                return singleLine(last.text)
            }
        }
        let fallback = singleLine(msg.safeText)
        return fallback.isEmpty ? nil : fallback
    }

    private static func describeReasoning(_ msg: PierMessage, isRunning: Bool) -> String {
        var line = singleLine(msg.safeText)
        // Strip leading markdown decoration like **Title**, ## Heading, - Bullet, > Quote
        while line.hasPrefix("#") || line.hasPrefix("*") || line.hasPrefix("-") || line.hasPrefix(">") || line.hasPrefix(" ") {
            line.removeFirst()
        }
        line = line.replacingOccurrences(of: "**", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !line.isEmpty {
            return line
        }
        if let ms = msg.presentation?.durationMs, ms >= 1000 {
            return "已思考 \(Int((ms / 1000.0).rounded()))s"
        }
        return isRunning ? "思考中…" : "已思考"
    }
}

// MARK: - File-First Diff Summary Capsule

final class DiffSummaryCell: UITableViewCell {
    static let reuseId = "DiffSummaryCell"

    private let card = GlassCardView(style: .standard, cornerRadius: 16, interactive: true)
    private let iconView = UIImageView()
    private let summaryLabel = UILabel()
    private let statsLabel = UILabel()
    private let actionLabel = UILabel()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        contentView.backgroundColor = .clear
        selectionStyle = .none

        card.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(card)

        iconView.image = UIImage(systemName: "doc.text.magnifyingglass")
        iconView.tintColor = PierTheme.accent
        iconView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
        iconView.setContentHuggingPriority(.required, for: .horizontal)

        summaryLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        summaryLabel.textColor = PierTheme.textPrimary
        summaryLabel.lineBreakMode = .byTruncatingMiddle

        statsLabel.font = .monospacedSystemFont(ofSize: 12, weight: .semibold)
        statsLabel.setContentHuggingPriority(.required, for: .horizontal)

        actionLabel.text = "查看 Diff ›"
        actionLabel.font = .systemFont(ofSize: 12.5, weight: .semibold)
        actionLabel.textColor = PierTheme.accent
        actionLabel.setContentHuggingPriority(.required, for: .horizontal)

        let row = UIStackView(arrangedSubviews: [iconView, summaryLabel, statsLabel, UIView(), actionLabel])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 8
        row.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(row)

        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 4),
            card.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -6),
            card.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            card.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),

            row.topAnchor.constraint(equalTo: card.glassContentView.topAnchor, constant: 11),
            row.bottomAnchor.constraint(equalTo: card.glassContentView.bottomAnchor, constant: -11),
            row.leadingAnchor.constraint(equalTo: card.glassContentView.leadingAnchor, constant: 13),
            row.trailingAnchor.constraint(equalTo: card.glassContentView.trailingAnchor, constant: -13)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(changes: [PierFileChange]) {
        if changes.count == 1, let path = changes.first?.path {
            summaryLabel.text = (path as NSString).lastPathComponent
        } else {
            summaryLabel.text = "变更文件 · \(changes.count) 个"
        }

        var added = 0, removed = 0
        for ch in changes {
            let s = DiffViewerViewController.countDiffLines(ch.diff)
            added += s.added
            removed += s.removed
        }
        let attr = NSMutableAttributedString()
        if added > 0 {
            attr.append(NSAttributedString(string: "+\(added) ", attributes: [.foregroundColor: PierTheme.codexGreen]))
        }
        if removed > 0 {
            attr.append(NSAttributedString(string: "-\(removed)", attributes: [.foregroundColor: PierTheme.dangerRed]))
        }
        statsLabel.attributedText = attr
        statsLabel.isHidden = (added == 0 && removed == 0)
    }
}

// MARK: - Expanded Tool / Reasoning / Plan / Notice Detail Cell

final class ToolCallCell: UITableViewCell {
    static let reuseId = "ToolCallCell"

    private let card = GlassCardView(style: .standard, cornerRadius: 14, interactive: true)
    private let iconView = UIImageView()
    private let titleLabel = UILabel()
    private let badgeLabel = UILabel()
    private let chevronView = UIImageView()
    private let detailView = UITextView()

    private var leadingConstraint: NSLayoutConstraint!
    private var topPadConstraint: NSLayoutConstraint!
    private var bottomPadConstraint: NSLayoutConstraint!

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        setupUI()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func setupUI() {
        backgroundColor = .clear
        contentView.backgroundColor = .clear
        selectionStyle = .none

        card.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(card)

        iconView.tintColor = PierTheme.textSecondary
        iconView.contentMode = .scaleAspectFit
        iconView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 13, weight: .medium)
        iconView.setContentHuggingPriority(.required, for: .horizontal)
        iconView.setContentCompressionResistancePriority(.required, for: .horizontal)

        titleLabel.font = .monospacedSystemFont(ofSize: 12.5, weight: .medium)
        titleLabel.textColor = PierTheme.textPrimary
        titleLabel.numberOfLines = 1
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        badgeLabel.font = .systemFont(ofSize: 11.5, weight: .semibold)
        badgeLabel.setContentHuggingPriority(.required, for: .horizontal)
        badgeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        chevronView.image = UIImage(systemName: "chevron.right")
        chevronView.tintColor = PierTheme.textTertiary
        chevronView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        chevronView.setContentHuggingPriority(.required, for: .horizontal)

        let headRow = UIStackView(arrangedSubviews: [iconView, titleLabel, badgeLabel, chevronView])
        headRow.axis = .horizontal
        headRow.alignment = .center
        headRow.spacing = 7

        detailView.backgroundColor = PierTheme.codeBlockFill
        detailView.layer.cornerRadius = 10
        detailView.layer.cornerCurve = .continuous
        detailView.isEditable = false
        detailView.isScrollEnabled = false
        detailView.font = .monospacedSystemFont(ofSize: 11.5, weight: .regular)
        detailView.textColor = PierTheme.textPrimary
        detailView.textContainerInset = UIEdgeInsets(top: 8, left: 10, bottom: 8, right: 10)

        let stack = UIStackView(arrangedSubviews: [headRow, detailView])
        stack.axis = .vertical
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)

        leadingConstraint = card.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16)
        topPadConstraint = stack.topAnchor.constraint(equalTo: card.glassContentView.topAnchor, constant: 10)
        bottomPadConstraint = stack.bottomAnchor.constraint(equalTo: card.glassContentView.bottomAnchor, constant: -10)

        NSLayoutConstraint.activate([
            leadingConstraint,
            card.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 3),
            card.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -3),
            card.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),

            topPadConstraint,
            bottomPadConstraint,
            stack.leadingAnchor.constraint(equalTo: card.glassContentView.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: card.glassContentView.trailingAnchor, constant: -12)
        ])
    }

    func configure(message: PierMessage, expanded: Bool, indented: Bool, loadedBody: PierToolBodyResponse?, isLoadingBody: Bool) {
        leadingConstraint.constant = indented ? 28 : 16
        let pres = message.presentation
        let kind = pres?.kind ?? "tool"
        let isFailedNotice = (kind == "notice") && (pres?.status == "failed" || pres?.status == "error")
        let isCompactNotice = (kind == "notice") && !isFailedNotice

        card.setStyle(isFailedNotice ? .danger : (isCompactNotice ? .clear : .standard))
        card.setCornerRadius(isCompactNotice ? 12 : 14)
        topPadConstraint.constant = isCompactNotice ? 7 : 10
        bottomPadConstraint.constant = isCompactNotice ? -7 : -10
        titleLabel.textColor = isCompactNotice ? PierTheme.textSecondary : PierTheme.textPrimary

        switch kind {
        case "reasoning":
            iconView.image = UIImage(systemName: "brain")
            iconView.tintColor = PierTheme.accent
            titleLabel.text = "思考"
            badgeLabel.text = ""
            detailView.text = message.safeText
        case "plan":
            iconView.image = UIImage(systemName: "checklist")
            iconView.tintColor = PierTheme.accent
            titleLabel.text = message.safeText.isEmpty ? "执行计划" : message.safeText
            let steps = pres?.steps ?? []
            let doneCount = steps.filter { $0.status == "completed" }.count
            badgeLabel.text = steps.isEmpty ? "" : "\(doneCount)/\(steps.count)"
            badgeLabel.textColor = PierTheme.accent
            let lines = steps.map { step -> String in
                let mark = step.status == "completed" ? "✓" : (step.status == "in_progress" ? "●" : "○")
                return "\(mark) \(step.text)"
            }
            detailView.text = lines.joined(separator: "\n")
        case "notice":
            iconView.image = UIImage(systemName: isFailedNotice ? "exclamationmark.triangle.fill" : "info.circle")
            iconView.tintColor = isFailedNotice ? PierTheme.dangerRed : PierTheme.textSecondary
            let noticeTitle = pres?.title ?? "系统提示"
            titleLabel.text = noticeTitle
            badgeLabel.text = isFailedNotice ? "失败" : ""
            badgeLabel.textColor = PierTheme.dangerRed
            let body = message.safeText.trimmingCharacters(in: .whitespacesAndNewlines)
            detailView.text = (body == noticeTitle) ? "" : body
        default:
            iconView.image = UIImage(systemName: "terminal")
            iconView.tintColor = PierTheme.textSecondary
            let name = pres?.name ?? "tool"
            if let cmd = pres?.command?.text, !cmd.isEmpty {
                titleLabel.text = "\(name) · \(cmd)"
            } else if let path = pres?.readPath, !path.isEmpty {
                titleLabel.text = "\(name) · \(path)"
            } else {
                titleLabel.text = name
            }

            let status = pres?.status ?? "completed"
            switch status {
            case "running":
                badgeLabel.text = "执行中"
                badgeLabel.textColor = PierTheme.accent
            case "failed", "error":
                badgeLabel.text = "失败"
                badgeLabel.textColor = PierTheme.dangerRed
            case "interrupted":
                badgeLabel.text = "已中断"
                badgeLabel.textColor = PierTheme.approvalAmber
            default:
                if let ms = pres?.durationMs, ms > 0 {
                    badgeLabel.text = ms >= 1000 ? String(format: "%.1fs", ms / 1000.0) : "\(Int(ms))ms"
                } else {
                    badgeLabel.text = "完成"
                }
                badgeLabel.textColor = PierTheme.codexGreen
            }

            if expanded {
                if isLoadingBody {
                    detailView.text = "正在加载工具详情…"
                } else {
                    detailView.text = buildToolBodyText(pres: pres, loaded: loadedBody, fallback: message.safeText)
                }
            }
        }

        let hasDetail = !(detailView.text ?? "").isEmpty
        chevronView.isHidden = !hasDetail && pres?.bodyRef == nil
        chevronView.transform = expanded ? CGAffineTransform(rotationAngle: .pi / 2) : .identity
        let showDetail = expanded && hasDetail
        detailView.isHidden = !showDetail
        detailView.alpha = showDetail ? 1 : 0
    }

    func updateBodyForToggle(message: PierMessage, expanded: Bool, loadedBody: PierToolBodyResponse?, isLoadingBody: Bool) {
        let pres = message.presentation
        let kind = pres?.kind ?? "tool"
        if kind != "reasoning" && kind != "plan" && kind != "notice" && expanded {
            if isLoadingBody {
                detailView.text = "正在加载工具详情…"
            } else {
                detailView.text = buildToolBodyText(pres: pres, loaded: loadedBody, fallback: message.safeText)
            }
        }
        let hasDetail = !(detailView.text ?? "").isEmpty
        chevronView.isHidden = !hasDetail && pres?.bodyRef == nil
        let showDetail = expanded && hasDetail
        if showDetail {
            detailView.isHidden = false
            detailView.alpha = 0
        }
        UIView.animate(withDuration: 0.28, delay: 0, usingSpringWithDamping: 0.84, initialSpringVelocity: 0.4) {
            self.chevronView.transform = expanded ? CGAffineTransform(rotationAngle: .pi / 2) : .identity
            self.detailView.isHidden = !showDetail
            self.detailView.alpha = showDetail ? 1 : 0
            self.contentView.layoutIfNeeded()
        }
    }

    private func buildToolBodyText(pres: PierMessagePresentation?, loaded: PierToolBodyResponse?, fallback: String) -> String {
        var parts: [String] = []
        if let cmd = loaded?.command?.text ?? pres?.command?.text, !cmd.isEmpty {
            parts.append("$ \(cmd)")
        }
        if let input = (loaded?.input ?? pres?.input)?.prettyString, !input.isEmpty {
            parts.append("输入：\n\(input)")
        }
        if let changes = loaded?.changes ?? pres?.changes, !changes.isEmpty {
            for ch in changes {
                var block = "文件：\(ch.path ?? "") (\(ch.kind ?? "update"))"
                if let diff = ch.diff, !diff.isEmpty {
                    block += "\n\(diff)"
                }
                parts.append(block)
            }
        }
        if let output = (loaded?.output ?? pres?.output)?.prettyString, !output.isEmpty {
            parts.append("输出：\n\(output)")
        }
        if parts.isEmpty {
            return fallback.isEmpty ? "（无详细输出）" : fallback
        }
        return parts.joined(separator: "\n\n")
    }
}

// MARK: - Approval Card Cell

final class ApprovalCardCell: UITableViewCell {
    static let reuseId = "ApprovalCardCell"

    private let card = GlassCardView(style: .warning, cornerRadius: 18)
    private let headerLabel = UILabel()
    private let descLabel = UILabel()
    private let declineButton = UIButton(type: .system)
    private let alwaysButton = UIButton(type: .system)
    private let acceptButton = UIButton(type: .system)
    private var onDecision: ((String) -> Void)?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        setupUI()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func setupUI() {
        backgroundColor = .clear
        contentView.backgroundColor = .clear
        selectionStyle = .none

        card.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(card)

        headerLabel.font = .systemFont(ofSize: 13.5, weight: .bold)
        headerLabel.textColor = PierTheme.approvalAmber
        headerLabel.numberOfLines = 0

        descLabel.font = .systemFont(ofSize: 13)
        descLabel.textColor = PierTheme.textPrimary
        descLabel.numberOfLines = 0

        var noCfg = UIButton.Configuration.glass()
        noCfg.title = "拒绝"
        noCfg.baseForegroundColor = PierTheme.textPrimary
        noCfg.cornerStyle = .capsule
        declineButton.configuration = noCfg
        declineButton.addTarget(self, action: #selector(didTapDecline), for: .touchUpInside)

        var alwaysCfg = UIButton.Configuration.glass()
        alwaysCfg.title = "始终允许"
        alwaysCfg.baseForegroundColor = PierTheme.accent
        alwaysCfg.cornerStyle = .capsule
        alwaysButton.configuration = alwaysCfg
        alwaysButton.addTarget(self, action: #selector(didTapAlways), for: .touchUpInside)

        var okCfg = UIButton.Configuration.prominentGlass()
        okCfg.title = "允许一次"
        okCfg.baseBackgroundColor = PierTheme.accent
        okCfg.baseForegroundColor = .white
        okCfg.cornerStyle = .capsule
        acceptButton.configuration = okCfg
        acceptButton.addTarget(self, action: #selector(didTapAccept), for: .touchUpInside)

        let btnRow = UIStackView(arrangedSubviews: [declineButton, alwaysButton, acceptButton])
        btnRow.axis = .horizontal
        btnRow.distribution = .fillEqually
        btnRow.spacing = 8

        let stack = UIStackView(arrangedSubviews: [headerLabel, descLabel, btnRow])
        stack.axis = .vertical
        stack.spacing = 8
        stack.setCustomSpacing(12, after: descLabel)
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)

        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 6),
            card.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -6),
            card.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            card.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),

            stack.topAnchor.constraint(equalTo: card.glassContentView.topAnchor, constant: 14),
            stack.bottomAnchor.constraint(equalTo: card.glassContentView.bottomAnchor, constant: -14),
            stack.leadingAnchor.constraint(equalTo: card.glassContentView.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: card.glassContentView.trailingAnchor, constant: -14)
        ])
    }

    func configure(approval: PierApproval, isSubmitting: Bool, onDecision: @escaping (String) -> Void) {
        self.onDecision = onDecision
        headerLabel.text = "⚠ 等待审批 · \(approval.displayTitle)"
        descLabel.text = approval.displayDescription
        let choices = approval.choices ?? ["accept", "decline"]
        acceptButton.isHidden = !choices.contains("accept")
        alwaysButton.isHidden = !choices.contains("always")
        declineButton.isHidden = !choices.contains("decline")
        acceptButton.isEnabled = !isSubmitting
        alwaysButton.isEnabled = !isSubmitting
        declineButton.isEnabled = !isSubmitting
    }

    @objc private func didTapAccept() { onDecision?("accept") }
    @objc private func didTapAlways() { onDecision?("always") }
    @objc private func didTapDecline() { onDecision?("decline") }
}

// MARK: - Question Card Cell

final class QuestionCardCell: UITableViewCell {
    static let reuseId = "QuestionCardCell"

    private let card = GlassCardView(style: .standard, cornerRadius: 18)
    private let titleLabel = UILabel()
    private let optionsStack = UIStackView()
    private let skipButton = UIButton(type: .system)
    private var onSelectOption: ((String, String) -> Void)?
    private var onSkip: (() -> Void)?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        setupUI()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func setupUI() {
        backgroundColor = .clear
        contentView.backgroundColor = .clear
        selectionStyle = .none

        card.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(card)

        titleLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        titleLabel.textColor = PierTheme.textPrimary
        titleLabel.numberOfLines = 0

        optionsStack.axis = .vertical
        optionsStack.spacing = 8

        var skipCfg = UIButton.Configuration.plain()
        skipCfg.title = "跳过此问题"
        skipCfg.baseForegroundColor = PierTheme.textSecondary
        skipButton.configuration = skipCfg
        skipButton.addTarget(self, action: #selector(didTapSkip), for: .touchUpInside)

        let stack = UIStackView(arrangedSubviews: [titleLabel, optionsStack, skipButton])
        stack.axis = .vertical
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)

        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 6),
            card.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -6),
            card.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            card.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),

            stack.topAnchor.constraint(equalTo: card.glassContentView.topAnchor, constant: 14),
            stack.bottomAnchor.constraint(equalTo: card.glassContentView.bottomAnchor, constant: -10),
            stack.leadingAnchor.constraint(equalTo: card.glassContentView.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: card.glassContentView.trailingAnchor, constant: -14)
        ])
    }

    func configure(
        presentation: PierMessagePresentation,
        onSelectOption: @escaping (String, String) -> Void,
        onSkip: @escaping () -> Void
    ) {
        self.onSelectOption = onSelectOption
        self.onSkip = onSkip
        optionsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }

        guard let firstQ = presentation.questions?.first else {
            titleLabel.text = presentation.title ?? "Agent 提问"
            skipButton.isHidden = true
            return
        }

        titleLabel.text = "❓ \(firstQ.displayPrompt)"
        let answered = presentation.answered == true
        skipButton.isHidden = answered

        for opt in firstQ.options ?? [] {
            let btn = UIButton(type: .system)
            var cfg = UIButton.Configuration.glass()
            cfg.title = opt.optionTitle
            cfg.subtitle = opt.description
            cfg.baseForegroundColor = PierTheme.accent
            cfg.cornerStyle = .medium
            cfg.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12)
            btn.configuration = cfg
            btn.contentHorizontalAlignment = .leading
            btn.isEnabled = !answered
            let qid = firstQ.id
            let val = opt.optionValue
            btn.addAction(UIAction { [weak self] _ in
                self?.onSelectOption?(qid, val)
            }, for: .touchUpInside)
            optionsStack.addArrangedSubview(btn)
        }
    }

    @objc private func didTapSkip() { onSkip?() }
}

// MARK: - Attachment Image Cell

final class AttachmentImageCell: UITableViewCell {
    static let reuseId = "AttachmentImageCell"

    private let card = GlassCardView(style: .standard, cornerRadius: 18)
    private let photoView = UIImageView()
    private let captionLabel = UILabel()
    private var currentKey: String?
    private var userLeading: NSLayoutConstraint!
    private var userTrailing: NSLayoutConstraint!
    private var assistantLeading: NSLayoutConstraint!
    private var assistantTrailing: NSLayoutConstraint!

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        setupUI()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func setupUI() {
        backgroundColor = .clear
        contentView.backgroundColor = .clear
        selectionStyle = .none

        card.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(card)

        photoView.contentMode = .scaleAspectFit
        photoView.backgroundColor = PierTheme.codeBlockFill
        photoView.layer.cornerRadius = 12
        photoView.clipsToBounds = true
        photoView.translatesAutoresizingMaskIntoConstraints = false

        captionLabel.font = .systemFont(ofSize: 12)
        captionLabel.textColor = PierTheme.textSecondary
        captionLabel.numberOfLines = 1

        let stack = UIStackView(arrangedSubviews: [photoView, captionLabel])
        stack.axis = .vertical
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)

        userLeading = card.leadingAnchor.constraint(greaterThanOrEqualTo: contentView.leadingAnchor, constant: 72)
        userTrailing = card.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -14)
        assistantLeading = card.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16)
        assistantTrailing = card.trailingAnchor.constraint(lessThanOrEqualTo: contentView.trailingAnchor, constant: -56)

        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 6),
            card.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -6),
            card.widthAnchor.constraint(lessThanOrEqualToConstant: 270),
            userLeading,
            userTrailing,

            stack.topAnchor.constraint(equalTo: card.glassContentView.topAnchor, constant: 10),
            stack.bottomAnchor.constraint(equalTo: card.glassContentView.bottomAnchor, constant: -10),
            stack.leadingAnchor.constraint(equalTo: card.glassContentView.leadingAnchor, constant: 10),
            stack.trailingAnchor.constraint(equalTo: card.glassContentView.trailingAnchor, constant: -10),

            photoView.widthAnchor.constraint(equalToConstant: 240),
            photoView.heightAnchor.constraint(equalToConstant: 185)
        ])
    }

    func configure(sessionId: String, presentation: PierMessagePresentation, isUser: Bool = true, cache: NSCache<NSString, UIImage>) {
        userLeading.isActive = isUser
        userTrailing.isActive = isUser
        assistantLeading.isActive = !isUser
        assistantTrailing.isActive = !isUser
        captionLabel.textAlignment = isUser ? .right : .left
        captionLabel.text = presentation.name ?? "图片附件"
        guard let key = presentation.imageKey, !key.isEmpty else {
            photoView.image = UIImage(systemName: "photo")
            return
        }
        currentKey = key
        let cacheKey = "\(sessionId)/\(key)" as NSString
        if let img = cache.object(forKey: cacheKey) {
            photoView.image = img
            return
        }
        photoView.image = nil
        Task {
            if let data = try? await PierAPIClient.shared.fetchImage(sessionId: sessionId, imageKey: key, full: false),
               let img = UIImage(data: data) {
                cache.setObject(img, forKey: cacheKey)
                await MainActor.run {
                    if self.currentKey == key {
                        self.photoView.image = img
                    }
                }
            }
        }
    }
}

// MARK: - Pending Session Creation / Waiting Status Cell

final class CreatingStatusCell: UITableViewCell {
    static let reuseId = "CreatingStatusCell"

    private let card = GlassCardView(style: .tintedBlue, cornerRadius: 18)
    private let logoView = UIImageView()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let errorIcon = UIImageView()
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let retryButton = UIButton(type: .system)
    private var cardTrailingFull: NSLayoutConstraint!
    private var cardTrailingCompact: NSLayoutConstraint!
    private var onRetry: (() -> Void)?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        setupUI()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func setupUI() {
        backgroundColor = .clear
        contentView.backgroundColor = .clear
        selectionStyle = .none

        card.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(card)

        logoView.contentMode = .scaleAspectFit
        logoView.translatesAutoresizingMaskIntoConstraints = false
        logoView.widthAnchor.constraint(equalToConstant: 18).isActive = true
        logoView.heightAnchor.constraint(equalToConstant: 18).isActive = true

        spinner.color = PierTheme.accent
        spinner.hidesWhenStopped = true
        spinner.setContentHuggingPriority(.required, for: .horizontal)

        errorIcon.image = UIImage(systemName: "exclamationmark.triangle.fill")
        errorIcon.tintColor = PierTheme.dangerRed
        errorIcon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
        errorIcon.setContentHuggingPriority(.required, for: .horizontal)
        errorIcon.isHidden = true

        titleLabel.font = .systemFont(ofSize: 13.5, weight: .semibold)
        titleLabel.textColor = PierTheme.textPrimary
        titleLabel.numberOfLines = 0

        subtitleLabel.font = .systemFont(ofSize: 12)
        subtitleLabel.textColor = PierTheme.textSecondary
        subtitleLabel.numberOfLines = 0

        let textCol = UIStackView(arrangedSubviews: [titleLabel, subtitleLabel])
        textCol.axis = .vertical
        textCol.spacing = 2

        let headRow = UIStackView(arrangedSubviews: [logoView, errorIcon, textCol, spinner])
        headRow.axis = .horizontal
        headRow.alignment = .center
        headRow.spacing = 9

        var retryCfg = UIButton.Configuration.prominentGlass()
        retryCfg.title = "重试创建"
        retryCfg.image = UIImage(systemName: "arrow.clockwise", withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold))
        retryCfg.imagePadding = 6
        retryCfg.baseBackgroundColor = PierTheme.accent
        retryCfg.baseForegroundColor = .white
        retryCfg.cornerStyle = .capsule
        retryCfg.contentInsets = NSDirectionalEdgeInsets(top: 7, leading: 14, bottom: 7, trailing: 14)
        retryButton.configuration = retryCfg
        retryButton.addTarget(self, action: #selector(didTapRetry), for: .touchUpInside)
        retryButton.isHidden = true

        let outer = UIStackView(arrangedSubviews: [headRow, retryButton])
        outer.axis = .vertical
        outer.alignment = .leading
        outer.spacing = 10
        outer.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(outer)

        cardTrailingFull = card.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16)
        cardTrailingCompact = card.trailingAnchor.constraint(lessThanOrEqualTo: contentView.trailingAnchor, constant: -16)

        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 6),
            card.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -6),
            card.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            cardTrailingCompact,

            outer.topAnchor.constraint(equalTo: card.glassContentView.topAnchor, constant: 11),
            outer.bottomAnchor.constraint(equalTo: card.glassContentView.bottomAnchor, constant: -11),
            outer.leadingAnchor.constraint(equalTo: card.glassContentView.leadingAnchor, constant: 14),
            outer.trailingAnchor.constraint(equalTo: card.glassContentView.trailingAnchor, constant: -14)
        ])
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        titleLabel.layer.removeAnimation(forKey: "pierPulse")
        spinner.stopAnimating()
    }

    func configure(
        isError: Bool,
        title: String,
        subtitle: String?,
        logo: UIImage,
        onRetry: (() -> Void)?
    ) {
        self.onRetry = onRetry
        titleLabel.text = title
        subtitleLabel.text = subtitle
        subtitleLabel.isHidden = (subtitle?.isEmpty != false)
        logoView.image = logo

        cardTrailingFull.isActive = isError
        cardTrailingCompact.isActive = !isError

        if isError {
            card.setStyle(.danger)
            logoView.isHidden = true
            errorIcon.isHidden = false
            spinner.stopAnimating()
            titleLabel.textColor = PierTheme.dangerRed
            titleLabel.layer.removeAnimation(forKey: "pierPulse")
            retryButton.isHidden = (onRetry == nil)
        } else {
            card.setStyle(.tintedBlue)
            logoView.isHidden = false
            errorIcon.isHidden = true
            spinner.startAnimating()
            titleLabel.textColor = PierTheme.textPrimary
            retryButton.isHidden = true
            if titleLabel.layer.animation(forKey: "pierPulse") == nil {
                let pulse = CABasicAnimation(keyPath: "opacity")
                pulse.fromValue = 1.0
                pulse.toValue = 0.55
                pulse.duration = 0.95
                pulse.autoreverses = true
                pulse.repeatCount = .infinity
                pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                titleLabel.layer.add(pulse, forKey: "pierPulse")
            }
        }
    }

    @objc private func didTapRetry() {
        onRetry?()
    }
}
