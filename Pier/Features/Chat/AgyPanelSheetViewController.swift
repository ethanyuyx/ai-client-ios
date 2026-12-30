import UIKit

/// iOS native sheet backed by the shared `agy-panel` Pier Plugin API (Side Questions, Sub-agents, Artifacts).
final class AgyPanelSheetViewController: UIViewController {
    private let sessionId: String
    private let sessionTitle: String

    private var overview: AgyPanelOverview?
    private var selectedSegment: Int = 0
    private var errorMessage: String?

    private let segmented = UISegmentedControl(items: ["Side Chat", "Sub-agents", "文档"])
    private let tableView = UITableView(frame: .zero, style: .insetGrouped)
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let emptyLabel = UILabel()

    init(sessionId: String, sessionTitle: String) {
        self.sessionId = sessionId
        self.sessionTitle = sessionTitle
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = PierTheme.canvasBase
        navigationItem.title = "Agy 面板"
        navigationItem.subtitle = sessionTitle
        navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .close, target: self, action: #selector(didClose))
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            image: UIImage(systemName: "arrow.clockwise"),
            style: .plain,
            target: self,
            action: #selector(didRefresh)
        )

        segmented.selectedSegmentIndex = 0
        segmented.addTarget(self, action: #selector(segmentChanged), for: .valueChanged)
        segmented.translatesAutoresizingMaskIntoConstraints = false

        tableView.backgroundColor = .clear
        tableView.dataSource = self
        tableView.delegate = self
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "cell")
        tableView.translatesAutoresizingMaskIntoConstraints = false

        spinner.hidesWhenStopped = true
        spinner.translatesAutoresizingMaskIntoConstraints = false

        emptyLabel.font = .systemFont(ofSize: 14)
        emptyLabel.textColor = PierTheme.textSecondary
        emptyLabel.textAlignment = .center
        emptyLabel.numberOfLines = 0
        emptyLabel.isHidden = true
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(segmented)
        view.addSubview(tableView)
        view.addSubview(spinner)
        view.addSubview(emptyLabel)

        NSLayoutConstraint.activate([
            segmented.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            segmented.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            segmented.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),

            tableView.topAnchor.constraint(equalTo: segmented.bottomAnchor, constant: 8),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            spinner.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: view.centerYAnchor),

            emptyLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            emptyLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 32),
            emptyLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -32)
        ])

        loadOverview()
    }

    @objc private func didClose() { dismiss(animated: true) }
    @objc private func didRefresh() { loadOverview() }
    @objc private func segmentChanged() {
        selectedSegment = segmented.selectedSegmentIndex
        updateUI()
    }

    private func loadOverview() {
        spinner.startAnimating()
        emptyLabel.isHidden = true
        errorMessage = nil

        Task {
            do {
                let ov = try await PierAPIClient.shared.agyPanelOverview(sessionId: sessionId)
                await MainActor.run {
                    self.spinner.stopAnimating()
                    self.overview = ov
                    self.segmented.setTitle("Side Chat (\(ov.counts.sideQuestions))", forSegmentAt: 0)
                    self.segmented.setTitle("Sub (\(ov.counts.subagents))", forSegmentAt: 1)
                    self.segmented.setTitle("文档 (\(ov.counts.artifacts))", forSegmentAt: 2)
                    if ov.counts.sideQuestions == 0 {
                        if ov.counts.subagents > 0 { self.segmented.selectedSegmentIndex = 1; self.selectedSegment = 1 }
                        else if ov.counts.artifacts > 0 { self.segmented.selectedSegmentIndex = 2; self.selectedSegment = 2 }
                    }
                    self.updateUI()
                }
            } catch {
                await MainActor.run {
                    self.spinner.stopAnimating()
                    self.errorMessage = error.localizedDescription
                    self.updateUI()
                }
            }
        }
    }

    private func updateUI() {
        tableView.reloadData()
        if let err = errorMessage {
            emptyLabel.text = "加载失败：\(err)"
            emptyLabel.isHidden = false
            return
        }
        guard let ov = overview else { return }
        if !ov.supported {
            emptyLabel.text = "当前会话不是 Antigravity 会话。"
            emptyLabel.isHidden = false
            return
        }
        let count: Int = {
            switch selectedSegment {
            case 0: return ov.sideQuestions.count
            case 1: return ov.subagents.count
            default: return ov.artifacts.count
            }
        }()
        emptyLabel.isHidden = count > 0
        if count == 0 {
            emptyLabel.text = selectedSegment == 0 ? "暂无 Side Chat" : (selectedSegment == 1 ? "暂无 Sub-agents" : "暂无相关文档")
        }
    }
}

