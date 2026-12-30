import UIKit
import PhotosUI

final class SessionDetailViewController: UIViewController, PierSelectionContextProviding {
    private enum RowItem {
        case message(PierMessage)
        case workGroup(id: String, steps: [PierMessage], isRunning: Bool, timing: PierWorkGroupTiming)
        case diffSummary(id: String, changes: [PierFileChange])
        case approval(PierApproval)
        case creatingStatus(isError: Bool, title: String, subtitle: String?)
    }

    private var session: PierSession
    private var knownSessions: [PierSession]
    private var detail: PierSessionDetail?
    private var messages: [PierMessage] = []
    private var historyBeforeCursor: String?
    private var liveMessages: [PierLiveMessage] = []
    private var approvals: [PierApproval] = []
    private var rows: [RowItem] = []

    // Optimistic session creation & message sending state
    private var pendingCreation: PendingSessionCreation?
    private var isCreatingSession = false
    private var creationError: String?
    private var isAwaitingFirstReply = false
    private var optimisticUserMessage: PierMessage?
    private var preSendMessageCount = 0
    private var pendingModelDisplayName: String?
    private var pendingEffortDisplayName: String?
    private var postCreatePollTask: Task<Void, Never>?

    private var expandedToolIds = Set<String>()
    private var toolBodies: [String: PierToolBodyResponse] = [:]
    private var loadingToolIds = Set<String>()
    private var submittingApprovalKeys = Set<String>()
    private var permissionModes: [PierPermissionMode] = []
    private var currentPermissionMode: String?
    private var availableModels: [PierModelOption] = []
    private var selectedModelId: String?
    private var selectedEffort: String?
    private var userDidPickModel = false
    private var isEffortProvisionalDefault = false
    private let imageCache = NSCache<NSString, UIImage>()

    private let backdrop = PierBackdropView()
    private let stickyApprovalBanner = GlassCardView(style: .warning, cornerRadius: 16)
    private let stickyBannerLabel = UILabel()
    private let tableView = UITableView(frame: .zero, style: .plain)
    private let refreshControl = UIRefreshControl()
    private let jumpToBottomButton = UIButton(type: .system)
    private let composerBar = ComposerBarView()

    private var composerBottomConstraint: NSLayoutConstraint!
    private var currentKeyboardOverlap: CGFloat = 0

    private var sseClient: PierSSEClient?
    private var liveDebounce: DispatchWorkItem?
    private var detailDebounce: DispatchWorkItem?
    private var isNearBottom = true

    init(session: PierSession, knownSessions: [PierSession]) {
        self.session = session
        self.knownSessions = knownSessions
        let remembered = NodeStore.shared.rememberedSessionSelection(forSessionId: session.id)
        self.selectedModelId = session.model ?? remembered?.model
        self.selectedEffort = session.effort ?? remembered?.effort
        self.pendingModelDisplayName = remembered?.modelDisplayName
        self.pendingEffortDisplayName = PierModelEffort.displayLabel(for: self.selectedEffort) ?? remembered?.effortDisplayName
        super.init(nibName: nil, bundle: nil)
    }

