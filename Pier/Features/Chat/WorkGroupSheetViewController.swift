import UIKit

/// Native iOS 26/27 Liquid Glass bottom sheet displaying the full Turn Activity timeline
/// (thinking steps, tool calls, plans) without inflating the main chat transcript.
final class WorkGroupSheetViewController: UIViewController {
    private let sessionId: String
    private let steps: [PierMessage]
    private let isRunning: Bool
    private var toolBodies: [String: PierToolBodyResponse]
    private let onCacheToolBody: (String, PierToolBodyResponse) -> Void

    private let tableView = UITableView(frame: .zero, style: .plain)

    init(
        sessionId: String,
        steps: [PierMessage],
        isRunning: Bool,
        toolBodies: [String: PierToolBodyResponse],
        onCacheToolBody: @escaping (String, PierToolBodyResponse) -> Void
    ) {
        self.sessionId = sessionId
        self.steps = steps
        self.isRunning = isRunning
        self.toolBodies = toolBodies
        self.onCacheToolBody = onCacheToolBody
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor { t in
            t.userInterfaceStyle == .dark
                ? UIColor(white: 0.08, alpha: 1)
                : UIColor.systemBackground
        }
        setupNavBar()
        setupTable()
    }

    private func setupNavBar() {
        let toolCount = steps.filter { $0.presentation?.kind == "tool" }.count
        let headerTitle = toolCount > 0 ? "思考与工具过程" : "思考过程"
        let titleLabel = UILabel()
        titleLabel.text = headerTitle
        titleLabel.font = .systemFont(ofSize: 16, weight: .semibold)
        titleLabel.textColor = PierTheme.textPrimary

        let subLabel = UILabel()
        subLabel.text = isRunning ? "进行中 · 共 \(steps.count) 步" : "共 \(steps.count) 步"
        subLabel.font = .systemFont(ofSize: 11.5, weight: .medium)
        subLabel.textColor = isRunning ? PierTheme.accent : PierTheme.textSecondary

        let titleStack = UIStackView(arrangedSubviews: [titleLabel, subLabel])
        titleStack.axis = .vertical
        titleStack.alignment = .center
        titleStack.spacing = 1
        navigationItem.titleView = titleStack

        navigationItem.leftBarButtonItem = UIBarButtonItem(
            barButtonSystemItem: .close,
            target: self,
            action: #selector(didTapClose)
        )
    }

    private func setupTable() {
        tableView.backgroundColor = .clear
        tableView.separatorStyle = .none
        tableView.dataSource = self
        tableView.delegate = self
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 56
        tableView.contentInset = UIEdgeInsets(top: 8, left: 0, bottom: 28, right: 0)
        tableView.register(ActivityTimelineCell.self, forCellReuseIdentifier: ActivityTimelineCell.reuseId)
        tableView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(tableView)

        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: view.topAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
    }

    @objc private func didTapClose() {
        dismiss(animated: true)
    }
}

extension WorkGroupSheetViewController: UITableViewDataSource, UITableViewDelegate {
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        steps.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: ActivityTimelineCell.reuseId, for: indexPath) as! ActivityTimelineCell
        cell.configure(
            step: steps[indexPath.row],
            isFirst: indexPath.row == 0,
            isLast: indexPath.row == steps.count - 1
        )
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let step = steps[indexPath.row]
        let detailVC = WorkStepDetailViewController(
            sessionId: sessionId,
            step: step,
            cachedBody: toolBodies[step.id]
        ) { [weak self] loaded in
            self?.toolBodies[step.id] = loaded
            self?.onCacheToolBody(step.id, loaded)
        }
        navigationController?.pushViewController(detailVC, animated: true)
    }
}

// MARK: - Timeline Row Cell (Matches Clean Vertical Rail + Icon + 2-Line Summary + Duration + Chevron)

private final class ActivityTimelineCell: UITableViewCell {
    static let reuseId = "ActivityTimelineCell"

    private let topRail = UIView()
    private let bottomRail = UIView()
    private let dotNode = UIView()
    private let iconView = UIImageView()
    private let summaryLabel = UILabel()
    private let metaLabel = UILabel()
    private let chevronView = UIImageView()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        setupUI()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func setupUI() {
        backgroundColor = .clear
        contentView.backgroundColor = .clear
        selectionStyle = .default

        let selectedBg = UIView()
        selectedBg.backgroundColor = PierTheme.chipFill
        selectedBackgroundView = selectedBg

        topRail.backgroundColor = PierTheme.hairlineSeparator
        bottomRail.backgroundColor = PierTheme.hairlineSeparator
        [topRail, bottomRail].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            contentView.addSubview($0)
        }