extension AgyPanelSheetViewController: UITableViewDataSource, UITableViewDelegate {
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        guard let ov = overview, ov.supported else { return 0 }
        switch selectedSegment {
        case 0: return ov.sideQuestions.count
        case 1: return ov.subagents.count
        default: return ov.artifacts.count
        }
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "cell", for: indexPath)
        guard let ov = overview else { return cell }
        var cfg = cell.defaultContentConfiguration()
        cell.accessoryType = .disclosureIndicator

        switch selectedSegment {
        case 0:
            let item = ov.sideQuestions[indexPath.row]
            cfg.text = item.title
            cfg.secondaryText = PierDateFormatter.relativeString(from: item.updatedAt)
            cfg.image = UIImage(systemName: "text.bubble")
        case 1:
            let item = ov.subagents[indexPath.row]
            cfg.text = item.title
            cfg.secondaryText = "\(item.role) · \(item.shortStatus)"
            cfg.image = UIImage(systemName: "person.2.wave.2")
        default:
            let item = ov.artifacts[indexPath.row]
            cfg.text = item.name
            cfg.secondaryText = item.summary ?? "\(item.categoryLabel) · \(item.formattedSize)"
            cfg.secondaryTextProperties.numberOfLines = 2
            cfg.image = UIImage(systemName: item.kind == "image" ? "photo" : "doc.text")
        }
        cell.contentConfiguration = cfg
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard let ov = overview else { return }
        switch selectedSegment {
        case 0:
            let item = ov.sideQuestions[indexPath.row]
            let vc = AgyTranscriptDetailViewController(
                sessionId: sessionId,
                targetId: item.id,
                targetKind: "side_question",
                title: item.title
            )
            navigationController?.pushViewController(vc, animated: true)
        case 1:
            let item = ov.subagents[indexPath.row]
            let vc = AgyTranscriptDetailViewController(
                sessionId: sessionId,
                targetId: item.id,
                targetKind: "subagent",
                title: item.title
            )
            navigationController?.pushViewController(vc, animated: true)
        default:
            let item = ov.artifacts[indexPath.row]
            let vc = AgyArtifactDetailViewController(
                sessionId: sessionId,
                relPath: item.relPath,
                title: item.name
            )
            navigationController?.pushViewController(vc, animated: true)
        }
    }
}

// MARK: - Rich Folded Transcript Detail (Side Chat + Sub-agent) with Reply Bar

private final class AgyTranscriptDetailViewController: UIViewController, UITableViewDataSource, UITableViewDelegate {
    private let sessionId: String
    private let targetId: String
    private let targetKind: String

    private var transcript: AgyTranscriptResponse?
    private var rows: [AgyFoldedTranscriptRow] = []
    private var optimisticUserText: String?
    private var isSending = false
    private var pollTask: Task<Void, Never>?

    private let tableView = UITableView(frame: .zero, style: .plain)
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let replyContainer = UIView()
    private let noticeLabel = UILabel()
    private let inputField = UITextField()
    private let sendButton = UIButton(type: .system)
    private var replyBottomConstraint: NSLayoutConstraint!

