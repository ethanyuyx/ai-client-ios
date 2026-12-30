import AppKit
import UniformTypeIdentifiers

/// 1:1 macOS AppKit port of iOS `Pier/Features/Chat/SessionDetailViewController.swift`.
final class MacChatViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    private enum RowItem {
        case message(PierMessage)
        case userImageStrip(id: String, attachments: [PierMessagePresentation])
        case optimisticImageStrip(id: String, images: [NSImage])
        case workGroup(id: String, steps: [PierMessage], isRunning: Bool, timing: PierWorkGroupTiming)
        case diffSummary(id: String, changes: [PierFileChange])
        case approval(PierApproval)
        case creatingStatus(isError: Bool, title: String, subtitle: String?)
    }

    var onToggleAgyPanel: (() -> Void)?
    var onAgySessionChanged: ((PierSession?) -> Void)?
    var onOpenDiffSheet: (([PierFileChange]) -> Void)?
    var onRequestStartSideChat: ((String) -> Void)?
    var knownSessionsProvider: (() -> [PierSession])?

    private var currentSession: PierSession?
    private var detail: PierSessionDetail?
    private var messages: [PierMessage] = []
    private var liveMessages: [PierLiveMessage] = []
    private var approvals: [PierApproval] = []
    private var historyBeforeCursor: String?
    private var rows: [RowItem] = []

    // Optimistic creation & waiting state (exact port of iOS `SessionDetailViewController`)
    private var pendingCreation: PendingSessionCreation?
    private var isCreatingSession = false
    private var creationError: String?
    private var isAwaitingFirstReply = false
    private var optimisticUserMessage: PierMessage?
    private var optimisticSentImages: [NSImage] = []
    private var preSendMessageCount = 0
    private var preSendLastMessageId: String?
    private var lastSendDate: Date?
    private var pendingModelDisplayName: String?
    private var pendingEffortDisplayName: String?
    private var postCreatePollTask: Task<Void, Never>?
    private var postSendPollTask: Task<Void, Never>?

    // Live background sub-agent mirroring while parent session is `waiting` on a sub-agent (e.g. `⏳ 等待 self…`)
    private var waitingSubagentId: String?
    private var waitingSubagentLabel: String?
    private var waitingSubagentTranscript: AgyTranscriptResponse?
    private var waitingSubagentPollTask: Task<Void, Never>?

    // WorkGroup folding & lazy tool-body state
    private var expandedWorkGroupIds = Set<String>()
    private var workGroupViewingSingleStep = Set<String>()
    private var cachedToolBodies: [String: PierToolBodyResponse] = [:]
    private var submittingApprovalKeys = Set<String>()
    private let attachmentImageCache = NSCache<NSString, NSImage>()

    // Model & Permission state
    private var permissionModes: [PierPermissionMode] = []
    private var currentPermissionMode: String?
    private var availableModels: [PierModelOption] = []
    private var selectedModelId: String?
    private var selectedEffort: String?
    private var userDidPickModel = false
    /// True when `selectedEffort` was only filled from `model.defaultEffort` because neither server nor local session memory had an authoritative effort yet.
    private var isEffortProvisionalDefault = false

    private var sessionSSE: PierSSEClient?
    private var liveDebounce: DispatchWorkItem?
    private var detailDebounce: DispatchWorkItem?
    private var lastMeasuredTableWidth: Int = 0
    private var activePopover: NSPopover?

    // 44pt Navigation Header (2-line Title + Subtitle `Brand · Model · 进行中` + Width Preset + `Agy` toggle + `⋯` Ellipsis menu)
    private let headerBar = MacThemedView()
    private let titleLabel = NSTextField.makeLabel("选择或新建会话", font: .systemFont(ofSize: 13.5, weight: .semibold))
    private let subtitleLabel = NSTextField.makeLabel("", font: .systemFont(ofSize: 11.5), color: MacTheme.textSecondary)
    private let widthPresetBtn = NSButton()
    private let agyToggleBtn = NSButton()
    private let ellipsisBtn = NSButton()
    private let headerDivider = MacHairlineView()

    // Sticky Approval Quick Banner
    private let stickyApprovalCard = MacThemedView()
    private let stickyApprovalLabel = NSTextField.makeLabel("", font: .systemFont(ofSize: 12.5, weight: .semibold), color: MacTheme.approvalAmber)
    private var stickyHeightConstraint: NSLayoutConstraint!

    private let tableScrollView = NSScrollView()
    private let tableView = NSTableView()
    private let jumpToBottomPill = MacThemedView()
    private let jumpToBottomBtn = NSButton()
    private let emptyHintLabel = NSTextField.makeLabel("从左侧选择一个会话，或按 ⌘N 新建会话", font: .systemFont(ofSize: 13.5), color: MacTheme.textTertiary)

    // 1:1 iOS `ComposerBarView`
    private let composerBar = MacComposerBarView()
    private var composerHeightConstraint: NSLayoutConstraint!

    override func loadView() {
        let root = MacThemedView(frame: NSRect(x: 0, y: 0, width: 720, height: 760))
        root.backgroundFillColor = MacTheme.canvasBase
        self.view = root
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        setupHeader()
        setupTable()
        setupComposer()
        layoutMainHierarchy()
        composerBar.setControlsEnabled(false)
    }

    deinit {
        postCreatePollTask?.cancel()
        postSendPollTask?.cancel()
        waitingSubagentPollTask?.cancel()
        sessionSSE?.stop()
        NotificationCenter.default.removeObserver(self)
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        let contentW = floor(tableScrollView.contentSize.width)
        let w = Int(contentW > 100 ? contentW : tableView.bounds.width)
        if w > 100 && abs(w - lastMeasuredTableWidth) >= 2 {
            lastMeasuredTableWidth = w
            let targetW = CGFloat(w)
            tableView.tableColumns.first?.width = targetW
            if abs(tableView.frame.width - targetW) >= 1 {
                tableView.setFrameSize(NSSize(width: targetW, height: tableView.frame.height))
            }
            if !rows.isEmpty {
                tableView.noteHeightOfRows(withIndexesChanged: IndexSet(integersIn: 0..<rows.count))
            }
        }
    }

    // MARK: - 1:1 iOS Navigation Header (`title` + `Brand · Model · 状态` + `Agy` + `⋯` Menu)

    private func setupHeader() {
        headerBar.backgroundFillColor = MacTheme.canvasBase

        widthPresetBtn.bezelStyle = .inline
        widthPresetBtn.isBordered = false
        widthPresetBtn.font = .systemFont(ofSize: 11.5, weight: .medium)
        widthPresetBtn.title = " \(MacTheme.widthPreset.shortLabel)"
        widthPresetBtn.image = NSImage(systemSymbolName: "arrow.left.and.right.text.vertical", accessibilityDescription: "切换会话宽度")
        widthPresetBtn.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 12.5, weight: .medium)
        widthPresetBtn.imagePosition = .imageLeading
        widthPresetBtn.contentTintColor = MacTheme.textSecondary
        widthPresetBtn.toolTip = "切换会话正文宽度（标准 / 宽屏 / 自适应全宽）"
        widthPresetBtn.target = self
        widthPresetBtn.action = #selector(didClickWidthPreset)

        agyToggleBtn.bezelStyle = .inline
        agyToggleBtn.isBordered = false
        agyToggleBtn.font = .systemFont(ofSize: 12, weight: .semibold)
        agyToggleBtn.title = " Agy"
        agyToggleBtn.image = NSImage(systemSymbolName: "sidebar.right", accessibilityDescription: "切换 Agy 面板")
        agyToggleBtn.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .medium)
        agyToggleBtn.imagePosition = .imageLeading
        agyToggleBtn.contentTintColor = MacTheme.textSecondary
        agyToggleBtn.toolTip = "展开/收起 Antigravity 面板：Side Chat、Sub-agents 与文档 (⌘⇧])"
        agyToggleBtn.target = self
        agyToggleBtn.action = #selector(didClickToggleAgy)
        agyToggleBtn.isHidden = true

        ellipsisBtn.bezelStyle = .inline
        ellipsisBtn.isBordered = false
        ellipsisBtn.image = NSImage(systemSymbolName: "ellipsis.circle", accessibilityDescription: "更多会话操作")
        ellipsisBtn.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 14.5, weight: .medium)
        ellipsisBtn.contentTintColor = MacTheme.textSecondary
        ellipsisBtn.toolTip = "会话操作菜单"
        ellipsisBtn.target = self
        ellipsisBtn.action = #selector(didClickEllipsisMenu)
        ellipsisBtn.isEnabled = false

        let rightControls = NSStackView(views: [widthPresetBtn, agyToggleBtn, ellipsisBtn])
        rightControls.orientation = .horizontal
        rightControls.alignment = .centerY
        rightControls.spacing = 8
        rightControls.detachesHiddenViews = true
        rightControls.setHuggingPriority(.required, for: .horizontal)
        rightControls.setContentCompressionResistancePriority(.init(480), for: .horizontal)
        [widthPresetBtn, agyToggleBtn, ellipsisBtn].forEach {
            $0.setContentCompressionResistancePriority(.init(480), for: .horizontal)
        }

        [titleLabel, subtitleLabel, rightControls].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            headerBar.addSubview($0)
        }

        NSLayoutConstraint.activate([
            titleLabel.leadingAnchor.constraint(equalTo: headerBar.leadingAnchor, constant: 20),
            titleLabel.topAnchor.constraint(equalTo: headerBar.topAnchor, constant: 6),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: rightControls.leadingAnchor, constant: -10),

            subtitleLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 1),
            subtitleLabel.trailingAnchor.constraint(lessThanOrEqualTo: rightControls.leadingAnchor, constant: -10),

            rightControls.trailingAnchor.constraint(equalTo: headerBar.trailingAnchor, constant: -14),
            rightControls.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),
            ellipsisBtn.widthAnchor.constraint(equalToConstant: 26),
            ellipsisBtn.heightAnchor.constraint(equalToConstant: 26),
            agyToggleBtn.heightAnchor.constraint(equalToConstant: 26),
            widthPresetBtn.heightAnchor.constraint(equalToConstant: 26)
        ])

        stickyApprovalCard.backgroundFillColor = MacTheme.glassAmberTint
        let jumpBtn = NSButton(title: "去处理", target: self, action: #selector(scrollToBottomAction))
        jumpBtn.bezelStyle = .rounded
        jumpBtn.controlSize = .small
        [stickyApprovalLabel, jumpBtn].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            stickyApprovalCard.addSubview($0)
        }
        NSLayoutConstraint.activate([
            stickyApprovalLabel.leadingAnchor.constraint(equalTo: stickyApprovalCard.leadingAnchor, constant: 20),
            stickyApprovalLabel.centerYAnchor.constraint(equalTo: stickyApprovalCard.centerYAnchor),
            jumpBtn.trailingAnchor.constraint(equalTo: stickyApprovalCard.trailingAnchor, constant: -20),
            jumpBtn.centerYAnchor.constraint(equalTo: stickyApprovalCard.centerYAnchor)
        ])
    }

    private func setupTable() {
        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("chat"))
        col.minWidth = 120
        col.resizingMask = .autoresizingMask
        tableView.addTableColumn(col)
        tableView.headerView = nil
        tableView.usesAutomaticRowHeights = false
        tableView.intercellSpacing = .zero
        tableView.backgroundColor = .clear
        tableView.selectionHighlightStyle = .none
        tableView.style = .plain
        tableView.dataSource = self
        tableView.delegate = self

        tableScrollView.drawsBackground = false
        tableScrollView.hasVerticalScroller = true
        tableScrollView.autohidesScrollers = true
        tableScrollView.contentInsets = NSEdgeInsets(top: 10, left: 0, bottom: 12, right: 0)
        tableScrollView.automaticallyAdjustsContentInsets = false
        tableScrollView.documentView = tableView
        tableScrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(didScrollTable),
            name: NSView.boundsDidChangeNotification,
            object: tableScrollView.contentView
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleTypographyDidChange),
            name: .pierTypographyDidChange,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleChatWidthDidChange),
            name: .pierChatWidthDidChange,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleQuoteSelectionRequested(_:)),
            name: .pierQuoteSelectionRequested,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleStartSideChatRequested(_:)),
            name: .pierStartSideChatRequested,
            object: nil
        )
        MacSelectionActionBar.shared.canStartSideChatProvider = { [weak self] in
            guard let agent = self?.currentSession?.agent?.lowercased() else { return false }
            return agent.contains("agy") || agent.contains("antigravity")
        }

        // Floating Capsule "最新 ↓" matching iOS `jumpToBottomButton` with fade animation
        jumpToBottomPill.backgroundFillColor = MacTheme.cardElevatedFill
        jumpToBottomPill.borderStrokeColor = MacTheme.hairlineSeparator
        jumpToBottomPill.borderWidthValue = 0.5
        jumpToBottomPill.cornerRadiusValue = 15
        jumpToBottomPill.alphaValue = 0
        jumpToBottomPill.isHidden = true

        jumpToBottomBtn.bezelStyle = .inline
        jumpToBottomBtn.isBordered = false
        jumpToBottomBtn.title = " 最新"
        jumpToBottomBtn.image = NSImage(systemSymbolName: "arrow.down", accessibilityDescription: "最新")
        jumpToBottomBtn.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 11, weight: .bold)
        jumpToBottomBtn.imagePosition = .imageLeading
        jumpToBottomBtn.font = .systemFont(ofSize: 12, weight: .semibold)
        jumpToBottomBtn.contentTintColor = MacTheme.textPrimary
        jumpToBottomBtn.target = self
        jumpToBottomBtn.action = #selector(scrollToBottomAction)
        jumpToBottomBtn.translatesAutoresizingMaskIntoConstraints = false
        jumpToBottomPill.addSubview(jumpToBottomBtn)

        NSLayoutConstraint.activate([
            jumpToBottomBtn.leadingAnchor.constraint(equalTo: jumpToBottomPill.leadingAnchor, constant: 12),
            jumpToBottomBtn.trailingAnchor.constraint(equalTo: jumpToBottomPill.trailingAnchor, constant: -12),
            jumpToBottomBtn.centerYAnchor.constraint(equalTo: jumpToBottomPill.centerYAnchor)
        ])
    }

    private func setupComposer() {
        composerBar.onSend = { [weak self] text in self?.sendMessage(text: text) }
        composerBar.onInterrupt = { [weak self] in self?.interruptActiveTurn() }
        composerBar.onTapMention = { [weak self] in self?.openMentionPicker() }
        composerBar.onTapImage = { [weak self] in self?.openImagePicker() }
        composerBar.onPreviewAttachedImage = { [weak self] img in
            self?.presentDirectImagePreview(title: "待发送图片预览", image: img)
        }
        composerBar.onHeightDidChange = { [weak self] newH, animated in
            guard let self else { return }
            let stickToBottom = self.isNearBottom
            let oldH = self.composerHeightConstraint.constant
            guard abs(newH - oldH) > 0.5 else {
                self.composerBar.needsLayout = true
                return
            }
            if animated && self.view.window != nil {
                // Use explicit `.animator()` proxies ONLY (never `allowsImplicitAnimation = true` + `layoutSubtreeIfNeeded()`),
                // otherwise `NSScrollView` creates a conflicting implicit frame animation back to its t=0 collapsed frame!
                NSAnimationContext.runAnimationGroup({ ctx in
                    ctx.duration = 0.24
                    ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                    self.composerHeightConstraint.animator().constant = newH
                    if stickToBottom && newH > oldH {
                        let clip = self.tableScrollView.contentView
                        let delta = newH - oldH
                        let maxAfter = max(
                            -self.tableScrollView.contentInsets.top,
                            self.tableView.frame.height - (clip.bounds.height - delta) + self.tableScrollView.contentInsets.bottom
                        )
                        let targetY = min(maxAfter, clip.bounds.origin.y + delta)
                        clip.animator().setBoundsOrigin(NSPoint(x: 0, y: targetY))
                    }
                }, completionHandler: { [weak self] in
                    guard let self else { return }
                    self.composerBar.needsLayout = true
                    self.view.layoutSubtreeIfNeeded()
                    self.tableScrollView.reflectScrolledClipView(self.tableScrollView.contentView)
                    self.didScrollTable()
                })
            } else {
                self.composerHeightConstraint.constant = newH
                self.composerBar.needsLayout = true
                self.view.layoutSubtreeIfNeeded()
                if stickToBottom {
                    self.scrollToBottomImmediate()
                }
            }
        }
    }

    private func layoutMainHierarchy() {
        [headerBar, headerDivider, stickyApprovalCard, tableScrollView, emptyHintLabel, jumpToBottomPill, composerBar].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview($0)
        }
        stickyHeightConstraint = stickyApprovalCard.heightAnchor.constraint(equalToConstant: 0)
        composerHeightConstraint = composerBar.heightAnchor.constraint(equalToConstant: composerBar.desiredTotalHeight)

        NSLayoutConstraint.activate([
            headerBar.topAnchor.constraint(equalTo: view.topAnchor),
            headerBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            headerBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            headerBar.heightAnchor.constraint(equalToConstant: MacTheme.headerBarHeight),

            headerDivider.topAnchor.constraint(equalTo: headerBar.bottomAnchor),
            headerDivider.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            headerDivider.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            stickyApprovalCard.topAnchor.constraint(equalTo: headerDivider.bottomAnchor),
            stickyApprovalCard.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            stickyApprovalCard.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stickyHeightConstraint,

            tableScrollView.topAnchor.constraint(equalTo: stickyApprovalCard.bottomAnchor),
            tableScrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableScrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableScrollView.bottomAnchor.constraint(equalTo: composerBar.topAnchor),

            emptyHintLabel.centerXAnchor.constraint(equalTo: tableScrollView.centerXAnchor),
            emptyHintLabel.centerYAnchor.constraint(equalTo: tableScrollView.centerYAnchor),

            jumpToBottomPill.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -28),
            jumpToBottomPill.bottomAnchor.constraint(equalTo: composerBar.topAnchor, constant: -8),
            jumpToBottomPill.heightAnchor.constraint(equalToConstant: 30),

            composerBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            composerBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            composerBar.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            composerHeightConstraint
        ])
    }

    // MARK: - Public Entry Points (`loadSession` & Optimistic `startPendingSession`)

    func loadSession(_ session: PierSession) {
        let isSame = (currentSession?.id == session.id) && pendingCreation == nil
        postCreatePollTask?.cancel()
        pendingCreation = nil
        isCreatingSession = false
        creationError = nil
        currentSession = session
        composerBar.setControlsEnabled(true)
        ellipsisBtn.isEnabled = true
        emptyHintLabel.isHidden = true

        if !isSame {
            postSendPollTask?.cancel()
            waitingSubagentPollTask?.cancel()
            waitingSubagentId = nil
            waitingSubagentLabel = nil
            waitingSubagentTranscript = nil
            detail = nil
            messages.removeAll()
            liveMessages.removeAll()
            approvals.removeAll()
            rows.removeAll()
            expandedWorkGroupIds.removeAll()
            workGroupViewingSingleStep.removeAll()
            cachedToolBodies.removeAll()
            optimisticUserMessage = nil
            optimisticSentImages.removeAll()
            preSendLastMessageId = nil
            lastSendDate = nil
            isAwaitingFirstReply = false
            permissionModes.removeAll()
            currentPermissionMode = nil
            availableModels.removeAll()
            userDidPickModel = false
            let remembered = NodeStore.shared.rememberedSessionSelection(forSessionId: session.id)
            selectedModelId = session.model ?? remembered?.model
            selectedEffort = session.effort ?? remembered?.effort
            isEffortProvisionalDefault = false
            pendingModelDisplayName = remembered?.modelDisplayName
            pendingEffortDisplayName = PierModelEffort.displayLabel(for: selectedEffort) ?? remembered?.effortDisplayName
            historyBeforeCursor = nil
            tableView.reloadData()
            composerBar.setSteps([], isRunning: false)

            setupSessionSSE(sessionId: session.id)
            loadPermissionModes(sessionId: session.id)
            loadReplyModels(sessionId: session.id)

            let lower = (session.agent ?? "").lowercased()
            let isAgy = lower.contains("agy") || lower.contains("antigravity")
            agyToggleBtn.isHidden = !isAgy
            onAgySessionChanged?(session)
        }

        refreshModelChip()
        updateNavTitle()
        fetchSessionDetail(scrollToBottom: !isSame)
    }

    /// Exact port of iOS `SessionDetailViewController(pendingCreation:)` optimistic transition!
    func startPendingSession(_ pending: PendingSessionCreation) {
        sessionSSE?.stop()
        postCreatePollTask?.cancel()
        waitingSubagentPollTask?.cancel()
        waitingSubagentId = nil
        waitingSubagentLabel = nil
        waitingSubagentTranscript = nil
        let nowIso = ISO8601DateFormatter().string(from: Date())
        let placeholder = PierSession(
            id: "pending-\(UUID().uuidString)",
            nativeId: nil,
            agent: pending.agent,
            title: pending.displayTitle,
            customTitle: nil,
            cwd: pending.cwd,
            updatedAt: nowIso,
            createdAt: nowIso,
            archived: false,
            visibility: nil,
            pierMcp: nil,
            device: nil,
            activity: PierActivity(state: "running", since: nowIso, waiting: nil),
            preview: pending.prompt,
            summary: nil,
            lastMessageText: pending.prompt,
            recencyAt: nowIso,
            lastCompletedAt: nil,
            provider: pending.provider,
            model: pending.model,
            effort: pending.effort
        )
        currentSession = placeholder
        pendingCreation = pending
        isCreatingSession = true
        creationError = nil
        isAwaitingFirstReply = false
        detail = nil
        messages.removeAll()
        liveMessages.removeAll()
        approvals.removeAll()
        permissionModes.removeAll()
        currentPermissionMode = pending.permissionMode
        availableModels.removeAll()
        userDidPickModel = false
        isEffortProvisionalDefault = false
        selectedModelId = pending.model
        selectedEffort = pending.effort
        pendingModelDisplayName = pending.modelDisplayName
        pendingEffortDisplayName = pending.effortDisplayName ?? PierModelEffort.displayLabel(for: pending.effort)
        optimisticUserMessage = PierMessage(
            id: "optimistic-\(UUID().uuidString)",
            turnId: nil,
            sourceMessageId: nil,
            role: "user",
            phase: nil,
            at: nowIso,
            text: pending.prompt,
            presentation: nil,
            provisional: true,
            streamInterrupted: nil
        )
        emptyHintLabel.isHidden = true
        ellipsisBtn.isEnabled = false
        agyToggleBtn.isHidden = true
        onAgySessionChanged?(nil)
        composerBar.setControlsEnabled(true)
        composerBar.setBusy(true)
        composerBar.setSteps([], isRunning: true)
        refreshModelChip()
        updateNavTitle()
        rebuildRows(scrollToBottom: true)
        executePendingCreation()
    }

    private func executePendingCreation() {
        guard let pending = pendingCreation else { return }
        isCreatingSession = true
        creationError = nil
        composerBar.setBusy(true)
        updateNavTitle()
        rebuildRows(scrollToBottom: true)

        Task {
            do {
                let res = try await PierAPIClient.shared.createSession(
                    agent: pending.agent,
                    cwd: pending.cwd,
                    text: pending.prompt,
                    title: pending.title,
                    settings: pending.settings.isEmpty ? nil : pending.settings
                )
                await MainActor.run { [weak self] in
                    NotificationCenter.default.post(name: .pierSessionsShouldRefresh, object: nil)
                    guard let self else { return }
                    guard let sid = res.resolvedSessionId, !sid.isEmpty else {
                        self.isCreatingSession = false
                        self.creationError = "会话已提交，但未返回会话 ID，请在左侧列表刷新。"
                        self.composerBar.setBusy(false)
                        self.updateNavTitle()
                        self.rebuildRows(scrollToBottom: true)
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
                    let created = PierSession(
                        id: sid,
                        nativeId: nil,
                        agent: pending.agent,
                        title: pending.displayTitle,
                        customTitle: nil,
                        cwd: pending.cwd,
                        updatedAt: self.currentSession?.updatedAt,
                        createdAt: self.currentSession?.createdAt,
                        archived: false,
                        visibility: nil,
                        pierMcp: nil,
                        device: nil,
                        activity: PierActivity(state: "running", since: nil, waiting: nil),
                        preview: pending.prompt,
                        summary: nil,
                        lastMessageText: pending.prompt,
                        recencyAt: self.currentSession?.recencyAt,
                        lastCompletedAt: nil,
                        provider: pending.provider,
                        model: pending.model,
                        effort: pending.effort
                    )
                    self.currentSession = created
                    self.isCreatingSession = false
                    self.creationError = nil
                    self.pendingCreation = nil
                    self.isAwaitingFirstReply = true
                    self.ellipsisBtn.isEnabled = true
                    self.composerBar.setBusy(false)
                    self.updateNavTitle()
                    self.rebuildRows(scrollToBottom: true)

                    self.setupSessionSSE(sessionId: sid)
                    self.loadPermissionModes(sessionId: sid)
                    self.loadReplyModels(sessionId: sid)
                    self.fetchSessionDetail(scrollToBottom: true)
                    self.schedulePostCreateCatchupPolls()
                }
            } catch {
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.isCreatingSession = false
                    self.creationError = error.localizedDescription
                    self.composerBar.setBusy(false)
                    self.updateNavTitle()
                    self.rebuildRows(scrollToBottom: true)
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
                    guard let self else { return false }
                    return self.isAwaitingFirstReply && self.liveMessages.isEmpty
                }
                if !stillWaiting { return }
                await MainActor.run { [weak self] in
                    self?.fetchSessionDetail(scrollToBottom: true)
                }
            }
        }
    }

    func updateAgyCountsBadge(_ counts: AgyPanelCounts?) {
        guard let counts, counts.total > 0 else {
            agyToggleBtn.title = " Agy"
            agyToggleBtn.contentTintColor = MacTheme.textSecondary
            return
        }
        agyToggleBtn.title = " Agy \(counts.sideQuestions)/\(counts.subagents)/\(counts.artifacts)"
        agyToggleBtn.contentTintColor = MacTheme.accent
    }

    func refreshCurrentSession() {
        fetchSessionDetail(scrollToBottom: false)
    }

    func togglePinCurrentSession() {
        guard !isCreatingSession, pendingCreation == nil, let sid = currentSession?.id else { return }
        NodeStore.shared.toggleSessionPinned(sid)
    }

    @objc private func handleChatWidthDidChange() {
        widthPresetBtn.title = " \(MacTheme.widthPreset.shortLabel)"
        view.needsLayout = true
        guard !rows.isEmpty else { return }
        let stick = isNearBottom
        tableView.reloadData()
        tableView.noteHeightOfRows(withIndexesChanged: IndexSet(integersIn: 0..<rows.count))
        if stick {
            scrollToBottomImmediate()
        }
    }

    @objc private func didClickWidthPreset() {
        let menu = NSMenu()
        menu.addItem(NSMenuItem.sectionHeader(title: "会话正文宽度"))
        for preset in MacChatWidthPreset.allCases {
            let item = NSMenuItem(title: preset.displayName, action: #selector(menuPickWidthPreset(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = preset.rawValue
            item.state = (MacTheme.widthPreset == preset) ? .on : .off
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: widthPresetBtn.bounds.height + 4), in: widthPresetBtn)
    }

    @objc private func menuPickWidthPreset(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let preset = MacChatWidthPreset(rawValue: raw) else { return }
        MacTheme.widthPreset = preset
    }

    @objc private func handleTypographyDidChange() {
        guard !rows.isEmpty else { return }
        let stick = isNearBottom
        tableView.reloadData()
        tableView.noteHeightOfRows(withIndexesChanged: IndexSet(integersIn: 0..<rows.count))
        if stick {
            scrollToBottomImmediate()
        }
    }

    @objc private func handleQuoteSelectionRequested(_ note: Notification) {
        guard currentSession != nil,
              let txt = note.userInfo?["text"] as? String,
              !txt.isEmpty else { return }
        composerBar.setQuote(txt)
    }

    @objc private func handleStartSideChatRequested(_ note: Notification) {
        guard let session = currentSession,
              let txt = note.userInfo?["text"] as? String,
              !txt.isEmpty else { return }
        let lower = (session.agent ?? "").lowercased()
        guard lower.contains("agy") || lower.contains("antigravity") else {
            composerBar.setQuote(txt)
            return
        }
        onRequestStartSideChat?(txt)
    }

    @objc func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(NSText.paste(_:)) {
            return currentSession != nil && composerBar.canAcceptPaste
        }
        return true
    }

    @objc func paste(_ sender: Any?) {
        guard currentSession != nil else { return }
        composerBar.focusAndPasteFromGeneralPasteboard()
    }

    // MARK: - Networking & SSE

    private func setupSessionSSE(sessionId: String) {
        sessionSSE?.stop()
        let client = PierSSEClient(sessionId: sessionId)
        client.onPierEvent = { [weak self] ev in
            guard let self, self.currentSession?.id == sessionId else { return }
            if let sid = ev.sessionId, sid != sessionId { return }
            if ev.type == "message.delta" || ev.type == "message.started" || ev.type == "message.completed" {
                self.scheduleLivePoll()
            } else {
                self.scheduleDetailReload()
            }
        }
        client.onReady = { [weak self] isReset in
            if isReset { self?.scheduleDetailReload() }
        }
        sessionSSE = client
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
        let work = DispatchWorkItem { [weak self] in self?.fetchSessionDetail(scrollToBottom: false) }
        detailDebounce = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: work)
    }

    private func fetchSessionDetail(scrollToBottom: Bool) {
        guard !isCreatingSession, pendingCreation == nil, let sid = currentSession?.id else { return }
        let wasAtBottom = isNearBottom
        Task {
            do {
                let d = try await PierAPIClient.shared.readSession(id: sid, turns: 12)
                var fetchedApprovals: [PierApproval] = []
                if d.session.activity?.isWaitingApproval == true || d.canReview == true {
                    fetchedApprovals = (try? await PierAPIClient.shared.inspectApprovals(sessionId: sid)) ?? []
                }
                await MainActor.run { [weak self] in
                    guard let self, self.currentSession?.id == sid else { return }
                    self.detail = d
                    self.currentSession = d.session
                    self.messages = d.messages
                    self.historyBeforeCursor = d.history?.before
                    self.liveMessages.removeAll()
                    self.approvals = fetchedApprovals

                    // Determine messages appended on the server AFTER our `sendMessage` call
                    let newTailMessages: ArraySlice<PierMessage> = {
                        if let prevId = self.preSendLastMessageId,
                           let prevIdx = d.messages.lastIndex(where: { $0.id == prevId }) {
                            return d.messages[(prevIdx + 1)...]
                        }
                        if d.messages.count > self.preSendMessageCount {
                            return d.messages[self.preSendMessageCount...]
                        }
                        return []
                    }()

                    let sentUserIndexInServer: Int? = {
                        if let prevId = self.preSendLastMessageId,
                           let prevIdx = d.messages.lastIndex(where: { $0.id == prevId }) {
                            return d.messages[(prevIdx + 1)...].firstIndex(where: {
                                $0.role == "user" || $0.presentation?.kind == "attachment"
                            })
                        }
                        if d.messages.count > self.preSendMessageCount {
                            return d.messages[self.preSendMessageCount...].firstIndex(where: {
                                $0.role == "user" || $0.presentation?.kind == "attachment"
                            })
                        }
                        return nil
                    }()

                    if let opt = self.optimisticUserMessage {
                        let optBody = PierUserQuoteParser.split(opt.safeText).body.trimmingCharacters(in: .whitespacesAndNewlines)
                        let serverHasNewUser = (sentUserIndexInServer != nil)
                            || (!optBody.isEmpty && newTailMessages.contains {
                                $0.role == "user" && PierUserQuoteParser.split($0.safeText).body.trimmingCharacters(in: .whitespacesAndNewlines) == optBody
                            })
                        if serverHasNewUser {
                            self.optimisticUserMessage = nil
                        }
                    }
                    if !self.optimisticSentImages.isEmpty, sentUserIndexInServer != nil {
                        self.optimisticSentImages.removeAll()
                    }
                    if self.isAwaitingFirstReply {
                        let hasReplyAfterSentUser: Bool = {
                            guard let uidx = sentUserIndexInServer, uidx + 1 < d.messages.count else { return false }
                            return d.messages[(uidx + 1)...].contains { $0.role != "user" }
                        }()
                        let elapsedSinceSend = Date().timeIntervalSince(self.lastSendDate ?? .distantPast)
                        // Keep `Working…` visible until a real tool/assistant step appears AFTER our sent user message
                        // (or 8s elapses with the session already idle after persisting our message)
                        let serverSettled = (d.session.activity?.isRunning != true)
                            && self.optimisticUserMessage == nil
                            && self.optimisticSentImages.isEmpty
                            && sentUserIndexInServer != nil
                            && elapsedSinceSend > 8.0
                        if hasReplyAfterSentUser || serverSettled {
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
                    self.syncWaitingSubagentPolling()
                    self.rebuildRows(scrollToBottom: scrollToBottom || wasAtBottom)
                    self.refreshStepsDock()
                }
                if d.session.activity?.isRunning == true {
                    self.fetchLive()
                }
            } catch {
                // ignore transient network error
            }
        }
    }

    private func fetchLive() {
        guard let sid = currentSession?.id else { return }
        let stick = isNearBottom
        Task {
            guard let live = try? await PierAPIClient.shared.readLive(sessionId: sid) else { return }
            await MainActor.run { [weak self] in
                guard let self, self.currentSession?.id == sid else { return }
                self.liveMessages = live.messages ?? []
                self.rebuildRows(scrollToBottom: stick)
            }
        }
    }

    private func loadPermissionModes(sessionId: String) {
        permissionModes.removeAll()
        Task {
            guard let res = try? await PierAPIClient.shared.permissionModes(sessionId: sessionId) else { return }
            await MainActor.run { [weak self] in
                guard let self, self.currentSession?.id == sessionId else { return }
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

    private func loadReplyModels(sessionId: String) {
        availableModels.removeAll()
        refreshModelChip()
        Task {
            guard let res = try? await PierAPIClient.shared.replyModels(sessionId: sessionId) else { return }
            await MainActor.run { [weak self] in
                guard let self, self.currentSession?.id == sessionId else { return }
                self.availableModels = res.models ?? []
                if !self.userDidPickModel {
                    let remembered = NodeStore.shared.rememberedSessionSelection(forSessionId: sessionId)
                    let authModel = self.detail?.replySelection?.model
                        ?? self.currentSession?.model
                        ?? self.detail?.lastReplyModel
                        ?? remembered?.model
                        ?? res.current?.model
                    let authEffort = self.detail?.replySelection?.effort
                        ?? self.currentSession?.effort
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

    // MARK: - 1:1 iOS `refreshModelChip` & `refreshStepsDock` & `updateNavTitle`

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
            displayTitle = full.count > 26 ? String(full.prefix(25)) + "…" : full
        } else {
            displayTitle = PierBrandNames.label(for: currentSession?.agent)
        }

        let nativeModel = detail?.replySelection?.model ?? currentSession?.model ?? detail?.lastReplyModel
        composerBar.setModelPresentation(
            title: displayTitle,
            modelId: selectedModelId,
            sessionNativeModel: nativeModel,
            isExplicitOverride: userDidPickModel,
            agent: currentSession?.agent,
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
                if let sid = self.currentSession?.id {
                    NodeStore.shared.rememberSessionSelection(
                        sessionId: sid,
                        model: m.id,
                        modelDisplayName: m.displayName,
                        effort: nextEffort,
                        effortDisplayName: self.pendingEffortDisplayName,
                        clearEffort: nextEffort == nil
                    )
                }
                self.refreshModelChip()
                self.updateNavTitle()
            },
            onResetToSessionModel: { [weak self] in
                guard let self else { return }
                self.userDidPickModel = false
                self.pendingModelDisplayName = nil
                self.pendingEffortDisplayName = nil
                self.selectedModelId = self.detail?.replySelection?.model ?? self.currentSession?.model ?? self.detail?.lastReplyModel
                self.selectedEffort = self.detail?.replySelection?.effort ?? self.currentSession?.effort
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
                if let sid = self.currentSession?.id {
                    NodeStore.shared.rememberSessionSelection(
                        sessionId: sid,
                        model: self.selectedModelId,
                        effort: eff,
                        effortDisplayName: self.pendingEffortDisplayName
                    )
                }
                self.refreshModelChip()
                self.updateNavTitle()
            }
        )
    }

    private func refreshStepsDock() {
        var steps: [PierPlanStep] = []
        let lastTurnId = detail?.turns?.last?.id
        if let latest = detail?.latestPlan, !latest.steps.isEmpty {
            // If the session has already moved on to a newer turn without its own plan, don't resurface an older turn's plan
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
        composerBar.setSteps(steps, isRunning: currentSession?.activity?.isActivelyWorking == true)
    }

    // MARK: - Live Waiting Sub-agent Mirror & Synthetic Waiting Details (`⏳ 等待 self…`)

    private func syncWaitingSubagentPolling() {
        guard let session = currentSession else {
            clearWaitingSubagentState()
            return
        }
        let lowerAgent = (session.agent ?? "").lowercased()
        let isAgy = lowerAgent.contains("agy") || lowerAgent.contains("antigravity")
        guard isAgy,
              let subWait = session.activity?.waiting?.first(where: { $0.kind == "subagent" }) else {
            clearWaitingSubagentState()
            return
        }

        let sid = session.id
        let label = (subWait.label?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? "子代理"
        let explicitId = (subWait.id?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }

        if let explicitId, waitingSubagentId == explicitId, waitingSubagentPollTask != nil {
            waitingSubagentLabel = label
            return
        }

        waitingSubagentPollTask?.cancel()
        if waitingSubagentId != explicitId {
            waitingSubagentTranscript = nil
        }
        waitingSubagentId = explicitId
        waitingSubagentLabel = label

        waitingSubagentPollTask = Task { [weak self] in
            var resolvedTargetId = explicitId
            if resolvedTargetId == nil {
                if let ov = try? await PierAPIClient.shared.agyPanelOverview(sessionId: sid) {
                    resolvedTargetId = ov.subagents.first(where: { $0.running })?.id ?? ov.subagents.first?.id
                }
            }
            guard let targetId = resolvedTargetId, !targetId.isEmpty else { return }
            await MainActor.run { [weak self] in
                guard let self, self.currentSession?.id == sid else { return }
                self.waitingSubagentId = targetId
            }

            while !Task.isCancelled {
                if let tr = try? await PierAPIClient.shared.agyPanelTranscript(
                    sessionId: sid,
                    targetId: targetId,
                    targetKind: "subagent",
                    limit: 80
                ) {
                    let shouldContinue = await MainActor.run { () -> Bool in
                        guard let self,
                              self.currentSession?.id == sid,
                              self.currentSession?.activity?.waiting?.contains(where: { $0.kind == "subagent" }) == true else {
                            return false
                        }
                        let changed = (self.waitingSubagentTranscript != tr)
                        self.waitingSubagentTranscript = tr
                        if changed {
                            self.rebuildRows(scrollToBottom: self.isNearBottom)
                        }
                        return true
                    }
                    if !shouldContinue { return }
                }
                try? await Task.sleep(nanoseconds: 2_200_000_000)
            }
        }
    }

    private func clearWaitingSubagentState() {
        waitingSubagentPollTask?.cancel()
        waitingSubagentPollTask = nil
        let hadTranscript = (waitingSubagentTranscript != nil)
        waitingSubagentId = nil
        waitingSubagentLabel = nil
        waitingSubagentTranscript = nil
        if hadTranscript {
            expandedWorkGroupIds.remove("wg:working-placeholder")
            workGroupViewingSingleStep.remove("wg:working-placeholder")
        }
    }

    /// Builds rich expandable steps, custom header summary, and sub-agent jump target for an actively waiting trailing WorkGroup (`⏳ 等待 self…` / `⏳ 等待 <任务>…`).
    private func resolveActiveWaitingPresentation(existingStepsCount: Int) -> (
        overrideHeader: (symbol: String, text: String, moreText: String?)?,
        extraSteps: [MacWorkStepItem],
        sheetTitle: String?,
        subagentId: String?
    ) {
        guard let waits = currentSession?.activity?.waiting?.filter({ ($0.kind ?? "") != "timer" }),
              !waits.isEmpty else {
            return (nil, [], nil, nil)
        }

        if let tr = waitingSubagentTranscript, let subId = waitingSubagentId {
            let label = waitingSubagentLabel ?? tr.role ?? tr.title
            let extracted = AgyTranscriptFolder.extractWaitingStepsAndHeadline(from: tr, subagentLabel: label)
            let mapped = extracted.steps.map { MacWorkStepItem.fromAgyFoldedStep($0) }
            let totalCount = existingStepsCount + mapped.count
            let more = totalCount > 0 ? "等 \(max(totalCount, tr.totalEntries)) 步" : nil
            return (
                overrideHeader: ("hourglass", extracted.headline, more),
                extraSteps: mapped,
                sheetTitle: "子代理 \(label) 实时进度",
                subagentId: subId
            )
        }

        // Fallback expandable items while subagent transcript is loading (~15ms) or for background terminal tasks (`kind == "task"`)
        var items: [MacWorkStepItem] = []
        for (idx, w) in waits.enumerated() {
            let kindTitle: String
            let sym: String
            switch w.kind {
            case "subagent":
                kindTitle = "等待子代理"
                sym = "person.2"
            case "thread":
                kindTitle = "等待异步线程"
                sym = "arrow.triangle.branch"
            default:
                kindTitle = "等待后台任务"
                sym = "terminal"
            }
            let lbl = (w.label?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? kindTitle
            let elapsed = PierDateFormatter.elapsedString(since: w.since)
            var detailLines = [
                "类型：\(kindTitle)",
                "名称：\(lbl)"
            ]
            if let id = w.id, !id.isEmpty {
                detailLines.append("标识：\(id)")
            }
            if let since = w.since, !since.isEmpty {
                detailLines.append("开始时间：\(PierDateFormatter.clockString(from: since))（已运行 \(elapsed.isEmpty ? "1s" : elapsed)）")
            }

            // Attach matching recent `invoke_subagent` or `run_command` tool input/output from the parent transcript if found
            let recentMatch = messages.suffix(28).reversed().first { m in
                guard m.presentation?.kind == "tool" else { return false }
                let toolName = (m.presentation?.name ?? "").lowercased()
                if w.kind == "subagent" {
                    return toolName.contains("subagent")
                }
                return toolName.contains("command") || toolName.contains("bash") || toolName.contains("exec")
            }
            if let match = recentMatch {
                let body = MacWorkStepItem.buildToolBodyText(pres: match.presentation, loaded: cachedToolBodies[match.id], fallback: match.safeText)
                if !body.isEmpty {
                    detailLines.append("\n关联调用：\n\(body)")
                }
            }

            items.append(MacWorkStepItem(
                id: "wait-item-\(idx)-\(w.id ?? lbl)",
                kind: .system,
                symbolName: sym,
                summary: "\(kindTitle) · \(lbl)",
                metaBadge: elapsed.isEmpty ? "运行中" : elapsed,
                isRunning: true,
                isFailed: false,
                inlineDetail: detailLines.joined(separator: "\n"),
                sessionId: currentSession?.id,
                bodyRef: nil
            ))
        }

        let summaryText = currentSession?.activity?.waitingSummary.map { "\($0)…" } ?? "等待后台任务…"
        let totalCount = existingStepsCount + items.count
        let more = totalCount > 1 ? "等 \(totalCount) 步" : nil
        return (
            overrideHeader: ("hourglass", summaryText, more),
            extraSteps: items,
            sheetTitle: waitingSubagentId != nil ? "子代理实时状态" : "后台等待详情",
            subagentId: waitingSubagentId
        )
    }

    private func updateNavTitle() {
        guard let s = currentSession else { return }
        titleLabel.stringValue = s.displayTitle
        let brand = PierBrandNames.label(for: s.agent)
        composerBar.setPlaceholder("发消息给 \(brand)…")

        let stateText: String
        if isCreatingSession {
            stateText = "启动中…"
        } else if creationError != nil {
            stateText = "创建失败"
        } else {
            switch s.activity?.normalizedState ?? "idle" {
            case "running": stateText = "进行中"
            case "waiting-approval": stateText = "等待审批"
            case "waiting-input": stateText = "等待输入"
            default:
                if let waitSummary = s.activity?.waitingSummary, s.activity?.isActivelyWorking == true {
                    stateText = waitSummary
                } else {
                    stateText = isAwaitingFirstReply ? "进行中" : ""
                }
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
        if !s.shortPath.isEmpty {
            parts.append(s.shortPath)
        }
        if !stateText.isEmpty {
            parts.append(stateText)
        }
        subtitleLabel.stringValue = parts.joined(separator: " · ")

        let hasApprovals = !approvals.isEmpty
        stickyApprovalCard.isHidden = !hasApprovals
        stickyApprovalLabel.stringValue = "⚠ 有 \(approvals.count) 项待审批操作"
        stickyHeightConstraint.constant = hasApprovals ? 36 : 0
    }

    // MARK: - 1:1 iOS `rebuildRowsAndReload`

    private func isWorkStep(_ msg: PierMessage) -> Bool {
        guard let kind = msg.presentation?.kind else { return false }
        return kind == "reasoning" || kind == "tool" || kind == "plan"
    }

    private func rebuildRows(scrollToBottom: Bool) {
        var merged = messages
        let existingIds = Set(merged.map(\.id))
        let existingSourceIds = Set(merged.compactMap(\.sourceMessageId))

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

        var nextRows: [RowItem] = []
        var workBuffer: [PierMessage] = []
        let sessionWorking = (currentSession?.activity?.isActivelyWorking == true) || isAwaitingFirstReply
        let activitySince = currentSession?.activity?.since ?? currentSession?.activity?.waiting?.first?.since
        var lastPrecedingUserAt: String?

        func flushWorkBuffer(isTrailing: Bool, followingAssistantAt: String? = nil) {
            guard !workBuffer.isEmpty else { return }
            let groupId = "wg:" + workBuffer[0].id
            // Only the trailing WorkGroup of an actively working session pulses & ticks live;
            // historical WorkGroups stay steady with static duration.
            let isActive = isTrailing && sessionWorking
            let timing = PierWorkGroupTiming.compute(
                steps: workBuffer,
                precedingUserAt: lastPrecedingUserAt,
                followingAssistantAt: followingAssistantAt,
                activitySince: activitySince,
                isRunning: isActive
            )
            nextRows.append(.workGroup(id: groupId, steps: workBuffer, isRunning: isActive, timing: timing))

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

        var pendingUserImages: [PierMessagePresentation] = []
        var pendingUserImagesFirstId: String = ""

        func flushPendingUserImages() {
            guard !pendingUserImages.isEmpty else { return }
            let stripRow: RowItem = .userImageStrip(id: "ustrip:" + pendingUserImagesFirstId, attachments: pendingUserImages)
            // Place consecutive user-sent images in a compact horizontal thumbnail row ABOVE the user's text bubble (1:1 Antigravity App layout)
            if let lastIdx = nextRows.indices.last,
               case .message(let prevMsg) = nextRows[lastIdx],
               prevMsg.role == "user",
               prevMsg.presentation?.kind != "attachment" {
                nextRows.insert(stripRow, at: lastIdx)
            } else {
                nextRows.append(stripRow)
            }
            pendingUserImages.removeAll()
            pendingUserImagesFirstId = ""
        }

        for msg in merged {
            if isWorkStep(msg) {
                flushPendingUserImages()
                workBuffer.append(msg)
            } else {
                let isAssistantMsg = (msg.role != "user")
                flushWorkBuffer(isTrailing: false, followingAssistantAt: isAssistantMsg ? msg.at : nil)
                let kind = msg.presentation?.kind
                let isUserImg = (kind == "attachment") && ((msg.role == "user") || (msg.presentation?.imageSource == "input"))
                if isUserImg, let pres = msg.presentation {
                    if pendingUserImages.isEmpty { pendingUserImagesFirstId = msg.id }
                    pendingUserImages.append(pres)
                    continue
                }
                flushPendingUserImages()
                if kind == "attachment" || kind == "questions" || kind == "card" || kind == "visualization" || !msg.safeText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    nextRows.append(.message(msg))
                    if msg.role == "user" {
                        lastPrecedingUserAt = msg.at
                    } else {
                        lastPrecedingUserAt = nil
                    }
                }
            }
        }
        flushPendingUserImages()
        flushWorkBuffer(isTrailing: true)

        if !optimisticSentImages.isEmpty {
            let optStrip: RowItem = .optimisticImageStrip(id: "ustrip:optimistic", images: optimisticSentImages)
            if let optId = optimisticUserMessage?.id,
               let optIdx = nextRows.firstIndex(where: {
                   if case .message(let m) = $0 { return m.id == optId }
                   return false
               }) {
                nextRows.insert(optStrip, at: optIdx)
            } else {
                nextRows.append(optStrip)
            }
        }

        for ap in approvals {
            nextRows.append(.approval(ap))
        }

        let brand = PierBrandNames.label(for: currentSession?.agent)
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
            nextRows.append(.creatingStatus(isError: false, title: "正在创建会话并启动 \(brand)…", subtitle: statusSub))
        } else if let err = creationError {
            nextRows.append(.creatingStatus(isError: true, title: "创建会话失败", subtitle: err))
        } else if liveMessages.isEmpty && approvals.isEmpty && sessionWorking {
            // Whenever the session is actively running or waiting on a background task/subagent,
            // and the bottom row is NOT already an active trailing WorkGroup or actively streaming provisional reply,
            // show a live pulsing & second-ticking "Working…" / waiting row right in the WorkGroup (`调用链`) slot!
            let alreadyHasActiveTrailingIndicator: Bool = {
                guard let last = nextRows.last else { return false }
                switch last {
                case .workGroup:
                    return true
                case .message(let m):
                    return m.role != "user" && m.provisional == true
                default:
                    return false
                }
            }()
            if !alreadyHasActiveTrailingIndicator {
                let tailMsgAt: String? = {
                    for item in nextRows.reversed() {
                        if case .message(let m) = item, let at = m.at { return at }
                    }
                    return nil
                }()
                let start = (isAwaitingFirstReply ? lastSendDate : nil)
                    ?? PierDateFormatter.parse(activitySince)
                    ?? PierDateFormatter.parse(currentSession?.activity?.focus?.since)
                    ?? PierDateFormatter.parse(tailMsgAt)
                    ?? PierDateFormatter.parse(lastPrecedingUserAt)
                    ?? Date()
                nextRows.append(.workGroup(
                    id: "wg:working-placeholder",
                    steps: [],
                    isRunning: true,
                    timing: PierWorkGroupTiming(startDate: start, staticDurationSeconds: nil)
                ))
            }
        }

        rows = nextRows
        lastMeasuredTableWidth = Int(tableView.bounds.width)
        tableView.reloadData()

        if scrollToBottom && !rows.isEmpty {
            scrollToBottomImmediate()
        }
    }

    // MARK: - Scrolling & Animated Jump-to-Bottom Capsule

    private var isNearBottom: Bool {
        let docH = tableView.bounds.height
        let clip = tableScrollView.contentView.bounds
        return docH <= clip.height + 40 || (clip.maxY >= docH - 120)
    }

    @objc private func didScrollTable() {
        MacSelectionActionBar.shared.dismiss()
        let docH = tableView.bounds.height
        let clip = tableScrollView.contentView.bounds
        let distance = docH - clip.maxY
        setJumpButtonVisible(distance > 240 && !rows.isEmpty)
    }

    private func setJumpButtonVisible(_ visible: Bool) {
        if visible && jumpToBottomPill.isHidden {
            jumpToBottomPill.isHidden = false
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.2
                jumpToBottomPill.animator().alphaValue = 1
            }
        } else if !visible && !jumpToBottomPill.isHidden {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.18
                jumpToBottomPill.animator().alphaValue = 0
            }, completionHandler: { [weak self] in
                self?.jumpToBottomPill.isHidden = true
            })
        }
    }

    @objc private func scrollToBottomAction() {
        scrollToBottomImmediate()
    }

    private func scrollToBottomImmediate() {
        guard !rows.isEmpty else { return }
        view.layoutSubtreeIfNeeded()
        tableView.scrollRowToVisible(rows.count - 1)
        let clip = tableScrollView.contentView
        let maxY = max(0, tableView.bounds.height - clip.bounds.height + tableScrollView.contentInsets.bottom)
        clip.scroll(to: NSPoint(x: 0, y: maxY))
        tableScrollView.reflectScrolledClipView(clip)
        setJumpButtonVisible(false)
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.rows.isEmpty else { return }
            let clip2 = self.tableScrollView.contentView
            let maxY2 = max(0, self.tableView.bounds.height - clip2.bounds.height + self.tableScrollView.contentInsets.bottom)
            clip2.scroll(to: NSPoint(x: 0, y: maxY2))
            self.tableScrollView.reflectScrolledClipView(clip2)
            self.setJumpButtonVisible(false)
        }
    }

    // MARK: - Ellipsis Menu, Messaging, Mentions & Image Attachments

    @objc private func didClickToggleAgy() {
        onToggleAgyPanel?()
    }

    @objc private func didClickEllipsisMenu() {
        guard let s = currentSession else { return }
        let menu = NSMenu()

        let isPinned = NodeStore.shared.isSessionPinned(s.id)
        let pinItem = NSMenuItem(title: isPinned ? "取消置顶会话" : "置顶会话", action: #selector(menuTogglePin), keyEquivalent: "")
        pinItem.target = self
        pinItem.image = NSImage(systemSymbolName: isPinned ? "pin.slash" : "pin", accessibilityDescription: nil)
        menu.addItem(pinItem)

        let agentLower = (s.agent ?? "").lowercased()
        if agentLower.contains("agy") || agentLower.contains("antigravity") {
            let agyItem = NSMenuItem(title: "Agy 面板（Side Chat / Sub / 文档）", action: #selector(didClickToggleAgy), keyEquivalent: "")
            agyItem.target = self
            agyItem.image = NSImage(systemSymbolName: "sidebar.right", accessibilityDescription: nil)
            menu.addItem(agyItem)
        }

        let refreshItem = NSMenuItem(title: "刷新会话", action: #selector(menuRefreshSession), keyEquivalent: "")
        refreshItem.target = self
        refreshItem.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: nil)
        menu.addItem(refreshItem)

        if let cursor = historyBeforeCursor, !cursor.isEmpty {
            let olderItem = NSMenuItem(title: "加载更早历史", action: #selector(menuLoadOlderHistory), keyEquivalent: "")
            olderItem.target = self
            olderItem.image = NSImage(systemSymbolName: "clock.arrow.circlepath", accessibilityDescription: nil)
            menu.addItem(olderItem)
        }

        if !permissionModes.isEmpty {
            let permParent = NSMenuItem(title: "调整权限模式", action: nil, keyEquivalent: "")
            permParent.image = NSImage(systemSymbolName: "shield", accessibilityDescription: nil)
            let permSub = NSMenu(title: "调整权限模式")
            for m in permissionModes {
                let pi = NSMenuItem(title: m.displayName, action: #selector(menuSelectPerm(_:)), keyEquivalent: "")
                pi.target = self
                pi.representedObject = m.id
                pi.state = (m.id == currentPermissionMode) ? .on : .off
                permSub.addItem(pi)
            }
            permParent.submenu = permSub
            menu.addItem(permParent)
        }

        let renameItem = NSMenuItem(title: "重命名会话…", action: #selector(menuPromptRename), keyEquivalent: "")
        renameItem.target = self
        renameItem.image = NSImage(systemSymbolName: "pencil", accessibilityDescription: nil)
        menu.addItem(renameItem)

        let copyItem = NSMenuItem(title: "复制会话 ID", action: #selector(menuCopySessionId), keyEquivalent: "")
        copyItem.target = self
        copyItem.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil)
        menu.addItem(copyItem)

        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: ellipsisBtn.bounds.height + 4), in: ellipsisBtn)
    }

    @objc private func menuRefreshSession() { fetchSessionDetail(scrollToBottom: false) }

    @objc private func menuTogglePin() { togglePinCurrentSession() }

    @objc private func menuLoadOlderHistory() {
        guard let sid = currentSession?.id, let cursor = historyBeforeCursor, !cursor.isEmpty else { return }
        Task {
            guard let older = try? await PierAPIClient.shared.readHistory(sessionId: sid, before: cursor, turns: 12) else { return }
            await MainActor.run { [weak self] in
                guard let self, self.currentSession?.id == sid else { return }
                self.historyBeforeCursor = older.history?.before
                let existing = Set(self.messages.map(\.id))
                let prepended = older.messages.filter { !existing.contains($0.id) }
                if !prepended.isEmpty {
                    self.messages = prepended + self.messages
                    self.rebuildRows(scrollToBottom: false)
                }
            }
        }
    }

    @objc private func menuSelectPerm(_ sender: NSMenuItem) {
        guard let sid = currentSession?.id,
              let mode = sender.representedObject as? String,
              permissionModes.contains(where: { $0.id == mode }) else { return }
        let prev = currentPermissionMode
        currentPermissionMode = mode
        Task {
            do {
                try await PierAPIClient.shared.setPermissionMode(sessionId: sid, mode: mode)
            } catch {
                await MainActor.run { [weak self] in
                    guard let self, self.currentSession?.id == sid else { return }
                    self.currentPermissionMode = prev
                    let alert = NSAlert()
                    alert.alertStyle = .warning
                    alert.messageText = "切换权限模式失败"
                    alert.informativeText = error.localizedDescription
                    if let w = self.view.window { alert.beginSheetModal(for: w) }
                }
            }
        }
    }

    @objc private func menuPromptRename() {
        guard let s = currentSession, let win = view.window else { return }
        let alert = NSAlert()
        alert.messageText = "重命名会话"
        alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "取消")
        let tf = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        tf.stringValue = s.displayTitle
        alert.accessoryView = tf
        alert.beginSheetModal(for: win) { [weak self] resp in
            guard resp == .alertFirstButtonReturn else { return }
            let val = tf.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            Task {
                try? await PierAPIClient.shared.patchSession(id: s.id, title: val)
                await MainActor.run {
                    NotificationCenter.default.post(name: .pierSessionsShouldRefresh, object: nil)
                    self?.fetchSessionDetail(scrollToBottom: false)
                }
            }
        }
    }

    @objc private func menuCopySessionId() {
        guard let id = currentSession?.id else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(id, forType: .string)
    }

    private func sendMessage(text: String) {
        guard !isCreatingSession, pendingCreation == nil, let sid = currentSession?.id else { return }
        let selectedImgs = composerBar.selectedImages
        let images = selectedImgs.map(\.payload)
        let localPreviewImages = selectedImgs.map(\.image)
        let mentions = composerBar.selectedMentions
        guard !text.isEmpty || !images.isEmpty || !mentions.isEmpty else { return }

        let sendTime = Date()
        lastSendDate = sendTime
        preSendMessageCount = messages.count
        preSendLastMessageId = messages.last?.id
        optimisticSentImages = localPreviewImages

        let displayText: String = {
            if !text.isEmpty { return text }
            if !mentions.isEmpty {
                return mentions.map { "@\($0.title)" }.joined(separator: " ")
            }
            return ""
        }()

        if !displayText.isEmpty {
            optimisticUserMessage = PierMessage(
                id: "optimistic-\(UUID().uuidString)",
                turnId: nil,
                sourceMessageId: nil,
                role: "user",
                phase: nil,
                at: ISO8601DateFormatter().string(from: sendTime),
                text: displayText,
                presentation: nil,
                provisional: true,
                streamInterrupted: nil
            )
        } else {
            optimisticUserMessage = nil
        }

        isAwaitingFirstReply = true
        composerBar.clearDraft()
        composerBar.setBusy(true)
        updateNavTitle()
        rebuildRows(scrollToBottom: true)

        let steerTurnId: String? = {
            guard let t = detail?.steerableTurnId, !t.isEmpty,
                  currentSession?.activity?.isRunning == true else { return nil }
            return t
        }()
        let deliveryPayload: [String: Any]? = steerTurnId.map { ["mode": "steer", "turnId": $0] }

        // Build reply settings strictly matching Pier's runtime contracts:
        // 1. NEVER send `permissionMode` on `/messages` (permission changes use `/permission-mode` and Pier merges `session_permissions` server-side;
        //    sending `permissionMode` throws 409 `permission_mode_unavailable` on `agy-app` and `hub_upgrade_required` on federated nodes).
        // 2. NEVER send `settings` during active-turn `steer` (`runtime-claude` rejects settings on steer with 409 `reply_settings_unavailable`).
        // 3. On `agy-app`, only send `model` when the user explicitly chose one of the `agentapi` tier overrides (`pro`/`flash`/`flash_lite`).
        // 4. On `claude`/`codex`, always re-send authoritative `(model, effort)` on idle turns so `claude --resume` preserves `--effort max` across turns!
        let settingsPayload: [String: Any]? = {
            guard deliveryPayload == nil else { return nil }
            if let canCfg = detail?.canConfigureReply, canCfg == false { return nil }
            let agentLower = (currentSession?.agent ?? "").lowercased()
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
                await MainActor.run { [weak self] in
                    self?.composerBar.setBusy(false)
                    NotificationCenter.default.post(name: .pierSessionsShouldRefresh, object: nil)
                    self?.fetchSessionDetail(scrollToBottom: true)
                    self?.schedulePostSendCatchupPolls()
                }
            } catch {
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.postSendPollTask?.cancel()
                    self.optimisticUserMessage = nil
                    self.optimisticSentImages.removeAll()
                    self.isAwaitingFirstReply = false
                    self.composerBar.setBusy(false)
                    self.composerBar.setDraftText(text)
                    self.updateNavTitle()
                    self.rebuildRows(scrollToBottom: false)
                    let alert = NSAlert()
                    alert.alertStyle = .warning
                    alert.messageText = "发送失败"
                    alert.informativeText = error.localizedDescription
                    if let w = self.view.window { alert.beginSheetModal(for: w) }
                }
            }
        }
    }

    private func schedulePostSendCatchupPolls() {
        postSendPollTask?.cancel()
        postSendPollTask = Task { [weak self] in
            for delayNs: UInt64 in [400_000_000, 900_000_000, 1_600_000_000, 2_600_000_000, 4_200_000_000, 6_500_000_000] {
                try? await Task.sleep(nanoseconds: delayNs)
                guard !Task.isCancelled else { return }
                let shouldPoll = await MainActor.run { () -> Bool in
                    guard let self else { return false }
                    return self.isAwaitingFirstReply || self.optimisticUserMessage != nil || !self.optimisticSentImages.isEmpty
                }
                if !shouldPoll { return }
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.fetchSessionDetail(scrollToBottom: self.isNearBottom)
                }
            }
        }
    }

    private func interruptActiveTurn() {
        guard let sid = currentSession?.id, let turnId = detail?.interruptibleTurnId else { return }
        composerBar.setBusy(true)
        Task {
            try? await PierAPIClient.shared.interrupt(sessionId: sid, turnId: turnId)
            await MainActor.run { [weak self] in
                self?.composerBar.setBusy(false)
                self?.fetchSessionDetail(scrollToBottom: false)
            }
        }
    }

    private func openMentionPicker() {
        guard let sid = currentSession?.id else { return }
        let list = knownSessionsProvider?() ?? []
        let picker = MacMentionPickerSheetController(sessions: list, excludeSessionId: sid) { [weak self] mention in
            self?.composerBar.addMention(mention)
        }
        presentAsSheet(picker)
    }

    private func openImagePicker() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg, .webP]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK else { return }
        for url in panel.urls.prefix(3) {
            guard let img = NSImage(contentsOf: url),
                  let tiff = img.tiffRepresentation,
                  let rep = NSBitmapImageRep(data: tiff),
                  let jpeg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.78]) else { continue }
            composerBar.addImage(img, jpegData: jpeg)
        }
    }

    // MARK: - NSTableViewDataSource & Delegate

    func numberOfRows(in tableView: NSTableView) -> Int {
        rows.count
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        guard row >= 0 && row < rows.count else { return 32 }
        let contentW = floor(tableScrollView.contentSize.width)
        let w = max(280, contentW > 100 ? contentW : tableView.bounds.width)
        switch rows[row] {
        case .message(let msg):
            if let pres = msg.presentation {
                switch pres.kind {
                case "attachment": return MacAttachmentImageCellView.rowHeight
                case "questions": return MacQuestionCardCellView.measureHeight(presentation: pres)
                default: break
                }
            }
            if msg.role == "user" {
                return MacUserMessageCellView.measureSize(
                    cacheId: msg.id,
                    text: msg.safeText,
                    tableWidth: w,
                    useCenteredColumn: true
                ).rowHeight
            }
            let isLastAndRunning = (row == rows.count - 1) && (currentSession?.activity?.isRunning == true)
            let hasStatus = isLastAndRunning || (msg.provisional == true) || (msg.streamInterrupted == true)
            return MacAssistantMessageCellView.measureHeight(
                cacheId: msg.id,
                markdown: resolvedMessageText(msg),
                hasStatus: hasStatus,
                tableWidth: w,
                useCenteredColumn: true
            )

        case .userImageStrip, .optimisticImageStrip:
            return MacUserImageStripCellView.rowHeight

        case .workGroup(let gid, let steps, let isRunning, _):
            let extraCount: Int = {
                guard isRunning, currentSession?.activity?.isRunning != true else { return 0 }
                return resolveActiveWaitingPresentation(existingStepsCount: steps.count).extraSteps.count
            }()
            return MacWorkGroupCellView.measuredHeight(
                stepCount: steps.count + extraCount,
                isExpanded: expandedWorkGroupIds.contains(gid),
                isViewingSingleStep: workGroupViewingSingleStep.contains(gid)
            )

        case .diffSummary:
            return MacDiffSummaryCellView.rowHeight

        case .approval:
            return MacApprovalCellView.rowHeight

        case .creatingStatus:
            return MacCreatingStatusCellView.rowHeight
        }
    }

    private func resolvedMessageText(_ msg: PierMessage) -> String {
        if let pres = msg.presentation {
            if pres.kind == "card" {
                return pres.card?.summary ?? pres.card?.title ?? msg.safeText
            }
            if pres.kind == "visualization" {
                return "📊 可视化看板：\(pres.title ?? "交互图表")"
            }
        }
        return msg.safeText
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row >= 0 && row < rows.count else { return nil }
        switch rows[row] {
        case .creatingStatus(let isError, let title, let subtitle):
            let id = NSUserInterfaceItemIdentifier("MacCreatingStatusCell")
            let cell = (tableView.makeView(withIdentifier: id, owner: nil) as? MacCreatingStatusCellView)
                ?? { let c = MacCreatingStatusCellView(); c.identifier = id; return c }()
            let matchedDisplay = availableModels.first(where: { $0.id == selectedModelId })?.displayName ?? pendingModelDisplayName
            let logo = MacBrandLogo.image(
                forModel: selectedModelId,
                displayName: matchedDisplay,
                fallbackAgent: currentSession?.agent,
                size: 18
            )
            cell.configure(
                isError: isError,
                title: title,
                subtitle: subtitle,
                logo: logo,
                onRetry: isError && pendingCreation != nil ? { [weak self] in
                    self?.executePendingCreation()
                } : nil
            )
            return cell

        case .message(let msg):
            if let pres = msg.presentation {
                if pres.kind == "attachment", let sid = currentSession?.id {
                    let id = NSUserInterfaceItemIdentifier("MacAttachmentCell")
                    let cell = (tableView.makeView(withIdentifier: id, owner: nil) as? MacAttachmentImageCellView)
                        ?? { let c = MacAttachmentImageCellView(); c.identifier = id; return c }()
                    let isUserImg = (msg.role == "user") || (pres.imageSource == "input")
                    cell.configure(sessionId: sid, presentation: pres, isUser: isUserImg, cache: attachmentImageCache)
                    cell.onTapImage = { [weak self] in
                        self?.presentFullImagePreview(sessionId: sid, presentation: pres)
                    }
                    return cell
                }
                if pres.kind == "questions", let sid = currentSession?.id {
                    let id = NSUserInterfaceItemIdentifier("MacQuestionCell")
                    let cell = (tableView.makeView(withIdentifier: id, owner: nil) as? MacQuestionCardCellView)
                        ?? { let c = MacQuestionCardCellView(); c.identifier = id; return c }()
                    let qKey = pres.key ?? msg.id
                    cell.configure(
                        presentation: pres,
                        onSelectOption: { [weak self] qid, val in
                            self?.submitQuestionAnswer(sessionId: sid, key: qKey, action: "submit", answers: [qid: [val]])
                        },
                        onSkip: { [weak self] in
                            self?.submitQuestionAnswer(sessionId: sid, key: qKey, action: "skip", answers: nil)
                        }
                    )
                    return cell
                }
            }

            if msg.role == "user" {
                let id = NSUserInterfaceItemIdentifier("MacUserCell")
                let cell = (tableView.makeView(withIdentifier: id, owner: nil) as? MacUserMessageCellView)
                    ?? { let c = MacUserMessageCellView(); c.identifier = id; return c }()
                cell.useCenteredChatColumn = true
                cell.configure(id: msg.id, text: msg.safeText, at: msg.at)
                return cell
            } else {
                let id = NSUserInterfaceItemIdentifier("MacAssistantCell")
                let cell = (tableView.makeView(withIdentifier: id, owner: nil) as? MacAssistantMessageCellView)
                    ?? { let c = MacAssistantMessageCellView(); c.identifier = id; return c }()
                cell.useCenteredChatColumn = true
                let isLastAndRunning = (row == rows.count - 1) && (currentSession?.activity?.isRunning == true)
                cell.configure(
                    markdown: resolvedMessageText(msg),
                    isStreaming: isLastAndRunning || msg.provisional == true,
                    isInterrupted: msg.streamInterrupted == true
                )
                return cell
            }

        case .optimisticImageStrip(_, let localImages):
            let id = NSUserInterfaceItemIdentifier("MacUserImageStripCell")
            let cell = (tableView.makeView(withIdentifier: id, owner: nil) as? MacUserImageStripCellView)
                ?? { let c = MacUserImageStripCellView(); c.identifier = id; return c }()
            cell.configure(localImages: localImages)
            cell.onTapLocalImage = { [weak self] img in
                self?.presentDirectImagePreview(title: "已发送图片预览", image: img)
            }
            return cell

        case .userImageStrip(_, let attachments):
            let id = NSUserInterfaceItemIdentifier("MacUserImageStripCell")
            let cell = (tableView.makeView(withIdentifier: id, owner: nil) as? MacUserImageStripCellView)
                ?? { let c = MacUserImageStripCellView(); c.identifier = id; return c }()
            let sid = currentSession?.id ?? ""
            cell.configure(sessionId: sid, attachments: attachments, cache: attachmentImageCache)
            cell.onTapAttachment = { [weak self] pres in
                guard !sid.isEmpty else { return }
                self?.presentFullImagePreview(sessionId: sid, presentation: pres)
            }
            return cell

        case .workGroup(let gid, let steps, let isRunning, let timing):
            let id = NSUserInterfaceItemIdentifier("MacWorkGroupCell")
            let cell = (tableView.makeView(withIdentifier: id, owner: nil) as? MacWorkGroupCellView)
                ?? { let c = MacWorkGroupCellView(); c.identifier = id; return c }()
            cell.useCenteredChatColumn = true
            let sid = currentSession?.id ?? ""
            let act = currentSession?.activity
            let liveFocus = isRunning ? act?.focus?.text : nil
            let isWaitingBackground = isRunning && (act?.isRunning != true)
            let waitPres = isWaitingBackground
                ? resolveActiveWaitingPresentation(existingStepsCount: steps.count)
                : (overrideHeader: nil, extraSteps: [], sheetTitle: nil, subagentId: nil)
            let waitingText = isWaitingBackground ? act?.waitingSummary : nil
            let header = waitPres.overrideHeader ?? MacWorkGroupDescriber.summarizePierSteps(
                steps,
                isRunning: isRunning,
                liveFocusText: liveFocus,
                waitingSummary: waitingText
            )
            let unifiedSteps = steps.map { MacWorkStepItem.fromPierMessage($0, sessionId: sid, groupIsRunning: isRunning) } + waitPres.extraSteps
            let isExpanded = expandedWorkGroupIds.contains(gid)

            cell.configure(
                header: header,
                steps: unifiedSteps,
                pierMessages: steps,
                cachedBodies: cachedToolBodies,
                timing: timing,
                isRunning: isRunning,
                isExpanded: isExpanded,
                customSheetTitle: waitPres.sheetTitle,
                hasSubagentJump: waitPres.subagentId != nil
            )
            if let subId = waitPres.subagentId {
                cell.onOpenSubagent = {
                    NotificationCenter.default.post(
                        name: .pierOpenConversationLinkRequested,
                        object: nil,
                        userInfo: ["conversationId": subId]
                    )
                }
            } else {
                cell.onOpenSubagent = nil
            }
            cell.onToggleExpand = { [weak self, weak cell] in
                guard let self else { return }
                guard let idx = self.rows.firstIndex(where: {
                    if case .workGroup(let id, _, _, _) = $0 { return id == gid }
                    return false
                }) else { return }
                self.toggleWorkGroupExpansion(gid: gid, rowIndex: idx, cell: cell)
            }
            cell.onDetailModeChanged = { [weak self, weak tableView] inSingleStep in
                guard let self, let tableView else { return }
                if inSingleStep {
                    self.workGroupViewingSingleStep.insert(gid)
                } else {
                    self.workGroupViewingSingleStep.remove(gid)
                }
                if let idx = self.rows.firstIndex(where: {
                    if case .workGroup(let id, _, _, _) = $0 { return id == gid }
                    return false
                }) {
                    tableView.noteHeightOfRows(withIndexesChanged: IndexSet(integer: idx))
                }
            }
            cell.onCacheToolBody = { [weak self] stepId, body in
                self?.cachedToolBodies[stepId] = body
            }
            cell.onRequestPopover = { [weak self, weak cell] stepItems, msgsMap, bodies in
                guard let self, let cell else { return }
                self.presentWorkGroupPopover(from: cell, steps: stepItems, msgsMap: msgsMap, bodies: bodies)
            }
            return cell

        case .diffSummary(_, let changes):
            let id = NSUserInterfaceItemIdentifier("MacDiffCell")
            let cell = (tableView.makeView(withIdentifier: id, owner: nil) as? MacDiffSummaryCellView)
                ?? { let c = MacDiffSummaryCellView(); c.identifier = id; return c }()
            cell.configure(changes: changes)
            cell.onOpenDiff = { [weak self] in
                self?.onOpenDiffSheet?(changes)
            }
            return cell

        case .approval(let approval):
            let id = NSUserInterfaceItemIdentifier("MacApprovalCell")
            let cell = (tableView.makeView(withIdentifier: id, owner: nil) as? MacApprovalCellView)
                ?? { let c = MacApprovalCellView(); c.identifier = id; return c }()
            cell.configure(approval: approval, isSubmitting: submittingApprovalKeys.contains(approval.key))
            cell.onDecision = { [weak self] decision in
                self?.submitApproval(approval, decision: decision)
            }
            return cell
        }
    }

    private func toggleWorkGroupExpansion(gid: String, rowIndex idx: Int, cell: MacWorkGroupCellView?) {
        let nowExpanded: Bool
        if expandedWorkGroupIds.contains(gid) {
            expandedWorkGroupIds.remove(gid)
            workGroupViewingSingleStep.remove(gid)
            nowExpanded = false
        } else {
            expandedWorkGroupIds.insert(gid)
            nowExpanded = true
        }
        cell?.setExpandedAnimated(nowExpanded)

        // Synchronize `tableView.frame.height` immediately before computing scroll bounds inside the animation group,
        // because `noteHeightOfRows` defers resizing `tableView.frame.height` until the next layout pass!
        self.tableView.noteHeightOfRows(withIndexesChanged: IndexSet(integer: idx))
        let totalRows = self.rows.count
        let trueDocHeight = totalRows > 0 ? self.tableView.rect(ofRow: totalRows - 1).maxY : 0
        if abs(self.tableView.frame.height - trueDocHeight) > 0.5 {
            self.tableView.setFrameSize(NSSize(width: self.tableView.frame.width, height: trueDocHeight))
        }

        let clip = self.tableScrollView.contentView
        let insets = self.tableScrollView.contentInsets
        let curY = clip.bounds.origin.y
        let maxOriginY = max(-insets.top, trueDocHeight - clip.bounds.height + insets.bottom)

        var targetScrollY: CGFloat?
        if nowExpanded {
            let rowRect = self.tableView.rect(ofRow: idx)
            let visibleBottom = curY + clip.bounds.height - insets.bottom
            if rowRect.maxY + 12 > visibleBottom {
                var targetY = rowRect.maxY + 12 - (clip.bounds.height - insets.bottom)
                targetY = min(targetY, rowRect.minY - insets.top - 6)
                targetY = max(-insets.top, min(maxOriginY, targetY))
                if abs(targetY - curY) > 1 {
                    targetScrollY = targetY
                }
            }
        } else if curY > maxOriginY {
            targetScrollY = maxOriginY
        }

        if let targetScrollY {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.25
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                clip.animator().setBoundsOrigin(NSPoint(x: 0, y: targetScrollY))
            }, completionHandler: { [weak self] in
                guard let self else { return }
                self.tableScrollView.reflectScrolledClipView(self.tableScrollView.contentView)
                self.didScrollTable()
            })
        } else {
            self.tableScrollView.reflectScrolledClipView(clip)
            self.didScrollTable()
        }
    }

    private func presentWorkGroupPopover(
        from anchorView: NSView,
        steps: [MacWorkStepItem],
        msgsMap: [String: PierMessage],
        bodies: [String: PierToolBodyResponse]
    ) {
        activePopover?.close()
        let vc = MacWorkGroupPopoverController(
            steps: steps,
            pierMessagesById: msgsMap,
            loadedBodies: bodies,
            onCacheBody: { [weak self] id, b in self?.cachedToolBodies[id] = b }
        )
        let pop = NSPopover()
        pop.behavior = .semitransient
        pop.contentSize = NSSize(width: 680, height: 440)
        pop.contentViewController = vc
        pop.show(relativeTo: anchorView.bounds, of: anchorView, preferredEdge: .minX)
        activePopover = pop
    }

    private func submitApproval(_ approval: PierApproval, decision: String) {
        guard let sid = currentSession?.id, !submittingApprovalKeys.contains(approval.key) else { return }
        submittingApprovalKeys.insert(approval.key)
        tableView.reloadData()
        Task {
            try? await PierAPIClient.shared.decideApproval(sessionId: sid, key: approval.key, decision: decision)
            await MainActor.run { [weak self] in
                self?.submittingApprovalKeys.remove(approval.key)
                self?.fetchSessionDetail(scrollToBottom: true)
            }
        }
    }

    private func submitQuestionAnswer(sessionId: String, key: String, action: String, answers: [String: [String]]?) {
        Task {
            try? await PierAPIClient.shared.answerQuestion(sessionId: sessionId, key: key, action: action, answers: answers)
            await MainActor.run { [weak self] in
                self?.fetchSessionDetail(scrollToBottom: true)
            }
        }
    }

    private func presentDirectImagePreview(title: String, image: NSImage) {
        let vc = MacImagePreviewSheetController(titleText: title, initialImage: image)
        presentAsSheet(vc)
    }

    private func presentFullImagePreview(sessionId: String, presentation: PierMessagePresentation) {
        guard let key = presentation.imageKey, !key.isEmpty else { return }
        let vc = MacImagePreviewSheetController(
            titleText: presentation.name ?? "图片预览",
            initialImage: attachmentImageCache.object(forKey: "\(sessionId)/\(key)" as NSString)
        )
        presentAsSheet(vc)
        Task {
            if let fullData = try? await PierAPIClient.shared.fetchImage(sessionId: sessionId, imageKey: key, full: true),
               let fullImg = NSImage(data: fullData) {
                await MainActor.run { vc.updateImage(fullImg) }
            }
        }
    }
}