        dotNode.layer.cornerRadius = 3.5
        dotNode.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(dotNode)

        iconView.contentMode = .scaleAspectFit
        iconView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 13.5, weight: .medium)
        iconView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(iconView)

        summaryLabel.font = .systemFont(ofSize: 14.5, weight: .regular)
        summaryLabel.textColor = PierTheme.textPrimary
        summaryLabel.numberOfLines = 2
        summaryLabel.lineBreakMode = .byTruncatingTail
        summaryLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        summaryLabel.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(summaryLabel)

        metaLabel.font = .systemFont(ofSize: 12.5, weight: .regular)
        metaLabel.textColor = PierTheme.textTertiary
        metaLabel.setContentHuggingPriority(.required, for: .horizontal)
        metaLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        metaLabel.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(metaLabel)

        chevronView.image = UIImage(systemName: "chevron.right")
        chevronView.tintColor = PierTheme.textTertiary
        chevronView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        chevronView.setContentHuggingPriority(.required, for: .horizontal)
        chevronView.setContentCompressionResistancePriority(.required, for: .horizontal)
        chevronView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(chevronView)

        let gutterCenterX: CGFloat = 28

        NSLayoutConstraint.activate([
            // Align node icon cleanly with the first line of summaryLabel
            iconView.centerXAnchor.constraint(equalTo: contentView.leadingAnchor, constant: gutterCenterX),
            iconView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 13),
            iconView.widthAnchor.constraint(equalToConstant: 18),
            iconView.heightAnchor.constraint(equalToConstant: 18),

            dotNode.centerXAnchor.constraint(equalTo: iconView.centerXAnchor),
            dotNode.centerYAnchor.constraint(equalTo: iconView.centerYAnchor),
            dotNode.widthAnchor.constraint(equalToConstant: 7),
            dotNode.heightAnchor.constraint(equalToConstant: 7),

            topRail.centerXAnchor.constraint(equalTo: iconView.centerXAnchor),
            topRail.widthAnchor.constraint(equalToConstant: 1),
            topRail.topAnchor.constraint(equalTo: contentView.topAnchor),
            topRail.bottomAnchor.constraint(equalTo: iconView.topAnchor, constant: -4),

            bottomRail.centerXAnchor.constraint(equalTo: iconView.centerXAnchor),
            bottomRail.widthAnchor.constraint(equalToConstant: 1),
            bottomRail.topAnchor.constraint(equalTo: iconView.bottomAnchor, constant: 4),
            bottomRail.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            summaryLabel.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 12),
            summaryLabel.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -12),
            summaryLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 50),
            summaryLabel.trailingAnchor.constraint(lessThanOrEqualTo: metaLabel.leadingAnchor, constant: -10),

            metaLabel.centerYAnchor.constraint(equalTo: iconView.centerYAnchor),
            metaLabel.trailingAnchor.constraint(equalTo: chevronView.leadingAnchor, constant: -6),

            chevronView.centerYAnchor.constraint(equalTo: iconView.centerYAnchor),
            chevronView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -18)
        ])
    }

    func configure(step: PierMessage, isFirst: Bool, isLast: Bool) {
        topRail.isHidden = isFirst
        bottomRail.isHidden = isLast

        let pres = step.presentation
        let kind = pres?.kind ?? "tool"
        let status = pres?.status ?? "completed"
        let isFailed = (status == "failed" || status == "error")
        let isRunning = (status == "running")

        switch kind {
        case "reasoning":
            dotNode.isHidden = false
            iconView.isHidden = true
            dotNode.backgroundColor = isRunning ? PierTheme.accent : PierTheme.textTertiary
            let cleaned = step.safeText
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if cleaned.isEmpty {
                summaryLabel.text = "思考过程"
                summaryLabel.textColor = PierTheme.textSecondary
            } else {
                summaryLabel.text = cleaned
                summaryLabel.textColor = PierTheme.textPrimary
            }
            summaryLabel.font = .systemFont(ofSize: 14.5, weight: .regular)
            metaLabel.text = formatDuration(pres?.durationMs)
            metaLabel.textColor = PierTheme.textTertiary
            chevronView.isHidden = cleaned.isEmpty && pres?.bodyRef == nil

        case "plan":
            dotNode.isHidden = true
            iconView.isHidden = false
            iconView.image = UIImage(systemName: "checklist")
            iconView.tintColor = PierTheme.accent
            let stepsList = pres?.steps ?? []
            let doneCount = stepsList.filter { $0.status == "completed" }.count
            summaryLabel.text = step.safeText.isEmpty ? "执行计划" : step.safeText
            summaryLabel.textColor = PierTheme.textPrimary
            summaryLabel.font = .systemFont(ofSize: 14.5, weight: .regular)
            metaLabel.text = stepsList.isEmpty ? "" : "\(doneCount)/\(stepsList.count)"
            metaLabel.textColor = PierTheme.accent
            chevronView.isHidden = false

        default:
            dotNode.isHidden = true
            iconView.isHidden = false
            let name = pres?.name ?? "tool"
            iconView.image = UIImage(systemName: Self.symbolName(for: name))
            iconView.tintColor = isFailed ? PierTheme.dangerRed : (isRunning ? PierTheme.accent : PierTheme.textSecondary)

            if let cmd = pres?.command?.text, !cmd.isEmpty {
                summaryLabel.text = cmd
                summaryLabel.font = .monospacedSystemFont(ofSize: 13.5, weight: .regular)
            } else if let path = pres?.readPath, !path.isEmpty {
                summaryLabel.text = "\(name) · \(path)"
                summaryLabel.font = .monospacedSystemFont(ofSize: 13.5, weight: .regular)
            } else {
                summaryLabel.text = name
                summaryLabel.font = .monospacedSystemFont(ofSize: 13.5, weight: .medium)
            }
            summaryLabel.textColor = PierTheme.textPrimary

            if isRunning {
                metaLabel.text = "执行中"
                metaLabel.textColor = PierTheme.accent
            } else if isFailed {
                metaLabel.text = "失败"
                metaLabel.textColor = PierTheme.dangerRed
            } else if status == "interrupted" {
                metaLabel.text = "已中断"
                metaLabel.textColor = PierTheme.approvalAmber
            } else {
                metaLabel.text = formatDuration(pres?.durationMs)
                metaLabel.textColor = PierTheme.textTertiary
            }
            chevronView.isHidden = false
        }
    }

    private func formatDuration(_ ms: Double?) -> String {
        guard let ms = ms, ms > 0 else { return "" }
        if ms >= 1000 {
            let sec = ms / 1000.0
            return sec >= 10 ? "\(Int(sec.rounded()))s" : String(format: "%.1fs", sec)
        }
        return "\(Int(ms))ms"
    }

    private static func symbolName(for toolName: String) -> String {
        let lower = toolName.lowercased()
        if lower.contains("bash") || lower.contains("shell") || lower.contains("exec") || lower.contains("command") {
            return "terminal"
        }
        if lower.contains("read") || lower.contains("grep") || lower.contains("glob") || lower.contains("find") || lower.contains("search") {
            return "doc.text.magnifyingglass"
        }
        if lower.contains("edit") || lower.contains("write") || lower.contains("patch") || lower.contains("replace") {
            return "pencil.and.outline"
        }
        return "wrench.and.screwdriver"
    }
}