    init(sessionId: String, targetId: String, targetKind: String, title: String) {
        self.sessionId = sessionId
        self.targetId = targetId
        self.targetKind = targetKind
        super.init(nibName: nil, bundle: nil)
        self.navigationItem.title = title
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit {
        pollTask?.cancel()
        NotificationCenter.default.removeObserver(self)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = PierTheme.canvasBase
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            image: UIImage(systemName: "arrow.clockwise"),
            style: .plain,
            target: self,
            action: #selector(didRefresh)
        )

        tableView.backgroundColor = .clear
        tableView.separatorStyle = .none
        tableView.dataSource = self
        tableView.delegate = self
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 64
        tableView.keyboardDismissMode = .interactive
        tableView.register(UserMessageCell.self, forCellReuseIdentifier: UserMessageCell.reuseId)
        tableView.register(AssistantMessageCell.self, forCellReuseIdentifier: AssistantMessageCell.reuseId)
        tableView.register(AgyFoldedWorkRowCell.self, forCellReuseIdentifier: AgyFoldedWorkRowCell.reuseId)
        tableView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(tableView)

        spinner.hidesWhenStopped = true
        spinner.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(spinner)

        let isSideChat = (targetKind == "side_question")
        let canTalk = isSideChat || (targetKind == "subagent")
        replyContainer.isHidden = !canTalk
        replyContainer.backgroundColor = PierTheme.cardElevatedFill
        replyContainer.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(replyContainer)

        let topBorder = UIView()
        topBorder.backgroundColor = PierTheme.hairlineSeparator
        topBorder.translatesAutoresizingMaskIntoConstraints = false
        replyContainer.addSubview(topBorder)

        noticeLabel.font = .systemFont(ofSize: 11.5)
        noticeLabel.textColor = PierTheme.approvalAmber
        noticeLabel.numberOfLines = 2
        noticeLabel.isHidden = true

        inputField.placeholder = isSideChat ? "回复 Side Chat…" : "向 Sub-agent 发消息…"
        inputField.borderStyle = .roundedRect
        inputField.font = .systemFont(ofSize: 14.5)
        inputField.returnKeyType = .send
        inputField.addTarget(self, action: #selector(didTapSend), for: .editingDidEndOnExit)

        var sendCfg = UIButton.Configuration.filled()
        sendCfg.image = UIImage(systemName: "arrow.up")
        sendCfg.cornerStyle = .capsule
        sendCfg.baseBackgroundColor = PierTheme.accent
        sendButton.configuration = sendCfg
        sendButton.addTarget(self, action: #selector(didTapSend), for: .touchUpInside)
        sendButton.setContentHuggingPriority(.required, for: .horizontal)

        let inputRow = UIStackView(arrangedSubviews: [inputField, sendButton])
        inputRow.axis = .horizontal
        inputRow.spacing = 8
        inputRow.alignment = .center

        let vStack = UIStackView(arrangedSubviews: [noticeLabel, inputRow])
        vStack.axis = .vertical
        vStack.spacing = 6
        vStack.translatesAutoresizingMaskIntoConstraints = false
        replyContainer.addSubview(vStack)

        replyBottomConstraint = replyContainer.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor)

        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: canTalk ? replyContainer.topAnchor : view.bottomAnchor),

            topBorder.topAnchor.constraint(equalTo: replyContainer.topAnchor),
            topBorder.leadingAnchor.constraint(equalTo: replyContainer.leadingAnchor),
            topBorder.trailingAnchor.constraint(equalTo: replyContainer.trailingAnchor),
            topBorder.heightAnchor.constraint(equalToConstant: 0.5),

            vStack.topAnchor.constraint(equalTo: replyContainer.topAnchor, constant: 8),
            vStack.bottomAnchor.constraint(equalTo: replyContainer.bottomAnchor, constant: -8),
            vStack.leadingAnchor.constraint(equalTo: replyContainer.leadingAnchor, constant: 12),
            vStack.trailingAnchor.constraint(equalTo: replyContainer.trailingAnchor, constant: -12),

            replyContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            replyContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            replyBottomConstraint,

            spinner.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        ])

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleKeyboard(_:)),
            name: UIResponder.keyboardWillChangeFrameNotification,
            object: nil
        )

        loadTranscript(scrollToBottom: true)
    }

    @objc private func handleKeyboard(_ note: Notification) {
        guard let info = note.userInfo,
              let endFrame = (info[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue,
              let duration = info[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double else { return }
        let converted = view.convert(endFrame, from: nil)
        let overlap = max(0, view.bounds.maxY - converted.minY - view.safeAreaInsets.bottom)
        replyBottomConstraint.constant = -overlap
        UIView.animate(withDuration: duration) { self.view.layoutIfNeeded() }
    }

    @objc private func didRefresh() {
        loadTranscript(scrollToBottom: false)
    }

    private func loadTranscript(scrollToBottom: Bool) {
        if transcript == nil { spinner.startAnimating() }
        Task {
            do {
                let tr = try await PierAPIClient.shared.agyPanelTranscript(
                    sessionId: sessionId,
                    targetId: targetId,
                    targetKind: targetKind,
                    limit: 250
                )
                await MainActor.run {
                    self.spinner.stopAnimating()
                    self.transcript = tr
                    if let opt = self.optimisticUserText,
                       tr.entries.contains(where: { $0.kind == "user" && $0.text.trimmingCharacters(in: .whitespacesAndNewlines) == opt }) {
                        self.optimisticUserText = nil
                    }
                    self.rows = AgyTranscriptFolder.fold(tr, optimisticUserText: self.optimisticUserText)
                    if self.targetKind == "side_question" || self.targetKind == "subagent" {
                        let canSend = tr.canSend ?? false
                        self.noticeLabel.text = canSend ? nil : (tr.sidecarReason ?? "需在 Antigravity 启用 AI Pier Bridge Sidecar 后才可发消息。")
                        self.noticeLabel.isHidden = canSend
                        self.inputField.isEnabled = canSend && !self.isSending
                        self.sendButton.isEnabled = canSend && !self.isSending
                    }
                    self.tableView.reloadData()
                    if scrollToBottom && !self.rows.isEmpty {
                        let last = IndexPath(row: self.rows.count - 1, section: 0)
                        self.tableView.scrollToRow(at: last, at: .bottom, animated: false)
                    }
                }
            } catch {
                await MainActor.run {
                    self.spinner.stopAnimating()
                    self.noticeLabel.text = error.localizedDescription
                    self.noticeLabel.isHidden = false
                }
            }
        }
    }

    @objc private func didTapSend() {
        guard (targetKind == "side_question" || targetKind == "subagent"), !isSending else { return }
        let text = (inputField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }

        isSending = true
        inputField.text = ""
        inputField.isEnabled = false
        sendButton.isEnabled = false
        optimisticUserText = text
        if let tr = transcript {
            rows = AgyTranscriptFolder.fold(tr, optimisticUserText: text)
            tableView.reloadData()
            if !rows.isEmpty {
                tableView.scrollToRow(at: IndexPath(row: rows.count - 1, section: 0), at: .bottom, animated: true)
            }
        }

        let prevCount = transcript?.totalEntries ?? 0
        Task {
            do {
                _ = try await PierAPIClient.shared.sendAgySideQuestion(
                    sessionId: sessionId,
                    targetId: targetId,
                    text: text
                )
                await MainActor.run {
                    self.isSending = false
                    self.inputField.isEnabled = true
                    self.sendButton.isEnabled = true
                    self.startReplyPolling(previousTotalEntries: prevCount)
                }
            } catch {
                await MainActor.run {
                    self.isSending = false
                    self.optimisticUserText = nil
                    self.inputField.text = text
                    self.inputField.isEnabled = true
                    self.sendButton.isEnabled = true
                    self.noticeLabel.text = error.localizedDescription
                    self.noticeLabel.isHidden = false
                    if let tr = self.transcript {
                        self.rows = AgyTranscriptFolder.fold(tr)
                        self.tableView.reloadData()
                    }
                }
            }
        }
    }

    private func startReplyPolling(previousTotalEntries: Int) {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            for _ in 0..<18 {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                guard !Task.isCancelled, let self else { return }
                if let tr = try? await PierAPIClient.shared.agyPanelTranscript(
                    sessionId: self.sessionId,
                    targetId: self.targetId,
                    targetKind: self.targetKind,
                    limit: 250
                ) {
                    let hasFinalAssistant = tr.totalEntries > previousTotalEntries + 1
                        && (tr.entries.last?.kind == "assistant")
                        && !(tr.entries.last?.text.isEmpty ?? true)
                    await MainActor.run {
                        self.transcript = tr
                        self.optimisticUserText = nil
                        self.rows = AgyTranscriptFolder.fold(tr)
                        self.tableView.reloadData()
                        if !self.rows.isEmpty {
                            self.tableView.scrollToRow(at: IndexPath(row: self.rows.count - 1, section: 0), at: .bottom, animated: true)
                        }
                    }
                    if hasFinalAssistant && tr.running != true {
                        return
                    }
                }
            }
        }
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        rows.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        switch rows[indexPath.row] {
        case .user(let id, let text, let at):
            let cell = tableView.dequeueReusableCell(withIdentifier: UserMessageCell.reuseId, for: indexPath) as! UserMessageCell
            cell.configure(message: PierMessage(
                id: id, turnId: nil, sourceMessageId: nil, role: "user", phase: nil, at: at, text: text, presentation: nil
            ))
            return cell

        case .assistant(let id, let text, let at, _):
            let cell = tableView.dequeueReusableCell(withIdentifier: AssistantMessageCell.reuseId, for: indexPath) as! AssistantMessageCell
            cell.configure(message: PierMessage(
                id: id, turnId: nil, sourceMessageId: nil, role: "assistant", phase: nil, at: at, text: text, presentation: nil
            ), isStreaming: false)
            return cell

        case .workGroup(_, let steps, let isRunning, let timing):
            let cell = tableView.dequeueReusableCell(withIdentifier: AgyFoldedWorkRowCell.reuseId, for: indexPath) as! AgyFoldedWorkRowCell
            cell.configure(steps: steps, isRunning: isRunning, timing: timing)
            return cell
        }
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        if case .workGroup(_, let steps, let isRunning, _) = rows[indexPath.row] {
            let vc = AgyWorkTimelineSheetViewController(steps: steps, isRunning: isRunning)
            navigationController?.pushViewController(vc, animated: true)
        }
    }
}

private final class AgyFoldedWorkRowCell: UITableViewCell {
    static let reuseId = "AgyFoldedWorkRowCell"

    private let iconView = UIImageView()
    private let summaryLabel = UILabel()
    private let moreLabel = UILabel()
    private let durationLabel = UILabel()
    private let chevron = UIImageView(image: UIImage(systemName: "chevron.right"))

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        contentView.backgroundColor = .clear

        iconView.tintColor = PierTheme.textTertiary
        iconView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 12.5, weight: .regular)
        iconView.setContentHuggingPriority(.required, for: .horizontal)

        summaryLabel.font = .systemFont(ofSize: 13.5)
        summaryLabel.textColor = PierTheme.textSecondary
        summaryLabel.lineBreakMode = .byTruncatingTail
        summaryLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        moreLabel.font = .systemFont(ofSize: 13.5)
        moreLabel.textColor = PierTheme.textTertiary
        moreLabel.setContentHuggingPriority(.required, for: .horizontal)

        durationLabel.font = .monospacedDigitSystemFont(ofSize: 13.0, weight: .regular)
        durationLabel.textColor = PierTheme.textTertiary
        durationLabel.setContentHuggingPriority(.required, for: .horizontal)

        chevron.tintColor = PierTheme.textTertiary
        chevron.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 10.5, weight: .medium)
        chevron.setContentHuggingPriority(.required, for: .horizontal)

        let row = UIStackView(arrangedSubviews: [iconView, summaryLabel, moreLabel, durationLabel, chevron])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 6
        row.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(row)

        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 7),
            row.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -7),
            row.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            row.trailingAnchor.constraint(lessThanOrEqualTo: contentView.trailingAnchor, constant: -16)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(steps: [AgyFoldedWorkStep], isRunning: Bool, timing: PierWorkGroupTiming) {
        let info = AgyTranscriptFolder.summaryForGroup(steps: steps, isRunning: isRunning)
        iconView.image = UIImage(systemName: info.symbol)
        summaryLabel.text = info.title
        moreLabel.text = info.countBadge
        moreLabel.isHidden = (info.countBadge == nil)
        if let dur = timing.formattedText(isRunning: isRunning), !dur.isEmpty {
            durationLabel.text = (info.countBadge != nil) ? "· \(dur)" : dur
            durationLabel.isHidden = false
        } else {
            durationLabel.text = nil
            durationLabel.isHidden = true
        }
    }
}