    init(pendingCreation: PendingSessionCreation, knownSessions: [PierSession]) {
        let nowIso = ISO8601DateFormatter().string(from: Date())
        self.session = PierSession(
            id: "pending-\(UUID().uuidString)",
            nativeId: nil,
            agent: pendingCreation.agent,
            title: pendingCreation.displayTitle,
            customTitle: nil,
            cwd: pendingCreation.cwd,
            updatedAt: nowIso,
            createdAt: nowIso,
            archived: false,
            visibility: nil,
            pierMcp: nil,
            device: nil,
            activity: PierActivity(state: "running", since: nowIso, waiting: nil),
            preview: pendingCreation.prompt,
            summary: nil,
            lastMessageText: pendingCreation.prompt,
            recencyAt: nowIso,
            lastCompletedAt: nil,
            provider: pendingCreation.provider,
            model: pendingCreation.model,
            effort: pendingCreation.effort
        )
        self.knownSessions = knownSessions
        self.pendingCreation = pendingCreation
        self.isCreatingSession = true
        self.selectedModelId = pendingCreation.model
        self.selectedEffort = pendingCreation.effort
        self.pendingModelDisplayName = pendingCreation.modelDisplayName
        self.pendingEffortDisplayName = pendingCreation.effortDisplayName
        self.optimisticUserMessage = PierMessage(
            id: "optimistic-\(UUID().uuidString)",
            turnId: nil,
            sourceMessageId: nil,
            role: "user",
            phase: nil,
            at: nowIso,
            text: pendingCreation.prompt,
            presentation: nil,
            provisional: true,
            streamInterrupted: nil
        )
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.largeTitleDisplayMode = .never
        setupNavBar()
        setupUI()
        setupKeyboardObservers()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleOpenFileLinkNotification(_:)),
            name: .pierOpenFileLinkRequested,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleOpenConversationLinkNotification(_:)),
            name: .pierOpenConversationLinkRequested,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleQuoteSelectionNotification(_:)),
            name: .pierQuoteSelectionRequested,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleStartSideChatSelectionNotification(_:)),
            name: .pierStartSideChatRequested,
            object: nil
        )
        if pendingCreation != nil {
            refreshModelChip()
            composerBar.setBusy(true)
            rebuildRowsAndReload(scrollToBottom: true)
            startPendingSessionCreation()
        } else {
            setupSSE()
            loadInitialData()
        }
    }

    @objc private func handleOpenFileLinkNotification(_ note: Notification) {
        guard viewIfLoaded?.window != nil, !session.id.hasPrefix("pending-") else { return }
        let rawURL = (note.userInfo?["url"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let rawPath = (note.userInfo?["path"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let fragment = (note.userInfo?["fragment"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let target = !rawURL.isEmpty ? rawURL : rawPath
        guard !target.isEmpty else { return }

        let vc = AgyArtifactDetailViewController(
            sessionId: session.id,
            filePath: target,
            baseDir: nil,
            fragment: fragment,
            showsCloseButton: true
        )
        let nav = UINavigationController(rootViewController: vc)
        if let sheet = nav.sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.selectedDetentIdentifier = .large
            sheet.prefersGrabberVisible = true
        }
        topMostPresenter.present(nav, animated: true)
    }

    @objc private func handleOpenConversationLinkNotification(_ note: Notification) {
        guard viewIfLoaded?.window != nil, !session.id.hasPrefix("pending-") else { return }
        guard let convId = (note.userInfo?["conversationId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !convId.isEmpty else { return }
        if let match = knownSessions.first(where: { $0.id == convId || $0.nativeId?.caseInsensitiveCompare(convId) == .orderedSame }) {
            let detailVC = SessionDetailViewController(session: match, knownSessions: knownSessions)
            navigationController?.pushViewController(detailVC, animated: true)
            return
        }
        let panel = AgyPanelSheetViewController(
            sessionId: session.id,
            sessionTitle: session.displayTitle,
            initialConversationTargetId: convId
        )
        let nav = UINavigationController(rootViewController: panel)
        if let sheet = nav.sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.selectedDetentIdentifier = .large
            sheet.prefersGrabberVisible = true
        }
        topMostPresenter.present(nav, animated: true)
    }

    @objc private func handleQuoteSelectionNotification(_ note: Notification) {
        guard viewIfLoaded?.window != nil else { return }
        if let srcView = note.object as? UIView, !srcView.isDescendant(of: view) {
            return
        }
        guard let txt = (note.userInfo?["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !txt.isEmpty else { return }
        composerBar.setQuote(txt, focusInput: true)
    }

    @objc private func handleStartSideChatSelectionNotification(_ note: Notification) {
        guard viewIfLoaded?.window != nil, !session.id.hasPrefix("pending-") else { return }
        if let srcView = note.object as? UIView, !srcView.isDescendant(of: view) {
            return
        }
        guard let txt = (note.userInfo?["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !txt.isEmpty else { return }
        guard canStartSideChatFromSelection else {
            composerBar.setQuote(txt, focusInput: true)
            return
        }
        let panel = AgyPanelSheetViewController(
            sessionId: session.id,
            sessionTitle: session.displayTitle,
            startSideChatWithQuote: txt
        )
        let nav = UINavigationController(rootViewController: panel)
        if let sheet = nav.sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.selectedDetentIdentifier = .large
            sheet.prefersGrabberVisible = true
        }
        topMostPresenter.present(nav, animated: true)
    }

    private var topMostPresenter: UIViewController {
        var top: UIViewController = self
        while let next = top.presentedViewController, !next.isBeingDismissed {
            top = next
        }
        return top
    }

    var canQuoteSelection: Bool {
        !isCreatingSession && pendingCreation == nil
    }

    var canStartSideChatFromSelection: Bool {
        guard !session.id.hasPrefix("pending-") else { return false }
        let lower = (session.agent ?? "").lowercased()
        return lower.contains("agy") || lower.contains("antigravity")
    }

    deinit {
        postCreatePollTask?.cancel()
        sseClient?.stop()
        NotificationCenter.default.removeObserver(self)
    }

    private func setupNavBar() {
        navigationItem.titleView = nil

        let dynamicMenu = UIMenu(children: [
            UIDeferredMenuElement.uncached { [weak self] completion in
                guard let self else {
                    completion([])
                    return
                }
                var actions: [UIAction] = []
                if !self.session.id.hasPrefix("pending-") {
                    let isPinned = NodeStore.shared.isSessionPinned(self.session.id)
                    actions.append(
                        UIAction(
                            title: isPinned ? "取消置顶会话" : "置顶会话",
                            image: UIImage(systemName: isPinned ? "pin.slash" : "pin")
                        ) { [weak self] _ in
                            guard let self else { return }
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            NodeStore.shared.toggleSessionPinned(self.session.id)
                        }
                    )
                }
                let agentLower = (self.session.agent ?? "").lowercased()
                if agentLower.contains("agy") || agentLower.contains("antigravity") {
                    actions.append(
                        UIAction(title: "Agy 面板（Side Chat / Sub / 文档）", image: UIImage(systemName: "sidebar.right")) { [weak self] _ in
                            guard let self else { return }
                            let vc = AgyPanelSheetViewController(sessionId: self.session.id, sessionTitle: self.session.displayTitle)
                            self.present(UINavigationController(rootViewController: vc), animated: true)
                        }
                    )
                }
                actions.append(contentsOf: [
                    UIAction(title: "刷新会话", image: UIImage(systemName: "arrow.clockwise")) { [weak self] _ in
                        self?.loadDetail(scrollToBottom: false)
                    },
                    UIAction(title: "加载更早历史", image: UIImage(systemName: "clock.arrow.circlepath")) { [weak self] _ in
                        self?.loadOlderHistory()
                    },
                    UIAction(title: "调整权限模式", image: UIImage(systemName: "shield")) { [weak self] _ in
                        self?.openPermissionPicker()
                    },
                    UIAction(title: "重命名会话", image: UIImage(systemName: "pencil")) { [weak self] _ in
                        self?.promptRename()
                    },
                    UIAction(title: "复制会话 ID", image: UIImage(systemName: "doc.on.doc")) { [weak self] _ in
                        UIPasteboard.general.string = self?.session.id
                    }
                ])
                completion(actions)
            }
        ])
        navigationItem.rightBarButtonItem = UIBarButtonItem(image: UIImage(systemName: "ellipsis"), menu: dynamicMenu)
        updateNavTitle()
    }

    private func updateNavTitle() {
        navigationItem.title = session.displayTitle
        let brand = PierTheme.brandLabel(for: session.agent)
        composerBar.setPlaceholder("发消息给 \(brand)…")

        let stateText: String
        if isCreatingSession {
            stateText = "启动中…"
        } else if creationError != nil {
            stateText = "创建失败"
        } else {
            switch session.activity?.normalizedState ?? "idle" {
            case "running": stateText = "进行中"
            case "waiting-approval": stateText = "等待审批"
            case "waiting-input": stateText = "等待输入"
            default: stateText = isAwaitingFirstReply ? "进行中" : ""
            }
        }

        var parts = [brand]
        if let mid = selectedModelId, !mid.isEmpty {
            if let m = availableModels.first(where: { $0.id == mid }) {
                parts.append(m.displayName)
            } else if let pendingName = pendingModelDisplayName, !pendingName.isEmpty {
                parts.append(pendingName)
            } else {
                parts.append(mid)
            }
        }
        if !stateText.isEmpty {
            parts.append(stateText)
        }
        navigationItem.subtitle = parts.joined(separator: " · ")
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        syncBottomInsets()
    }

    private func syncBottomInsets() {
        let dockH = max(composerBar.bounds.height, 92)
        let targetInset = dockH + currentKeyboardOverlap + 10
        if abs(tableView.contentInset.bottom - targetInset) > 1 {
            tableView.contentInset.bottom = targetInset
            tableView.verticalScrollIndicatorInsets.bottom = dockH + currentKeyboardOverlap
        }
    }

    private func setupUI() {
        view.addSubview(backdrop)
        backdrop.translatesAutoresizingMaskIntoConstraints = false

        // Sticky approval quick banner
        stickyApprovalBanner.isHidden = true
        stickyApprovalBanner.translatesAutoresizingMaskIntoConstraints = false
        stickyBannerLabel.font = .systemFont(ofSize: 12.5, weight: .semibold)
        stickyBannerLabel.textColor = PierTheme.approvalAmber
        let jumpBtn = UIButton(type: .system)
        var jCfg = UIButton.Configuration.prominentGlass()
        jCfg.title = "去处理"
        jCfg.baseBackgroundColor = PierTheme.approvalAmber
        jCfg.baseForegroundColor = .white
        jCfg.cornerStyle = .capsule
        jCfg.contentInsets = NSDirectionalEdgeInsets(top: 5, leading: 11, bottom: 5, trailing: 11)
        jumpBtn.configuration = jCfg
        jumpBtn.addTarget(self, action: #selector(scrollToBottomAnimated), for: .touchUpInside)

        let bannerRow = UIStackView(arrangedSubviews: [stickyBannerLabel, UIView(), jumpBtn])
        bannerRow.axis = .horizontal
        bannerRow.alignment = .center
        bannerRow.spacing = 8
        bannerRow.translatesAutoresizingMaskIntoConstraints = false
        stickyApprovalBanner.addSubview(bannerRow)
        view.addSubview(stickyApprovalBanner)

        // Extend table edge-to-edge behind BOTH the floating Liquid Glass nav bubbles (soft scroll-edge fade!)
        // and the floating Liquid Glass composer dock at the bottom.
        tableView.backgroundColor = .clear
        tableView.separatorStyle = .none
        tableView.dataSource = self
        tableView.delegate = self
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 76
        tableView.keyboardDismissMode = .interactive
        tableView.contentInset = UIEdgeInsets(top: 8, left: 0, bottom: 84, right: 0)
        tableView.verticalScrollIndicatorInsets = UIEdgeInsets(top: 0, left: 0, bottom: 72, right: 0)
        tableView.topEdgeEffect.style = .soft
        tableView.bottomEdgeEffect.style = .soft
        tableView.register(UserMessageCell.self, forCellReuseIdentifier: UserMessageCell.reuseId)
        tableView.register(AssistantMessageCell.self, forCellReuseIdentifier: AssistantMessageCell.reuseId)
        tableView.register(WorkGroupCell.self, forCellReuseIdentifier: WorkGroupCell.reuseId)
        tableView.register(DiffSummaryCell.self, forCellReuseIdentifier: DiffSummaryCell.reuseId)
        tableView.register(ToolCallCell.self, forCellReuseIdentifier: ToolCallCell.reuseId)
        tableView.register(ApprovalCardCell.self, forCellReuseIdentifier: ApprovalCardCell.reuseId)
        tableView.register(QuestionCardCell.self, forCellReuseIdentifier: QuestionCardCell.reuseId)
        tableView.register(AttachmentImageCell.self, forCellReuseIdentifier: AttachmentImageCell.reuseId)
        tableView.register(CreatingStatusCell.self, forCellReuseIdentifier: CreatingStatusCell.reuseId)
        refreshControl.addTarget(self, action: #selector(didPullToRefresh), for: .valueChanged)
        tableView.refreshControl = refreshControl
        tableView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(tableView)
        view.bringSubviewToFront(stickyApprovalBanner)

        // Floating Liquid Glass "Jump to Bottom" capsule
        var fabCfg = UIButton.Configuration.glass()
        fabCfg.title = "最新"
        fabCfg.image = UIImage(systemName: "arrow.down", withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .bold))
        fabCfg.imagePadding = 5
        fabCfg.baseForegroundColor = PierTheme.textPrimary
        fabCfg.cornerStyle = .capsule
        fabCfg.contentInsets = NSDirectionalEdgeInsets(top: 7, leading: 12, bottom: 7, trailing: 12)
        fabCfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { inc in
            var out = inc
            out.font = .systemFont(ofSize: 12, weight: .semibold)
            return out
        }
        jumpToBottomButton.configuration = fabCfg
        jumpToBottomButton.alpha = 0
        jumpToBottomButton.isHidden = true
        jumpToBottomButton.addTarget(self, action: #selector(scrollToBottomAnimated), for: .touchUpInside)
        jumpToBottomButton.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(jumpToBottomButton)

        composerBar.translatesAutoresizingMaskIntoConstraints = false
        composerBar.onSend = { [weak self] text in self?.sendMessage(text: text) }
        composerBar.onInterrupt = { [weak self] in self?.interruptActiveTurn() }
        composerBar.onTapMention = { [weak self] in self?.openMentionPicker() }
        composerBar.onTapImage = { [weak self] in self?.openImagePicker() }
        composerBar.onTapModel = { [weak self] in self?.openModelPicker() }
        composerBar.onHeightDidChange = { [weak self] in
            self?.view.layoutIfNeeded()
            self?.syncBottomInsets()
        }
        view.addSubview(composerBar)

        composerBottomConstraint = composerBar.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor)

        NSLayoutConstraint.activate([
            backdrop.topAnchor.constraint(equalTo: view.topAnchor),
            backdrop.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            backdrop.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            stickyApprovalBanner.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 6),
            stickyApprovalBanner.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            stickyApprovalBanner.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),

            bannerRow.topAnchor.constraint(equalTo: stickyApprovalBanner.glassContentView.topAnchor, constant: 8),
            bannerRow.bottomAnchor.constraint(equalTo: stickyApprovalBanner.glassContentView.bottomAnchor, constant: -8),
            bannerRow.leadingAnchor.constraint(equalTo: stickyApprovalBanner.glassContentView.leadingAnchor, constant: 12),
            bannerRow.trailingAnchor.constraint(equalTo: stickyApprovalBanner.glassContentView.trailingAnchor, constant: -10),

            tableView.topAnchor.constraint(equalTo: view.topAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            jumpToBottomButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            jumpToBottomButton.bottomAnchor.constraint(equalTo: composerBar.topAnchor, constant: -10),

            composerBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            composerBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            composerBottomConstraint
        ])
    }

    private func setupKeyboardObservers() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleKeyboard(_:)),
            name: UIResponder.keyboardWillChangeFrameNotification,
            object: nil
        )
    }

    @objc private func handleKeyboard(_ note: Notification) {
        guard let info = note.userInfo,
              let endFrame = (info[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue,
              let duration = info[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double else { return }

        let converted = view.convert(endFrame, from: nil)
        let overlap = max(0, view.bounds.maxY - converted.minY - view.safeAreaInsets.bottom)
        currentKeyboardOverlap = overlap
        composerBottomConstraint.constant = -overlap
        syncBottomInsets()

        UIView.animate(withDuration: duration) {
            self.view.layoutIfNeeded()
        }
        if overlap > 0 && isNearBottom {
            scrollToBottom(animated: false)
        }
    }

    private func setupSSE() {
        let client = PierSSEClient(sessionId: session.id)
        client.onPierEvent = { [weak self] ev in
            guard let self = self else { return }
            if let sid = ev.sessionId, sid != self.session.id { return }
            if ev.type == "message.delta" || ev.type == "message.started" || ev.type == "message.completed" {
                self.scheduleLivePoll()
            } else {
                self.scheduleDetailReload()
            }
        }
        client.onReady = { [weak self] isReset in
            if isReset { self?.scheduleDetailReload() }
        }
        sseClient = client
        client.start()
    }

    private func scheduleLivePoll() {
        liveDebounce?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.fetchLive() }
        liveDebounce = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: work)
    }

    private func scheduleDetailReload() {
        detailDebounce?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.loadDetail(scrollToBottom: false) }
        detailDebounce = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: work)
    }

    private func loadInitialData() {
        loadDetail(scrollToBottom: true)
        loadPermissionModes()
        loadReplyModels()
        if knownSessions.isEmpty {
            Task {
                if let list = try? await PierAPIClient.shared.listSessions() {
                    await MainActor.run { self.knownSessions = list }
                }
            }
        }
    }

    @objc private func didPullToRefresh() {
        if historyBeforeCursor != nil {
            loadOlderHistory()
        } else {
            loadDetail(scrollToBottom: false)
        }
    }

    private func startPendingSessionCreation() {
        guard let pending = pendingCreation else { return }
        isCreatingSession = true
        creationError = nil
        composerBar.setBusy(true)
        updateNavTitle()
        rebuildRowsAndReload(scrollToBottom: true)

        Task {
            do {
                let res = try await PierAPIClient.shared.createSession(
                    agent: pending.agent,
                    cwd: pending.cwd,
                    text: pending.prompt,
                    title: pending.title,
                    settings: pending.settings.isEmpty ? nil : pending.settings
                )
                await MainActor.run {
                    NotificationCenter.default.post(name: .pierSessionsShouldRefresh, object: nil)
                }
                await MainActor.run { [weak self] in
                    guard let self = self else { return }
                    guard let sid = res.resolvedSessionId, !sid.isEmpty else {
                        self.isCreatingSession = false
                        self.creationError = "会话已提交，但未返回会话 ID，请返回会话列表下拉刷新。"
                        self.composerBar.setBusy(false)
                        self.updateNavTitle()
                        self.rebuildRowsAndReload(scrollToBottom: true)
                        return
                    }
                    NodeStore.shared.rememberSessionSelection(
                        sessionId: sid,
                        provider: pending.provider,
                        model: pending.model,
                        modelDisplayName: pending.modelDisplayName,
                        effort: pending.effort,
                        effortDisplayName: pending.effortDisplayName,
                        clearEffort: pending.effort == nil
                    )

                    self.session = PierSession(
                        id: sid,
                        nativeId: nil,
                        agent: pending.agent,
                        title: pending.displayTitle,
                        customTitle: nil,
                        cwd: pending.cwd,
                        updatedAt: self.session.updatedAt,
                        createdAt: self.session.createdAt,
                        archived: false,
                        visibility: nil,
                        pierMcp: nil,
                        device: nil,
                        activity: PierActivity(state: "running", since: nil, waiting: nil),
                        preview: pending.prompt,
                        summary: nil,
                        lastMessageText: pending.prompt,
                        recencyAt: self.session.recencyAt,
                        lastCompletedAt: nil,
                        provider: pending.provider,
                        model: pending.model,
                        effort: pending.effort
                    )
                    self.isCreatingSession = false
                    self.creationError = nil
                    self.pendingCreation = nil
                    self.isAwaitingFirstReply = true
                    self.composerBar.setBusy(false)
                    self.updateNavTitle()
                    self.rebuildRowsAndReload(scrollToBottom: true)

                    self.setupSSE()
                    self.loadInitialData()
                    self.schedulePostCreateCatchupPolls()
                }
            } catch {
                await MainActor.run { [weak self] in
                    guard let self = self else { return }
                    self.isCreatingSession = false
                    self.creationError = error.localizedDescription
                    self.composerBar.setBusy(false)
                    self.updateNavTitle()
                    self.rebuildRowsAndReload(scrollToBottom: true)
                }
            }
        }
    }

    private func schedulePostCreateCatchupPolls() {
        postCreatePollTask?.cancel()
        postCreatePollTask = Task { [weak self] in
            for delayNs: UInt64 in [900_000_000, 1_800_000_000] {
                try? await Task.sleep(nanoseconds: delayNs)
                guard !Task.isCancelled else { return }
                let stillWaiting = await MainActor.run { () -> Bool in
                    guard let self = self else { return false }
                    return self.isAwaitingFirstReply && self.liveMessages.isEmpty
                }
                if !stillWaiting { return }
                await MainActor.run { [weak self] in
                    self?.loadDetail(scrollToBottom: true)
                }
            }
        }
    }

    private func loadDetail(scrollToBottom shouldScroll: Bool) {
        guard !isCreatingSession, pendingCreation == nil else {
            refreshControl.endRefreshing()
            return
        }
        let sid = session.id
        Task {
            do {
                let d = try await PierAPIClient.shared.readSession(id: sid, turns: 10)
                var fetchedApprovals: [PierApproval] = []
                if d.session.activity?.isWaitingApproval == true || d.canReview == true {
                    fetchedApprovals = (try? await PierAPIClient.shared.inspectApprovals(sessionId: sid)) ?? []
                }
                await MainActor.run {
                    self.refreshControl.endRefreshing()
                    self.detail = d
                    self.session = d.session
                    self.messages = d.messages
                    self.historyBeforeCursor = d.history?.before
                    self.liveMessages.removeAll()
                    self.approvals = fetchedApprovals

                    if let opt = self.optimisticUserMessage {
                        let optBody = PierUserQuoteParser.split(opt.safeText).body.trimmingCharacters(in: .whitespacesAndNewlines)
                        let optFull = opt.safeText.trimmingCharacters(in: .whitespacesAndNewlines)
                        let serverHasUser = d.messages.contains { msg in
                            guard msg.role == "user" else { return false }
                            let raw = msg.safeText.trimmingCharacters(in: .whitespacesAndNewlines)
                            if raw == optFull { return true }
                            if !optBody.isEmpty,
                               PierUserQuoteParser.split(raw).body.trimmingCharacters(in: .whitespacesAndNewlines) == optBody {
                                return true
                            }
                            return false
                        }
                        if serverHasUser || d.messages.count > self.preSendMessageCount {
                            self.optimisticUserMessage = nil
                        }
                    }
                    if self.isAwaitingFirstReply {
                        let hasAssistantOrWork = d.messages.count > self.preSendMessageCount
                            && d.messages.suffix(from: min(self.preSendMessageCount, d.messages.count)).contains { $0.role != "user" }
                        let serverSettled = (d.session.activity?.isRunning != true) && !d.messages.isEmpty && self.optimisticUserMessage == nil
                        if hasAssistantOrWork || serverSettled {
                            self.isAwaitingFirstReply = false
                        }
                    }

                    if let pm = d.replySelection?.permissionMode,
                       self.currentPermissionMode == nil,
                       (self.permissionModes.isEmpty || self.permissionModes.contains(where: { $0.id == pm })) {
                        self.currentPermissionMode = pm
                    }
                    let remembered = NodeStore.shared.rememberedSessionSelection(forSessionId: sid)
                    let serverModel = d.replySelection?.model ?? d.session.model ?? d.lastReplyModel
                    let serverEffort = d.replySelection?.effort ?? d.session.effort
                    if (serverModel?.isEmpty == false) || (serverEffort?.isEmpty == false) {
                        NodeStore.shared.rememberSessionSelection(
                            sessionId: sid,
                            provider: d.provider ?? d.session.provider,
                            model: serverModel,
                            effort: serverEffort
                        )
                    }
                    if !self.userDidPickModel {
                        let effectiveModel = serverModel ?? remembered?.model
                        let effectiveEffort = serverEffort ?? remembered?.effort
                        if let m = effectiveModel, !m.isEmpty {
                            self.selectedModelId = m
                        }
                        if let e = effectiveEffort, !e.isEmpty {
                            self.selectedEffort = e
                            self.pendingEffortDisplayName = PierModelEffort.displayLabel(for: e) ?? remembered?.effortDisplayName
                            self.isEffortProvisionalDefault = false
                        }
                    }
                    self.refreshModelChip()
                    self.updateNavTitle()
                    self.composerBar.setInterruptMode(d.interruptibleTurnId != nil)
                    self.rebuildRowsAndReload(scrollToBottom: shouldScroll || self.isNearBottom)
                }
                if d.session.activity?.isRunning == true {
                    self.fetchLive()
                }
            } catch {
                await MainActor.run {
                    self.refreshControl.endRefreshing()
                    if let apiErr = error as? PierAPIError, apiErr.isUnauthorized {
                        NodeStore.shared.setToken(nil)
                    } else if !self.isAwaitingFirstReply {
                        self.showToast(error.localizedDescription)
                    }
                }
            }
        }
    }

    private func loadOlderHistory() {
        guard let cursor = historyBeforeCursor, !cursor.isEmpty else {
            refreshControl.endRefreshing()
            return
        }
        let sid = session.id
        Task {
            do {
                let older = try await PierAPIClient.shared.readHistory(sessionId: sid, before: cursor, turns: 10)
                await MainActor.run {
                    self.refreshControl.endRefreshing()
                    self.historyBeforeCursor = older.history?.before
                    let existingIds = Set(self.messages.map { $0.id })
                    let prepended = older.messages.filter { !existingIds.contains($0.id) }
                    if !prepended.isEmpty {
                        self.messages = prepended + self.messages
                        self.rebuildRowsAndReload(scrollToBottom: false)
                    }
                }
            } catch {
                await MainActor.run { self.refreshControl.endRefreshing() }
            }
        }
    }

    private func fetchLive() {
        let sid = session.id
        Task {
            guard let live = try? await PierAPIClient.shared.readLive(sessionId: sid) else { return }
            await MainActor.run {
                self.liveMessages = live.messages ?? []
                self.rebuildRowsAndReload(scrollToBottom: self.isNearBottom)
            }
        }
    }

    private func loadPermissionModes() {
        let sid = session.id
        Task {
            guard let res = try? await PierAPIClient.shared.permissionModes(sessionId: sid) else { return }
            await MainActor.run {
                let modes = res.modes ?? []
                self.permissionModes = modes
                if modes.isEmpty {
                    self.currentPermissionMode = nil
                } else if let cur = res.current, modes.contains(where: { $0.id == cur }) {
                    self.currentPermissionMode = cur
                } else if let existing = self.currentPermissionMode, !modes.contains(where: { $0.id == existing }) {
                    self.currentPermissionMode = nil
                }
            }
        }
    }

    private func loadReplyModels() {
        let sid = session.id
        Task {
            guard let res = try? await PierAPIClient.shared.replyModels(sessionId: sid) else { return }
            await MainActor.run {
                self.availableModels = res.models ?? []
                if !self.userDidPickModel {
                    let remembered = NodeStore.shared.rememberedSessionSelection(forSessionId: sid)
                    let authModel = self.detail?.replySelection?.model
                        ?? self.session.model
                        ?? self.detail?.lastReplyModel
                        ?? remembered?.model
                        ?? res.current?.model
                    let authEffort = self.detail?.replySelection?.effort
                        ?? self.session.effort
                        ?? remembered?.effort
                        ?? res.current?.effort

                    if let authModel, !authModel.isEmpty {
                        self.selectedModelId = authModel
                        let matchedModel = self.availableModels.first(where: { $0.id == authModel })
                        if let authEffort, !authEffort.isEmpty {
                            self.selectedEffort = matchedModel?.resolveEffort(preferred: authEffort) ?? authEffort
                            self.pendingEffortDisplayName = PierModelEffort.displayLabel(for: self.selectedEffort)
                            self.isEffortProvisionalDefault = false
                        } else if let matchedModel, (matchedModel.efforts ?? []).isEmpty {
                            self.selectedEffort = nil
                            self.pendingEffortDisplayName = nil
                            self.isEffortProvisionalDefault = false
                        } else if self.selectedEffort == nil || self.isEffortProvisionalDefault {
                            self.selectedEffort = matchedModel?.resolveEffort(preferred: nil)
                            self.pendingEffortDisplayName = PierModelEffort.displayLabel(for: self.selectedEffort)
                            self.isEffortProvisionalDefault = true
                        }
                    } else if self.selectedModelId == nil {
                        let defModel = self.availableModels.first(where: { $0.isDefault == true }) ?? self.availableModels.first
                        self.selectedModelId = defModel?.id
                        self.selectedEffort = defModel?.resolveEffort(preferred: nil)
                        self.pendingEffortDisplayName = PierModelEffort.displayLabel(for: self.selectedEffort)
                        self.isEffortProvisionalDefault = true
                    }
                }
                self.refreshModelChip()
                self.updateNavTitle()
            }
        }
    }

    private func refreshModelChip() {
        let displayTitle: String
        if let id = selectedModelId, !id.isEmpty {
            let matchedModel = availableModels.first(where: { $0.id == id })
            let baseName = matchedModel?.displayName ?? pendingModelDisplayName ?? id
            let effLabel: String?
            if let matchedModel, (matchedModel.efforts ?? []).isEmpty {
                effLabel = nil
            } else if let eff = selectedEffort, !eff.isEmpty,
                      let match = matchedModel?.efforts?.first(where: { $0.id == eff }) {
                effLabel = match.displayName
            } else if let eff = selectedEffort, !eff.isEmpty,
                      let knownLabel = PierModelEffort.displayLabel(for: eff) {
                effLabel = knownLabel
            } else if let pendingEff = pendingEffortDisplayName, !pendingEff.isEmpty {
                effLabel = pendingEff
            } else {
                effLabel = nil
            }
            let full = effLabel.map { "\(baseName) · \($0)" } ?? baseName
            displayTitle = full.count > 22 ? String(full.prefix(21)) + "…" : full
        } else {
            displayTitle = PierTheme.brandLabel(for: session.agent)
        }

        let nativeModel = detail?.replySelection?.model ?? session.model ?? detail?.lastReplyModel
        composerBar.setModelPresentation(
            title: displayTitle,
            modelId: selectedModelId,
            sessionNativeModel: nativeModel,
            isExplicitOverride: userDidPickModel,
            agent: session.agent,
            models: availableModels,
            selectedEffort: selectedEffort,
            onSelectModel: { [weak self] m in
                guard let self else { return }
                self.userDidPickModel = true
                let nextEffort = m.resolveEffort(preferred: self.selectedEffort)
                self.selectedModelId = m.id
                self.pendingModelDisplayName = m.displayName
                self.selectedEffort = nextEffort
                self.pendingEffortDisplayName = m.efforts?.first(where: { $0.id == nextEffort })?.displayName
                    ?? PierModelEffort.displayLabel(for: nextEffort)
                self.isEffortProvisionalDefault = false
                NodeStore.shared.rememberSessionSelection(
                    sessionId: self.session.id,
                    model: m.id,
                    modelDisplayName: m.displayName,
                    effort: nextEffort,
                    effortDisplayName: self.pendingEffortDisplayName,
                    clearEffort: nextEffort == nil
                )
                self.refreshModelChip()
                self.updateNavTitle()
            },
            onResetToSessionModel: { [weak self] in
                guard let self else { return }
                self.userDidPickModel = false
                self.pendingModelDisplayName = nil
                self.pendingEffortDisplayName = nil
                self.selectedModelId = self.detail?.replySelection?.model ?? self.session.model ?? self.detail?.lastReplyModel
                self.selectedEffort = self.detail?.replySelection?.effort ?? self.session.effort
                self.isEffortProvisionalDefault = false
                self.refreshModelChip()
                self.updateNavTitle()
            },
            onSelectEffort: { [weak self] eff in
                guard let self else { return }
                self.userDidPickModel = true
                self.selectedEffort = eff
                self.isEffortProvisionalDefault = false
                self.pendingEffortDisplayName = self.availableModels.first(where: { $0.id == self.selectedModelId })?.efforts?.first(where: { $0.id == eff })?.displayName
                    ?? PierModelEffort.displayLabel(for: eff)
                NodeStore.shared.rememberSessionSelection(
                    sessionId: self.session.id,
                    model: self.selectedModelId,
                    effort: eff,
                    effortDisplayName: self.pendingEffortDisplayName
                )
                self.refreshModelChip()
                self.updateNavTitle()
            }
        )
    }

    private func refreshStepsDock() {
        var steps: [PierPlanStep] = []
        let lastTurnId = detail?.turns?.last?.id
        if let latest = detail?.latestPlan, !latest.steps.isEmpty {
            let isFromOlderTurn = (latest.turnId != nil && lastTurnId != nil && latest.turnId != lastTurnId)
            let allDone = latest.steps.allSatisfy {
                let s = $0.normalizedStatus
                return s == "completed" || s == "skipped" || s == "cancelled"
            }
            if !(isFromOlderTurn && allDone) {
                steps = latest.steps
            }
        } else if let planMsg = messages.reversed().first(where: {
            $0.presentation?.kind == "plan" && !($0.presentation?.steps ?? []).isEmpty
        }), let planSteps = planMsg.presentation?.steps {
            let isFromOlderTurn = (planMsg.turnId != nil && lastTurnId != nil && planMsg.turnId != lastTurnId)
            let allDone = planSteps.allSatisfy {
                let s = $0.normalizedStatus
                return s == "completed" || s == "skipped" || s == "cancelled"
            }
            if !(isFromOlderTurn && allDone) {
                steps = planSteps
            }
        }
        composerBar.setSteps(steps, isRunning: session.activity?.isActivelyWorking == true)
    }

    // MARK: - Work Group Folding & File-First Diff Aggregation

    private func isWorkStep(_ msg: PierMessage) -> Bool {
        guard let kind = msg.presentation?.kind else { return false }
        return kind == "reasoning" || kind == "tool" || kind == "plan"
    }

    private func rebuildRowsAndReload(scrollToBottom: Bool) {
        var merged = messages
        let existingIds = Set(merged.map { $0.id })
        let existingSourceIds = Set(merged.compactMap { $0.sourceMessageId })

        if let opt = optimisticUserMessage, !existingIds.contains(opt.id) {
            merged.append(opt)
        }

        for lm in liveMessages {
            guard let txt = lm.text, !txt.isEmpty else { continue }
            if existingIds.contains(lm.id) { continue }
            if let src = lm.sourceMessageId, existingSourceIds.contains(src) { continue }
            merged.append(PierMessage(
                id: lm.id,
                turnId: lm.turnId,
                sourceMessageId: lm.sourceMessageId,
                role: "assistant",
                phase: lm.phase,
                at: lm.at,
                text: txt,
                presentation: nil,
                provisional: true,
                streamInterrupted: lm.streamInterrupted
            ))
        }

        // Collapse consecutive reasoning / tool / plan steps into clean WorkGroup pills + aggregate File Diffs
        var nextRows: [RowItem] = []
        var workBuffer: [PierMessage] = []
        let sessionWorking = (session.activity?.isActivelyWorking == true) || isAwaitingFirstReply
        let activitySince = session.activity?.since ?? session.activity?.waiting?.first?.since
        var lastPrecedingUserAt: String?

        func flushWorkBuffer(isTrailing: Bool, followingAssistantAt: String? = nil) {
            guard !workBuffer.isEmpty else { return }
            let groupId = "wg:" + workBuffer[0].id
            let isActiveGroup = isTrailing && sessionWorking
            let timing = PierWorkGroupTiming.compute(
                steps: workBuffer,
                precedingUserAt: lastPrecedingUserAt,
                followingAssistantAt: followingAssistantAt,
                activitySince: activitySince,
                isRunning: isActiveGroup
            )
            nextRows.append(.workGroup(id: groupId, steps: workBuffer, isRunning: isActiveGroup, timing: timing))

            // Extract File-First Diff summary for this work block
            var changes: [PierFileChange] = []
            for step in workBuffer {
                if let ch = step.presentation?.changes {
                    changes.append(contentsOf: ch)
                }
            }
            if !changes.isEmpty {
                nextRows.append(.diffSummary(id: "diff:" + workBuffer[0].id, changes: changes))
            }
            workBuffer.removeAll()
            lastPrecedingUserAt = nil
        }

        for msg in merged {
            if isWorkStep(msg) {
                workBuffer.append(msg)
            } else {
                flushWorkBuffer(isTrailing: false, followingAssistantAt: msg.role != "user" ? msg.at : nil)
                nextRows.append(.message(msg))
                lastPrecedingUserAt = (msg.role == "user") ? msg.at : nil
            }
        }
        flushWorkBuffer(isTrailing: true)

        for ap in approvals {
            nextRows.append(.approval(ap))
        }

        let brand = PierTheme.brandLabel(for: session.agent)
        let modelLabel = availableModels.first(where: { $0.id == selectedModelId })?.displayName
            ?? pendingModelDisplayName
            ?? selectedModelId
        let statusSub: String? = {
            var parts: [String] = []
            if let m = modelLabel, !m.isEmpty { parts.append(m) }
            if let eff = pendingEffortDisplayName ?? selectedEffort, !eff.isEmpty { parts.append(eff) }
            return parts.isEmpty ? nil : parts.joined(separator: " · ")
        }()

        if isCreatingSession {
            nextRows.append(.creatingStatus(
                isError: false,
                title: "正在创建会话并启动 \(brand)…",
                subtitle: statusSub
            ))
        } else if let err = creationError {
            nextRows.append(.creatingStatus(
                isError: true,
                title: "创建会话失败",
                subtitle: err
            ))
        } else if isAwaitingFirstReply && liveMessages.isEmpty {
            nextRows.append(.creatingStatus(
                isError: false,
                title: "等待 \(brand) 响应…",
                subtitle: statusSub
            ))
        }

        rows = nextRows

        let hasApprovals = !approvals.isEmpty
        stickyApprovalBanner.isHidden = !hasApprovals
        stickyBannerLabel.text = "⚠ 有 \(approvals.count) 项待审批操作"
        tableView.contentInset.top = hasApprovals ? 62 : 8

        tableView.reloadData()
        refreshStepsDock()
        if scrollToBottom && !rows.isEmpty {
            DispatchQueue.main.async {
                self.scrollToBottom(animated: false)
            }
        }
    }

    @objc private func scrollToBottomAnimated() {
        scrollToBottom(animated: true)
    }

    private func scrollToBottom(animated: Bool) {
        guard !rows.isEmpty else { return }
        let idx = IndexPath(row: rows.count - 1, section: 0)
        tableView.scrollToRow(at: idx, at: .bottom, animated: animated)
        setJumpButtonVisible(false)
    }

    private func setJumpButtonVisible(_ visible: Bool) {
        if visible && jumpToBottomButton.isHidden {
            jumpToBottomButton.isHidden = false
            UIView.animate(withDuration: 0.2) { self.jumpToBottomButton.alpha = 1 }
        } else if !visible && !jumpToBottomButton.isHidden {
            UIView.animate(withDuration: 0.18, animations: {
                self.jumpToBottomButton.alpha = 0
            }, completion: { _ in
                self.jumpToBottomButton.isHidden = true
            })
        }
    }

    // MARK: - Actions

    private func sendMessage(text: String) {
        guard !isCreatingSession, pendingCreation == nil else { return }
        let images = composerBar.selectedImages.map { $0.payload }
        let mentions = composerBar.selectedMentions
        guard !text.isEmpty || !images.isEmpty || !mentions.isEmpty else { return }

        preSendMessageCount = messages.count
        if !text.isEmpty {
            optimisticUserMessage = PierMessage(
                id: "optimistic-\(UUID().uuidString)",
                turnId: nil,
                sourceMessageId: nil,
                role: "user",
                phase: nil,
                at: ISO8601DateFormatter().string(from: Date()),
                text: text,
                presentation: nil,
                provisional: true,
                streamInterrupted: nil
            )
        }
        isAwaitingFirstReply = true
        composerBar.clearDraft()
        composerBar.setBusy(true)
        isNearBottom = true
        rebuildRowsAndReload(scrollToBottom: true)

        let sid = session.id
        let steerTurnId: String? = {
            guard let t = detail?.steerableTurnId, !t.isEmpty,
                  session.activity?.isRunning == true else { return nil }
            return t
        }()
        let deliveryPayload: [String: Any]? = steerTurnId.map { ["mode": "steer", "turnId": $0] }

        let settingsPayload: [String: Any]? = {
            guard deliveryPayload == nil else { return nil }
            if let canCfg = detail?.canConfigureReply, canCfg == false { return nil }
            let agentLower = (session.agent ?? "").lowercased()
            let isAgy = agentLower.contains("agy") || agentLower.contains("antigravity")

            var out: [String: Any] = [:]
            if isAgy {
                if userDidPickModel,
                   let mid = selectedModelId, !mid.isEmpty,
                   let matched = availableModels.first(where: { $0.id == mid }) {
                    out["model"] = matched.id
                    if let eff = selectedEffort, !eff.isEmpty,
                       (matched.efforts ?? []).contains(where: { $0.id == eff }) {
                        out["effort"] = eff
                    }
                }
            } else if let mid = selectedModelId, !mid.isEmpty {
                if let matched = availableModels.first(where: { $0.id == mid }) {
                    out["model"] = matched.id
                    if (!isEffortProvisionalDefault || userDidPickModel),
                       let eff = selectedEffort, !eff.isEmpty,
                       let validEff = matched.resolveEffort(preferred: eff),
                       (matched.efforts ?? []).contains(where: { $0.id == validEff }) {
                        out["effort"] = validEff
                    }
                } else if availableModels.isEmpty && (userDidPickModel || !isEffortProvisionalDefault) {
                    out["model"] = mid
                    if let eff = selectedEffort, !eff.isEmpty {
                        out["effort"] = eff
                    }
                }
            }
            return out.isEmpty ? nil : out
        }()

        Task {
            do {
                try await PierAPIClient.shared.sendMessage(
                    sessionId: sid,
                    text: text,
                    images: images,
                    mentions: mentions,
                    settings: settingsPayload,
                    delivery: deliveryPayload
                )
                await MainActor.run {
                    self.composerBar.setBusy(false)
                    self.isNearBottom = true
                    self.loadDetail(scrollToBottom: true)
                }
            } catch {
                await MainActor.run {
                    self.optimisticUserMessage = nil
                    self.isAwaitingFirstReply = false
                    self.composerBar.setBusy(false)
                    self.rebuildRowsAndReload(scrollToBottom: false)
                    self.showToast("发送失败：\(error.localizedDescription)")
                }
            }
        }
    }

    private func interruptActiveTurn() {
        guard let turnId = detail?.interruptibleTurnId else { return }
        composerBar.setBusy(true)
        let sid = session.id
        Task {
            do {
                try await PierAPIClient.shared.interrupt(sessionId: sid, turnId: turnId)
                await MainActor.run {
                    self.composerBar.setBusy(false)
                    self.loadDetail(scrollToBottom: false)
                }
            } catch {
                await MainActor.run {
                    self.composerBar.setBusy(false)
                    self.showToast("中断失败：\(error.localizedDescription)")
                }
            }
        }
    }

    private func handleApprovalDecision(key: String, decision: String) {
        guard !submittingApprovalKeys.contains(key) else { return }
        submittingApprovalKeys.insert(key)
        tableView.reloadData()
        let sid = session.id
        Task {
            do {
                try await PierAPIClient.shared.decideApproval(sessionId: sid, key: key, decision: decision)
                await MainActor.run {
                    self.submittingApprovalKeys.remove(key)
                    self.loadDetail(scrollToBottom: true)
                }
            } catch {
                await MainActor.run {
                    self.submittingApprovalKeys.remove(key)
                    self.tableView.reloadData()
                    self.showToast("审批提交失败：\(error.localizedDescription)")
                }
            }
        }
    }

    private func handleQuestionAnswer(key: String, action: String, answers: [String: [String]]?) {
        let sid = session.id
        Task {
            do {
                try await PierAPIClient.shared.answerQuestion(sessionId: sid, key: key, action: action, answers: answers)
                await MainActor.run { self.loadDetail(scrollToBottom: true) }
            } catch {
                await MainActor.run { self.showToast("提交答复失败：\(error.localizedDescription)") }
            }
        }
    }

    private func openMentionPicker() {
        let picker = MentionPickerViewController(sessions: knownSessions, excludeSessionId: session.id) { [weak self] mention in
            self?.composerBar.addMention(mention)
        }
        present(UINavigationController(rootViewController: picker), animated: true)
    }

    private func openImagePicker() {
        var cfg = PHPickerConfiguration()
        cfg.filter = .images
        cfg.selectionLimit = 3
        let picker = PHPickerViewController(configuration: cfg)
        picker.delegate = self
        present(picker, animated: true)
    }

    private func openModelPicker() {
        guard !availableModels.isEmpty else {
            showToast("当前会话暂无可切换的模型。")
            return
        }
        let sheet = UIAlertController(title: "切换回复模型", message: nil, preferredStyle: .actionSheet)
        for m in availableModels {
            let mark = m.id == selectedModelId ? " ✓" : ""
            sheet.addAction(UIAlertAction(title: "\(m.displayName)\(mark)", style: .default) { [weak self] _ in
                guard let self else { return }
                self.userDidPickModel = true
                let nextEff = m.resolveEffort(preferred: self.selectedEffort)
                self.selectedModelId = m.id
                self.pendingModelDisplayName = m.displayName
                self.selectedEffort = nextEff
                self.pendingEffortDisplayName = m.efforts?.first(where: { $0.id == nextEff })?.displayName
                    ?? PierModelEffort.displayLabel(for: nextEff)
                self.isEffortProvisionalDefault = false
                NodeStore.shared.rememberSessionSelection(
                    sessionId: self.session.id,
                    model: m.id,
                    modelDisplayName: m.displayName,
                    effort: nextEff,
                    effortDisplayName: self.pendingEffortDisplayName,
                    clearEffort: nextEff == nil
                )
                self.refreshModelChip()
                self.updateNavTitle()
            })
        }
        sheet.addAction(UIAlertAction(title: "取消", style: .cancel))
        present(sheet, animated: true)
    }

    private func openPermissionPicker() {
        guard !permissionModes.isEmpty else {
            showToast("当前会话暂无可切换的权限模式。")
            return
        }
        let sheet = UIAlertController(title: "调整权限模式", message: nil, preferredStyle: .actionSheet)
        for mode in permissionModes {
            let mark = mode.id == currentPermissionMode ? " ✓" : ""
            sheet.addAction(UIAlertAction(title: "\(mode.displayName)\(mark)", style: .default) { [weak self] _ in
                guard let self = self else { return }
                let sid = self.session.id
                Task {
                    do {
                        try await PierAPIClient.shared.setPermissionMode(sessionId: sid, mode: mode.id)
                        await MainActor.run { self.currentPermissionMode = mode.id }
                    } catch {
                        await MainActor.run { self.showToast(error.localizedDescription) }
                    }
                }
            })
        }
        sheet.addAction(UIAlertAction(title: "取消", style: .cancel))
        present(sheet, animated: true)
    }

    private func promptRename() {
        let alert = UIAlertController(title: "重命名会话", message: nil, preferredStyle: .alert)
        alert.addTextField { tf in tf.text = self.session.displayTitle }
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "保存", style: .default) { [weak self] _ in
            guard let self = self,
                  let title = alert.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !title.isEmpty else { return }
            Task {
                try? await PierAPIClient.shared.patchSession(id: self.session.id, title: title)
                await MainActor.run { self.loadDetail(scrollToBottom: false) }
            }
        })
        present(alert, animated: true)
    }

    private func presentWorkGroupSheet(steps: [PierMessage], isRunning: Bool) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        let sheetVC = WorkGroupSheetViewController(
            sessionId: session.id,
            steps: steps,
            isRunning: isRunning,
            toolBodies: toolBodies
        ) { [weak self] stepId, loaded in
            self?.toolBodies[stepId] = loaded
        }
        let nav = UINavigationController(rootViewController: sheetVC)
        nav.modalPresentationStyle = .pageSheet
        if let sheet = nav.sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.prefersGrabberVisible = false
            sheet.preferredCornerRadius = 28
            sheet.prefersScrollingExpandsWhenScrolledToEdge = true
        }
        present(nav, animated: true)
    }

    private func toggleToolRow(message: PierMessage, at indexPath: IndexPath) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        let willExpand = !expandedToolIds.contains(message.id)
        if willExpand {
            expandedToolIds.insert(message.id)
            if let ref = message.presentation?.bodyRef,
               toolBodies[message.id] == nil,
               !loadingToolIds.contains(message.id) {
                loadingToolIds.insert(message.id)
                let sid = session.id
                let mid = message.id
                Task {
                    if let body = try? await PierAPIClient.shared.readToolBody(sessionId: sid, ref: ref) {
                        await MainActor.run {
                            self.toolBodies[mid] = body
                            self.loadingToolIds.remove(mid)
                            self.tableView.performBatchUpdates({
                                if let visible = self.tableView.indexPathsForVisibleRows {
                                    self.tableView.reloadRows(at: visible, with: .fade)
                                }
                            })
                        }
                    } else {
                        await MainActor.run {
                            self.loadingToolIds.remove(mid)
                            self.tableView.reloadData()
                        }
                    }
                }
            }
        } else {
            expandedToolIds.remove(message.id)
        }

        tableView.performBatchUpdates({
            if let cell = self.tableView.cellForRow(at: indexPath) as? ToolCallCell {
                cell.updateBodyForToggle(
                    message: message,
                    expanded: willExpand,
                    loadedBody: self.toolBodies[message.id],
                    isLoadingBody: self.loadingToolIds.contains(message.id)
                )
            } else {
                self.tableView.reloadRows(at: [indexPath], with: .fade)
            }
        }, completion: nil)
    }

    private func showToast(_ text: String) {
        let alert = UIAlertController(title: nil, message: text, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "好", style: .default))
        present(alert, animated: true)
    }
}

