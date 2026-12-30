import UIKit
import WebKit

/// iOS native sheet backed by the shared `agy-panel` Pier Plugin API (Side Questions, Sub-agents, Artifacts).
final class AgyPanelSheetViewController: UIViewController {
    private let sessionId: String
    private let sessionTitle: String
    private var pendingTargetConversationId: String?
    private var pendingNewSideChatQuote: String?
    private var startNewSideChatOnAppear: Bool

    private var overview: AgyPanelOverview?
    private var selectedSegment: Int = 0
    private var errorMessage: String?

    private let segmented = UISegmentedControl(items: ["Side Chat", "Sub-agents", "文档"])
    private let tableView = UITableView(frame: .zero, style: .insetGrouped)
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let emptyLabel = UILabel()

    init(
        sessionId: String,
        sessionTitle: String,
        initialConversationTargetId: String? = nil,
        startSideChatWithQuote: String? = nil
    ) {
        self.sessionId = sessionId
        self.sessionTitle = sessionTitle
        self.pendingTargetConversationId = initialConversationTargetId
        self.pendingNewSideChatQuote = startSideChatWithQuote
        self.startNewSideChatOnAppear = (startSideChatWithQuote != nil)
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = PierTheme.canvasBase
        navigationItem.title = "Agy 面板"
        navigationItem.subtitle = sessionTitle
        navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .close, target: self, action: #selector(didClose))
        updateRightNavButtons()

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
        if startNewSideChatOnAppear {
            startNewSideChatOnAppear = false
            let quote = pendingNewSideChatQuote
            pendingNewSideChatQuote = nil
            pushStartSideChatComposer(quotedText: quote, animated: false)
        }
    }

    private func updateRightNavButtons() {
        let refreshItem = UIBarButtonItem(
            image: UIImage(systemName: "arrow.clockwise"),
            style: .plain,
            target: self,
            action: #selector(didRefresh)
        )
        if selectedSegment == 0 {
            let addItem = UIBarButtonItem(
                barButtonSystemItem: .add,
                target: self,
                action: #selector(didTapNewSideChat)
            )
            navigationItem.rightBarButtonItems = [addItem, refreshItem]
        } else {
            navigationItem.rightBarButtonItems = [refreshItem]
        }
    }

    @objc private func didTapNewSideChat() {
        pushStartSideChatComposer(quotedText: nil, animated: true)
    }

    private func pushStartSideChatComposer(quotedText: String?, animated: Bool) {
        let composeVC = AgyStartSideChatViewController(
            sessionId: sessionId,
            quotedText: quotedText
        ) { [weak self] created in
            guard let self else { return }
            self.selectedSegment = 0
            self.segmented.selectedSegmentIndex = 0
            self.updateRightNavButtons()
            self.loadOverview()
            let detailVC = AgyTranscriptDetailViewController(
                sessionId: self.sessionId,
                targetId: created.targetId,
                targetKind: "side_question",
                title: created.title ?? "Side Chat"
            )
            self.navigationController?.setViewControllers([self, detailVC], animated: true)
        }
        navigationController?.pushViewController(composeVC, animated: animated)
    }