private final class AgyWorkTimelineSheetViewController: UITableViewController {
    private let steps: [AgyFoldedWorkStep]
    private var expandedIds = Set<String>()

    init(steps: [AgyFoldedWorkStep], isRunning: Bool) {
        self.steps = steps
        super.init(style: .insetGrouped)
        self.title = isRunning ? "思考与调用（进行中 · \(steps.count) 步）" : "思考与调用（共 \(steps.count) 步）"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = PierTheme.canvasBase
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "step")
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        steps.count
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "step", for: indexPath)
        let step = steps[indexPath.row]
        let isExpanded = expandedIds.contains(step.id)
        var cfg = cell.defaultContentConfiguration()
        cfg.image = UIImage(systemName: step.symbolName)
        cfg.text = step.title
        cfg.textProperties.numberOfLines = isExpanded ? 0 : 2
        if isExpanded {
            cfg.secondaryText = step.detail
            cfg.secondaryTextProperties.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
            cfg.secondaryTextProperties.numberOfLines = 0
        }
        cell.accessoryType = .disclosureIndicator
        cell.contentConfiguration = cfg
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let id = steps[indexPath.row].id
        if expandedIds.contains(id) { expandedIds.remove(id) } else { expandedIds.insert(id) }
        tableView.reloadRows(at: [indexPath], with: .automatic)
    }
}