private final class MacImagePreviewSheetController: NSViewController {
    private let titleText: String
    private let imageView = NSImageView()

    init(titleText: String, initialImage: NSImage?) {
        self.titleText = titleText
        super.init(nibName: nil, bundle: nil)
        self.imageView.image = initialImage
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func loadView() {
        let root = MacThemedView(frame: NSRect(x: 0, y: 0, width: 780, height: 560))
        root.backgroundFillColor = MacTheme.canvasBase
        let title = NSTextField.makeLabel(titleText, font: .systemFont(ofSize: 13.5, weight: .semibold))
        let closeBtn = NSButton(title: "关闭", target: self, action: #selector(didTapClose))
        closeBtn.bezelStyle = .rounded
        closeBtn.keyEquivalent = "\u{1b}"
        imageView.imageScaling = .scaleProportionallyUpOrDown
        [title, closeBtn, imageView].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview($0)
        }
        NSLayoutConstraint.activate([
            title.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 18),
            title.topAnchor.constraint(equalTo: root.topAnchor, constant: 14),
            closeBtn.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
            closeBtn.centerYAnchor.constraint(equalTo: title.centerYAnchor),
            imageView.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 12),
            imageView.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
            imageView.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
            imageView.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -16)
        ])
        self.view = root
    }

    func updateImage(_ image: NSImage) {
        imageView.image = image
    }

    @objc private func didTapClose() {
        dismiss(nil)
    }
}