    @objc private func didClose() { dismiss(animated: true) }
    @objc private func didRefresh() { loadOverview() }
    @objc private func segmentChanged() {
        selectedSegment = segmented.selectedSegmentIndex
        updateRightNavButtons()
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
                    if ov.counts.sideQuestions == 0 && (self.navigationController?.viewControllers.count ?? 1) <= 1 {
                        if ov.counts.subagents > 0 {
                            self.segmented.selectedSegmentIndex = 1
                            self.selectedSegment = 1
                            self.updateRightNavButtons()
                        } else if ov.counts.artifacts > 0 {
                            self.segmented.selectedSegmentIndex = 2
                            self.selectedSegment = 2
                            self.updateRightNavButtons()
                        }
                    }
                    self.updateUI()
                    if let targetId = self.pendingTargetConversationId?.trimmingCharacters(in: .whitespacesAndNewlines),
                       !targetId.isEmpty {
                        self.pendingTargetConversationId = nil
                        if let sa = ov.subagents.first(where: { $0.id.caseInsensitiveCompare(targetId) == .orderedSame }) {
                            let vc = AgyTranscriptDetailViewController(sessionId: self.sessionId, targetId: sa.id, targetKind: "subagent", title: sa.title)
                            self.navigationController?.pushViewController(vc, animated: true)
                        } else if let sq = ov.sideQuestions.first(where: { $0.id.caseInsensitiveCompare(targetId) == .orderedSame }) {
                            let vc = AgyTranscriptDetailViewController(sessionId: self.sessionId, targetId: sq.id, targetKind: "side_question", title: sq.title)
                            self.navigationController?.pushViewController(vc, animated: true)
                        } else {
                            let vc = AgyTranscriptDetailViewController(sessionId: self.sessionId, targetId: targetId, targetKind: "subagent", title: "Sub-agent (\(targetId.prefix(8)))")
                            self.navigationController?.pushViewController(vc, animated: true)
                        }
                    }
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

// MARK: - New Side Chat Composer (with Optional Quoted Text Card)

private final class AgyStartSideChatViewController: UIViewController, UITextViewDelegate {
    private let sessionId: String
    private let quotedText: String?
    private let onCreated: (AgyCreateSideChatResponse) -> Void

    private let quoteCard = UIView()
    private let quoteRail = UIView()
    private let quoteLabel = UILabel()
    private let inputCard = UIView()
    private let textView = UITextView()
    private let placeholderLabel = UILabel()
    private let errorLabel = UILabel()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private var sendBarItem: UIBarButtonItem!
    private var isSubmitting = false

    init(
        sessionId: String,
        quotedText: String?,
        onCreated: @escaping (AgyCreateSideChatResponse) -> Void
    ) {
        self.sessionId = sessionId
        let trimmed = quotedText?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.quotedText = (trimmed?.isEmpty == false) ? trimmed : nil
        self.onCreated = onCreated
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = PierTheme.canvasBase
        navigationItem.title = "开启 Side Chat"
        sendBarItem = UIBarButtonItem(title: "发送", style: .done, target: self, action: #selector(didTapSubmit))
        sendBarItem.isEnabled = false
        navigationItem.rightBarButtonItem = sendBarItem

        let vStack = UIStackView()
        vStack.axis = .vertical
        vStack.spacing = 12
        vStack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(vStack)

        if let q = quotedText {
            quoteCard.backgroundColor = PierTheme.cardElevatedFill
            quoteCard.layer.cornerRadius = 12
            quoteCard.layer.cornerCurve = .continuous
            quoteCard.layer.borderWidth = 0.5
            quoteCard.layer.borderColor = PierTheme.hairlineSeparator.cgColor
            quoteCard.translatesAutoresizingMaskIntoConstraints = false

            quoteRail.backgroundColor = PierTheme.accent
            quoteRail.layer.cornerRadius = 1.5
            quoteRail.translatesAutoresizingMaskIntoConstraints = false
            quoteCard.addSubview(quoteRail)

            quoteLabel.font = .systemFont(ofSize: 13)
            quoteLabel.textColor = PierTheme.textSecondary
            quoteLabel.numberOfLines = 5
            quoteLabel.lineBreakMode = .byTruncatingTail
            quoteLabel.text = q
            quoteLabel.translatesAutoresizingMaskIntoConstraints = false
            quoteCard.addSubview(quoteLabel)

            NSLayoutConstraint.activate([
                quoteRail.leadingAnchor.constraint(equalTo: quoteCard.leadingAnchor, constant: 11),
                quoteRail.topAnchor.constraint(equalTo: quoteCard.topAnchor, constant: 10),
                quoteRail.bottomAnchor.constraint(equalTo: quoteCard.bottomAnchor, constant: -10),
                quoteRail.widthAnchor.constraint(equalToConstant: 3),

                quoteLabel.leadingAnchor.constraint(equalTo: quoteRail.trailingAnchor, constant: 9),
                quoteLabel.trailingAnchor.constraint(equalTo: quoteCard.trailingAnchor, constant: -12),
                quoteLabel.topAnchor.constraint(equalTo: quoteCard.topAnchor, constant: 9),
                quoteLabel.bottomAnchor.constraint(equalTo: quoteCard.bottomAnchor, constant: -9)
            ])
            vStack.addArrangedSubview(quoteCard)
        }

        inputCard.backgroundColor = PierTheme.cardElevatedFill
        inputCard.layer.cornerRadius = 14
        inputCard.layer.cornerCurve = .continuous
        inputCard.layer.borderWidth = 0.5
        inputCard.layer.borderColor = PierTheme.hairlineSeparator.cgColor
        inputCard.translatesAutoresizingMaskIntoConstraints = false

        textView.backgroundColor = .clear
        textView.font = .systemFont(ofSize: 15.5)
        textView.textColor = PierTheme.textPrimary
        textView.delegate = self
        textView.textContainerInset = UIEdgeInsets(top: 12, left: 10, bottom: 12, right: 10)
        textView.translatesAutoresizingMaskIntoConstraints = false
        inputCard.addSubview(textView)

        placeholderLabel.text = "输入要在 Side Chat 中提问的内容（不打断主会话）…"
        placeholderLabel.font = .systemFont(ofSize: 15)
        placeholderLabel.textColor = PierTheme.textTertiary
        placeholderLabel.numberOfLines = 2
        placeholderLabel.translatesAutoresizingMaskIntoConstraints = false
        inputCard.addSubview(placeholderLabel)

        NSLayoutConstraint.activate([
            inputCard.heightAnchor.constraint(equalToConstant: 140),
            textView.topAnchor.constraint(equalTo: inputCard.topAnchor),
            textView.bottomAnchor.constraint(equalTo: inputCard.bottomAnchor),
            textView.leadingAnchor.constraint(equalTo: inputCard.leadingAnchor),
            textView.trailingAnchor.constraint(equalTo: inputCard.trailingAnchor),

            placeholderLabel.topAnchor.constraint(equalTo: inputCard.topAnchor, constant: 12),
            placeholderLabel.leadingAnchor.constraint(equalTo: inputCard.leadingAnchor, constant: 15),
            placeholderLabel.trailingAnchor.constraint(equalTo: inputCard.trailingAnchor, constant: -15)
        ])
        vStack.addArrangedSubview(inputCard)

        errorLabel.font = .systemFont(ofSize: 12.5)
        errorLabel.textColor = PierTheme.dangerRed
        errorLabel.numberOfLines = 0
        errorLabel.isHidden = true
        vStack.addArrangedSubview(errorLabel)

        spinner.hidesWhenStopped = true
        spinner.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(spinner)

        NSLayoutConstraint.activate([
            vStack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 14),
            vStack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            vStack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),

            spinner.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            spinner.topAnchor.constraint(equalTo: vStack.bottomAnchor, constant: 18)
        ])
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if !isSubmitting {
            textView.becomeFirstResponder()
        }
    }

    func textViewDidChange(_ textView: UITextView) {
        let trimmed = (textView.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        placeholderLabel.isHidden = !textView.text.isEmpty
        sendBarItem.isEnabled = !trimmed.isEmpty && !isSubmitting
    }

    @objc private func didTapSubmit() {
        let question = (textView.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, !isSubmitting else { return }

        isSubmitting = true
        errorLabel.isHidden = true
        textView.isEditable = false
        sendBarItem.isEnabled = false
        spinner.startAnimating()

        Task {
            do {
                let res = try await PierAPIClient.shared.createAgySideChat(
                    sessionId: sessionId,
                    quotedText: quotedText,
                    text: question
                )
                await MainActor.run {
                    self.spinner.stopAnimating()
                    self.isSubmitting = false
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    self.onCreated(res)
                }
            } catch {
                await MainActor.run {
                    self.spinner.stopAnimating()
                    self.isSubmitting = false
                    self.textView.isEditable = true
                    self.sendBarItem.isEnabled = true
                    self.errorLabel.text = "创建失败：\(error.localizedDescription)"
                    self.errorLabel.isHidden = false
                }
            }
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

// MARK: - Rich Markdown / Vector SVG / Code / Image Remote File & Artifact Viewer

final class AgyArtifactDetailViewController: UIViewController, WKNavigationDelegate {
    private enum Source {
        case brainArtifact(relPath: String)
        case sessionFile(path: String, baseDir: String?, fragment: String?)
    }

    private let sessionId: String
    private let source: Source
    private let showsRootCloseButton: Bool
    private var loaded: AgyArtifactContentResponse?
    private var showRaw = false

    private lazy var webView: WKWebView = {
        let cfg = WKWebViewConfiguration()
        let wv = WKWebView(frame: .zero, configuration: cfg)
        wv.isOpaque = false
        wv.backgroundColor = .clear
        wv.scrollView.backgroundColor = .clear
        wv.navigationDelegate = self
        return wv
    }()
    private let rawTextView = UITextView()
    private let spinner = UIActivityIndicatorView(style: .medium)

    init(sessionId: String, relPath: String, title: String) {
        self.sessionId = sessionId
        self.source = .brainArtifact(relPath: relPath)
        self.showsRootCloseButton = false
        super.init(nibName: nil, bundle: nil)
        self.navigationItem.title = title
    }

    init(sessionId: String, filePath: String, baseDir: String? = nil, fragment: String? = nil, showsCloseButton: Bool = false) {
        self.sessionId = sessionId
        self.source = .sessionFile(path: filePath, baseDir: baseDir, fragment: fragment)
        self.showsRootCloseButton = showsCloseButton
        super.init(nibName: nil, bundle: nil)
        self.navigationItem.title = Self.displayName(for: filePath)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private static func displayName(for raw: String) -> String {
        var cleaned = raw
        if let h = cleaned.firstIndex(of: "#") { cleaned = String(cleaned[..<h]) }
        if let q = cleaned.firstIndex(of: "?") { cleaned = String(cleaned[..<q]) }
        if let u = URL(string: cleaned), u.isFileURL, !u.lastPathComponent.isEmpty {
            return u.lastPathComponent
        }
        let decoded = cleaned.removingPercentEncoding ?? cleaned
        let last = (decoded as NSString).lastPathComponent
        return last.isEmpty ? decoded : last
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = PierTheme.canvasBase
        if showsRootCloseButton {
            navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .close, target: self, action: #selector(didCloseModal))
        }

        webView.isHidden = true
        webView.translatesAutoresizingMaskIntoConstraints = false

        rawTextView.isEditable = false
        rawTextView.backgroundColor = .clear
        rawTextView.font = .monospacedSystemFont(ofSize: 12.5, weight: .regular)
        rawTextView.textColor = PierTheme.textPrimary
        rawTextView.textContainerInset = UIEdgeInsets(top: 14, left: 14, bottom: 24, right: 14)
        rawTextView.isHidden = true
        rawTextView.translatesAutoresizingMaskIntoConstraints = false

        spinner.hidesWhenStopped = true
        spinner.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(webView)
        view.addSubview(rawTextView)
        view.addSubview(spinner)

        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            rawTextView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            rawTextView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            rawTextView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            rawTextView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            spinner.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        ])

        loadArtifact()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection), loaded != nil {
            renderArtifact()
        }
    }

    @objc private func didCloseModal() {
        dismiss(animated: true)
    }

    private func loadArtifact() {
        spinner.startAnimating()
        Task {
            do {
                let art: AgyArtifactContentResponse
                switch source {
                case .brainArtifact(let relPath):
                    art = try await PierAPIClient.shared.agyPanelArtifact(sessionId: sessionId, relPath: relPath)
                case .sessionFile(let path, let baseDir, _):
                    art = try await PierAPIClient.shared.agyPanelReadFile(sessionId: sessionId, path: path, baseDir: baseDir)
                }
                await MainActor.run {
                    self.spinner.stopAnimating()
                    self.loaded = art
                    self.navigationItem.title = art.name
                    self.rebuildRightBarButtons()
                    self.renderArtifact()
                }
            } catch {
                await MainActor.run {
                    self.spinner.stopAnimating()
                    self.webView.isHidden = true
                    self.rawTextView.isHidden = false
                    self.rawTextView.text = "加载失败：\(error.localizedDescription)"
                }
            }
        }
    }

    private func rebuildRightBarButtons() {
        guard let art = loaded else { return }
        var items: [UIBarButtonItem] = [
            UIBarButtonItem(image: UIImage(systemName: "doc.on.doc"), style: .plain, target: self, action: #selector(didTapCopy))
        ]
        if art.kind == "markdown" || art.kind == "svg" {
            items.append(
                UIBarButtonItem(title: showRaw ? "渲染" : "源码", style: .plain, target: self, action: #selector(toggleRaw))
            )
        }
        navigationItem.rightBarButtonItems = items
    }

    @objc private func didTapCopy() {
        guard let art = loaded, !art.content.isEmpty else { return }
        if art.kind == "image", art.encoding == "base64",
           let data = Data(base64Encoded: art.content),
           let img = UIImage(data: data) {
            UIPasteboard.general.image = img
        } else {
            UIPasteboard.general.string = art.content
        }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    @objc private func toggleRaw() {
        showRaw.toggle()
        rebuildRightBarButtons()
        renderArtifact()
    }

    private func renderArtifact() {
        guard let art = loaded else { return }
        let isDark = (traitCollection.userInterfaceStyle != .light)

        if !showRaw {
            if art.kind == "svg" || (art.kind == "image" && art.encoding == "base64") {
                rawTextView.isHidden = true
                webView.isHidden = false
                let html = PierDocumentHTMLBuilder.buildMediaViewerHTML(art: art, isDark: isDark)
                webView.loadHTMLString(html, baseURL: URL(string: "about:blank"))
                return
            }

            if art.kind == "pdf", art.encoding == "base64", let data = Data(base64Encoded: art.content) {
                rawTextView.isHidden = true
                webView.isHidden = false
                webView.load(data, mimeType: "application/pdf", characterEncodingName: "utf-8", baseURL: URL(string: "about:blank")!)
                return
            }

            if art.kind == "markdown" {
                rawTextView.isHidden = true
                webView.isHidden = false
                let html = PierDocumentHTMLBuilder.buildMarkdownHTML(art: art, isDark: isDark, baseFontSize: 15.0)
                webView.loadHTMLString(html, baseURL: URL(string: "about:blank"))
                return
            }
        }

        if art.encoding == "utf8", !art.content.isEmpty {
            rawTextView.isHidden = true
            webView.isHidden = false
            let lineRange: (start: Int, end: Int)?
            if case .sessionFile(_, _, let frag) = source {
                lineRange = AgyArtifactContentResponse.parseLineFragment(frag)
            } else {
                lineRange = nil
            }
            let html = PierDocumentHTMLBuilder.buildCodeViewerHTML(
                art: art,
                lineRange: lineRange,
                isDark: isDark,
                codeFontSize: 12.5
            )
            webView.loadHTMLString(html, baseURL: URL(string: "about:blank"))
            return
        }

        webView.isHidden = true
        rawTextView.isHidden = false
        rawTextView.text = "不支持预览的二进制文件（\(art.mimeType)）"
    }

    private func scrollRawText(toLine targetLine: Int) {
        let ns = rawTextView.text as NSString
        guard ns.length > 0 else { return }
        var cur = 1
        var idx = 0
        while idx < ns.length {
            let r = ns.lineRange(for: NSRange(location: idx, length: 0))
            if cur == targetLine {
                rawTextView.scrollRangeToVisible(r)
                break
            }
            idx = r.location + r.length
            cur += 1
        }
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.cancel)
            return
        }
        let scheme = url.scheme?.lowercased() ?? ""
        if scheme == "about" || scheme == "data" {
            decisionHandler(.allow)
            return
        }
        if scheme == "pierfile" {
            if let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
               let pathVal = comps.queryItems?.first(where: { $0.name == "path" })?.value,
               !pathVal.isEmpty {
                let nextVC = AgyArtifactDetailViewController(sessionId: sessionId, filePath: pathVal, baseDir: loaded?.dirPath, fragment: url.fragment)
                navigationController?.pushViewController(nextVC, animated: true)
            }
            decisionHandler(.cancel)
            return
        }
        if url.isFileURL || scheme == "file" {
            let nextVC = AgyArtifactDetailViewController(sessionId: sessionId, filePath: url.absoluteString, baseDir: loaded?.dirPath, fragment: url.fragment)
            navigationController?.pushViewController(nextVC, animated: true)
            decisionHandler(.cancel)
            return
        }
        if scheme == "http" || scheme == "https" {
            UIApplication.shared.open(url)
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.cancel)
    }
}