// MARK: - Rich Markdown / Code / Image Artifact Viewer

private final class AgyArtifactDetailViewController: UIViewController {
    private let sessionId: String
    private let relPath: String
    private var loaded: AgyArtifactContentResponse?
    private var showRaw = false

    private let scrollView = UIScrollView()
    private let contentStack = UIStackView()
    private let rawTextView = UITextView()
    private let imageView = UIImageView()
    private let spinner = UIActivityIndicatorView(style: .medium)

    init(sessionId: String, relPath: String, title: String) {
        self.sessionId = sessionId
        self.relPath = relPath
        super.init(nibName: nil, bundle: nil)
        self.navigationItem.title = title
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = PierTheme.canvasBase

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        contentStack.axis = .vertical
        contentStack.spacing = 10
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(contentStack)

        rawTextView.isEditable = false
        rawTextView.backgroundColor = .clear
        rawTextView.font = .monospacedSystemFont(ofSize: 12.5, weight: .regular)
        rawTextView.textColor = PierTheme.textPrimary
        rawTextView.textContainerInset = UIEdgeInsets(top: 14, left: 14, bottom: 24, right: 14)
        rawTextView.isHidden = true
        rawTextView.translatesAutoresizingMaskIntoConstraints = false

        imageView.contentMode = .scaleAspectFit
        imageView.isHidden = true
        imageView.translatesAutoresizingMaskIntoConstraints = false

        spinner.hidesWhenStopped = true
        spinner.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(scrollView)
        view.addSubview(rawTextView)
        view.addSubview(imageView)
        view.addSubview(spinner)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            contentStack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 14),
            contentStack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -24),
            contentStack.leadingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.leadingAnchor, constant: 16),
            contentStack.trailingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.trailingAnchor, constant: -16),

            rawTextView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            rawTextView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            rawTextView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            rawTextView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            imageView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
            imageView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            imageView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),
            imageView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -12),

            spinner.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        ])

        loadArtifact()
    }

    private func loadArtifact() {
        spinner.startAnimating()
        Task {
            do {
                let art = try await PierAPIClient.shared.agyPanelArtifact(sessionId: sessionId, relPath: relPath)
                await MainActor.run {
                    self.spinner.stopAnimating()
                    self.loaded = art
                    if art.kind == "markdown" {
                        self.navigationItem.rightBarButtonItem = UIBarButtonItem(
                            title: "源码",
                            style: .plain,
                            target: self,
                            action: #selector(self.toggleRaw)
                        )
                    }
                    self.renderArtifact()
                }
            } catch {
                await MainActor.run {
                    self.spinner.stopAnimating()
                    self.scrollView.isHidden = true
                    self.rawTextView.isHidden = false
                    self.rawTextView.text = "加载失败：\(error.localizedDescription)"
                }
            }
        }
    }

    @objc private func toggleRaw() {
        showRaw.toggle()
        navigationItem.rightBarButtonItem?.title = showRaw ? "渲染" : "源码"
        renderArtifact()
    }

    private func renderArtifact() {
        guard let art = loaded else { return }
        if art.encoding == "base64", art.kind == "image",
           let data = Data(base64Encoded: art.content),
           let img = UIImage(data: data) {
            scrollView.isHidden = true
            rawTextView.isHidden = true
            imageView.isHidden = false
            imageView.image = img
            return
        }

        if art.kind == "markdown" && !showRaw {
            imageView.isHidden = true
            rawTextView.isHidden = true
            scrollView.isHidden = false
            contentStack.arrangedSubviews.forEach {
                contentStack.removeArrangedSubview($0)
                $0.removeFromSuperview()
            }
            for block in MarkdownRenderer.parseBlocks(art.content) {
                switch block {
                case .prose(let md):
                    let tv = PierMarkdownTextView()
                    tv.attributedText = MarkdownRenderer.renderProse(md, baseColor: PierTheme.textPrimary)
                    contentStack.addArrangedSubview(tv)
                case .codeBlock(let lang, let code):
                    contentStack.addArrangedSubview(PierCodeBlockView(language: lang, code: code))
                case .table(let headers, let rows):
                    contentStack.addArrangedSubview(PierMarkdownTableView(headers: headers, rows: rows))
                case .blockquote(let quote):
                    contentStack.addArrangedSubview(PierBlockquoteView(text: quote))
                }
            }
        } else {
            imageView.isHidden = true
            scrollView.isHidden = true
            rawTextView.isHidden = false
            rawTextView.text = art.content.isEmpty ? "不支持预览的二进制文件（\(art.mimeType)）" : art.content
        }
    }
}