// MARK: - TableView DataSource & Delegate

extension SessionDetailViewController: UITableViewDataSource, UITableViewDelegate {
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        rows.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        switch rows[indexPath.row] {
        case .workGroup(_, let steps, let isRunning, let timing):
            let cell = tableView.dequeueReusableCell(withIdentifier: WorkGroupCell.reuseId, for: indexPath) as! WorkGroupCell
            cell.configure(steps: steps, isRunning: isRunning, isExpanded: false, timing: timing)
            return cell

        case .diffSummary(_, let changes):
            let cell = tableView.dequeueReusableCell(withIdentifier: DiffSummaryCell.reuseId, for: indexPath) as! DiffSummaryCell
            cell.configure(changes: changes)
            return cell

        case .approval(let ap):
            let cell = tableView.dequeueReusableCell(withIdentifier: ApprovalCardCell.reuseId, for: indexPath) as! ApprovalCardCell
            cell.configure(approval: ap, isSubmitting: submittingApprovalKeys.contains(ap.key)) { [weak self] decision in
                self?.handleApprovalDecision(key: ap.key, decision: decision)
            }
            return cell

        case .creatingStatus(let isError, let title, let subtitle):
            let cell = tableView.dequeueReusableCell(withIdentifier: CreatingStatusCell.reuseId, for: indexPath) as! CreatingStatusCell
            let matchedDisplay = availableModels.first(where: { $0.id == selectedModelId })?.displayName ?? pendingModelDisplayName
            let logo = PierBrandLogo.image(
                forModel: selectedModelId,
                displayName: matchedDisplay,
                fallbackAgent: session.agent,
                size: 18
            )
            cell.configure(
                isError: isError,
                title: title,
                subtitle: subtitle,
                logo: logo,
                onRetry: isError && pendingCreation != nil ? { [weak self] in
                    self?.startPendingSessionCreation()
                } : nil
            )
            return cell

        case .message(let msg):
            if let pres = msg.presentation {
                switch pres.kind {
                case "attachment":
                    let cell = tableView.dequeueReusableCell(withIdentifier: AttachmentImageCell.reuseId, for: indexPath) as! AttachmentImageCell
                    let isUserImg = (msg.role == "user") || (pres.imageSource == "input")
                    cell.configure(sessionId: session.id, presentation: pres, isUser: isUserImg, cache: imageCache)
                    return cell
                case "questions":
                    let cell = tableView.dequeueReusableCell(withIdentifier: QuestionCardCell.reuseId, for: indexPath) as! QuestionCardCell
                    let qKey = pres.key ?? msg.id
                    cell.configure(
                        presentation: pres,
                        onSelectOption: { [weak self] qid, val in
                            self?.handleQuestionAnswer(key: qKey, action: "submit", answers: [qid: [val]])
                        },
                        onSkip: { [weak self] in
                            self?.handleQuestionAnswer(key: qKey, action: "skip", answers: nil)
                        }
                    )
                    return cell
                case "notice":
                    let cell = tableView.dequeueReusableCell(withIdentifier: ToolCallCell.reuseId, for: indexPath) as! ToolCallCell
                    cell.configure(
                        message: msg,
                        expanded: expandedToolIds.contains(msg.id),
                        indented: false,
                        loadedBody: nil,
                        isLoadingBody: false
                    )
                    return cell
                case "card":
                    let summaryMsg = PierMessage(
                        id: msg.id, turnId: msg.turnId, sourceMessageId: msg.sourceMessageId,
                        role: "assistant", phase: msg.phase, at: msg.at,
                        text: pres.card?.summary ?? pres.card?.title ?? msg.safeText,
                        presentation: nil
                    )
                    let cell = tableView.dequeueReusableCell(withIdentifier: AssistantMessageCell.reuseId, for: indexPath) as! AssistantMessageCell
                    cell.configure(message: summaryMsg, isStreaming: false)
                    return cell
                case "visualization":
                    let vizMsg = PierMessage(
                        id: msg.id, turnId: msg.turnId, sourceMessageId: msg.sourceMessageId,
                        role: "assistant", phase: msg.phase, at: msg.at,
                        text: "📊 可视化看板：\(pres.title ?? "交互图表")",
                        presentation: nil
                    )
                    let cell = tableView.dequeueReusableCell(withIdentifier: AssistantMessageCell.reuseId, for: indexPath) as! AssistantMessageCell
                    cell.configure(message: vizMsg, isStreaming: false)
                    return cell
                default:
                    break
                }
            }

            if msg.role == "user" {
                let cell = tableView.dequeueReusableCell(withIdentifier: UserMessageCell.reuseId, for: indexPath) as! UserMessageCell
                cell.configure(message: msg)
                return cell
            } else {
                let cell = tableView.dequeueReusableCell(withIdentifier: AssistantMessageCell.reuseId, for: indexPath) as! AssistantMessageCell
                let isLastAndRunning = (indexPath.row == rows.count - 1) && (session.activity?.isRunning == true)
                cell.configure(message: msg, isStreaming: isLastAndRunning || msg.provisional == true)
                return cell
            }
        }
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        switch rows[indexPath.row] {
        case .workGroup(_, let steps, let isRunning, _):
            presentWorkGroupSheet(steps: steps, isRunning: isRunning)
        case .diffSummary(_, let changes):
            let viewer = DiffViewerViewController(changes: changes)
            let nav = UINavigationController(rootViewController: viewer)
            nav.modalPresentationStyle = .pageSheet
            present(nav, animated: true)
        case .message(let msg):
            if msg.presentation?.kind == "notice" {
                toggleToolRow(message: msg, at: indexPath)
            }
        default:
            break
        }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        let distanceToBottom = scrollView.contentSize.height - scrollView.contentOffset.y - scrollView.bounds.height
        isNearBottom = distanceToBottom < 120
        setJumpButtonVisible(distanceToBottom > 240 && !rows.isEmpty)
    }
}

// MARK: - PHPickerViewControllerDelegate

extension SessionDetailViewController: PHPickerViewControllerDelegate {
    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        for item in results {
            let provider = item.itemProvider
            guard provider.canLoadObject(ofClass: UIImage.self) else { continue }
            provider.loadObject(ofClass: UIImage.self) { [weak self] obj, _ in
                guard let image = obj as? UIImage,
                      let jpeg = image.jpegData(compressionQuality: 0.78) else { return }
                DispatchQueue.main.async {
                    self?.composerBar.addImage(image, jpegData: jpeg)
                }
            }
        }
    }
}