// MARK: - Step Detail View Controller (Pushed inside Sheet Navigation Stack)

final class WorkStepDetailViewController: UIViewController {
    private let sessionId: String
    private let step: PierMessage
    private var loadedBody: PierToolBodyResponse?
    private let onLoaded: (PierToolBodyResponse) -> Void

    private let textView = UITextView()
    private let spinner = UIActivityIndicatorView(style: .medium)

    init(
        sessionId: String,
        step: PierMessage,
        cachedBody: PierToolBodyResponse?,
        onLoaded: @escaping (PierToolBodyResponse) -> Void
    ) {
        self.sessionId = sessionId
        self.step = step
        self.loadedBody = cachedBody
        self.onLoaded = onLoaded
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor { t in
            t.userInterfaceStyle == .dark
                ? UIColor(white: 0.08, alpha: 1)
                : UIColor.systemBackground
        }

        let kind = step.presentation?.kind ?? "tool"
        if kind == "reasoning" {
            title = "思考详情"
        } else if kind == "plan" {
            title = "执行计划"
        } else {
            title = step.presentation?.name ?? "工具调用"
        }

        navigationItem.rightBarButtonItem = UIBarButtonItem(
            image: UIImage(systemName: "doc.on.doc"),
            style: .plain,
            target: self,
            action: #selector(didTapCopy)
        )

        textView.backgroundColor = .clear
        textView.isEditable = false
        textView.alwaysBounceVertical = true
        textView.textContainerInset = UIEdgeInsets(top: 14, left: 16, bottom: 28, right: 16)
        textView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(textView)

        spinner.hidesWhenStopped = true
        spinner.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(spinner)

        NSLayoutConstraint.activate([
            textView.topAnchor.constraint(equalTo: view.topAnchor),
            textView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            textView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            textView.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            spinner.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        ])

        renderCurrentContent()
        fetchToolBodyIfNeeded()
    }

    private func fetchToolBodyIfNeeded() {
        guard loadedBody == nil, let ref = step.presentation?.bodyRef else { return }
        spinner.startAnimating()
        let sid = sessionId
        Task {
            if let body = try? await PierAPIClient.shared.readToolBody(sessionId: sid, ref: ref) {
                await MainActor.run {
                    self.spinner.stopAnimating()
                    self.loadedBody = body
                    self.onLoaded(body)
                    self.renderCurrentContent()
                }
            } else {
                await MainActor.run {
                    self.spinner.stopAnimating()
                }
            }
        }
    }

    private func renderCurrentContent() {
        let pres = step.presentation
        let kind = pres?.kind ?? "tool"

        if kind == "reasoning" {
            let txt = step.safeText.trimmingCharacters(in: .whitespacesAndNewlines)
            if txt.isEmpty {
                textView.attributedText = NSAttributedString(
                    string: "该步骤的思考内容未返回或已由模型隐藏。",
                    attributes: [.font: UIFont.systemFont(ofSize: 14.5), .foregroundColor: PierTheme.textSecondary]
                )
            } else {
                textView.attributedText = MarkdownRenderer.renderProse(txt, baseColor: PierTheme.textPrimary)
            }
            return
        }

        if kind == "plan" {
            let stepsList = pres?.steps ?? []
            let lines = stepsList.map { s -> String in
                let mark = s.status == "completed" ? "✓" : (s.status == "in_progress" ? "●" : "○")
                return "\(mark) \(s.text)"
            }
            let body = lines.isEmpty ? step.safeText : lines.joined(separator: "\n\n")
            let p = NSMutableParagraphStyle()
            p.lineSpacing = 4
            textView.attributedText = NSAttributedString(
                string: body,
                attributes: [.font: UIFont.systemFont(ofSize: 14.5), .foregroundColor: PierTheme.textPrimary, .paragraphStyle: p]
            )
            return
        }

        var parts: [String] = []
        if let cmd = loadedBody?.command?.text ?? pres?.command?.text, !cmd.isEmpty {
            parts.append("$ \(cmd)")
        }
        if let path = pres?.readPath, !path.isEmpty {
            parts.append("路径：\(path)")
        }
        if let input = (loadedBody?.input ?? pres?.input)?.prettyString, !input.isEmpty {
            parts.append("输入：\n\(input)")
        }
        if let changes = loadedBody?.changes ?? pres?.changes, !changes.isEmpty {
            for ch in changes {
                var block = "文件：\(ch.path ?? "") (\(ch.kind ?? "update"))"
                if let diff = ch.diff, !diff.isEmpty {
                    block += "\n\(diff)"
                }
                parts.append(block)
            }
        }
        if let output = (loadedBody?.output ?? pres?.output)?.prettyString, !output.isEmpty {
            parts.append("输出：\n\(output)")
        }
        let finalStr: String
        if parts.isEmpty {
            let fb = step.safeText.trimmingCharacters(in: .whitespacesAndNewlines)
            finalStr = fb.isEmpty ? (spinner.isAnimating ? "正在加载详情…" : "（无详细输出）") : fb
        } else {
            finalStr = parts.joined(separator: "\n\n")
        }

        let monoFont = UIFont(name: "Menlo-Regular", size: 12.5) ?? .monospacedSystemFont(ofSize: 12.5, weight: .regular)
        let p = NSMutableParagraphStyle()
        p.lineSpacing = 3.5
        textView.attributedText = NSAttributedString(
            string: finalStr,
            attributes: [
                .font: monoFont,
                .foregroundColor: PierTheme.textPrimary,
                .paragraphStyle: p
            ]
        )
    }

    @objc private func didTapCopy() {
        UIPasteboard.general.string = textView.text
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        navigationItem.rightBarButtonItem?.image = UIImage(systemName: "checkmark")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            self?.navigationItem.rightBarButtonItem?.image = UIImage(systemName: "doc.on.doc")
        }
    }
}
