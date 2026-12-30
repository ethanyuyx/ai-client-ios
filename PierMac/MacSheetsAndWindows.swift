import AppKit

// MARK: - Shared `PendingSessionCreation` (1:1 Port of iOS `NewSessionViewController.swift`)

struct PendingSessionCreation {
    let agent: String
    let cwd: String
    let prompt: String
    let title: String?
    let provider: String?
    let model: String?
    let modelDisplayName: String?
    let effort: String?
    let effortDisplayName: String?
    let permissionMode: String?

    var settings: [String: Any] {
        var s: [String: Any] = [:]
        if let provider, !provider.isEmpty { s["provider"] = provider }
        if let model, !model.isEmpty { s["model"] = model }
        if let effort, !effort.isEmpty { s["effort"] = effort }
        if let permissionMode, !permissionMode.isEmpty { s["permissionMode"] = permissionMode }
        return s
    }

    var displayTitle: String {
        let t = (title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty { return t }
        let firstLine = prompt.split(whereSeparator: \.isNewline).first.map(String.init) ?? prompt
        return firstLine.count > 40 ? String(firstLine.prefix(40)) + "…" : firstLine
    }
}

// MARK: - 3-Pane Native NSSplitViewController

final class MacMainSplitViewController: NSSplitViewController {
    let sidebarVC = MacSidebarViewController()
    let chatVC = MacChatViewController()
    let agyVC = MacAgyInspectorViewController()

    private var sidebarItem: NSSplitViewItem!
    private var chatItem: NSSplitViewItem!
    private var agyItem: NSSplitViewItem!

    override func viewDidLoad() {
        super.viewDidLoad()
        splitView.dividerStyle = .thin

        sidebarItem = NSSplitViewItem(viewController: sidebarVC)
        sidebarItem.minimumThickness = 180
        sidebarItem.maximumThickness = 380
        sidebarItem.canCollapse = true
        sidebarItem.holdingPriority = .init(260)

        chatItem = NSSplitViewItem(viewController: chatVC)
        chatItem.minimumThickness = 300
        chatItem.holdingPriority = .defaultLow

        agyItem = NSSplitViewItem(viewController: agyVC)
        agyItem.minimumThickness = 260
        agyItem.maximumThickness = 900
        agyItem.canCollapse = true
        agyItem.holdingPriority = .init(255)
        agyItem.isCollapsed = true

        addSplitViewItem(sidebarItem)
        addSplitViewItem(chatItem)
        addSplitViewItem(agyItem)

        sidebarVC.onSelectSession = { [weak self] session in
            self?.chatVC.loadSession(session)
        }
        sidebarVC.onRequestNewSession = { [weak self] in
            self?.presentNewSessionSheet()
        }
        sidebarVC.onRequestSettings = { [weak self] in
            self?.presentSettingsSheet()
        }

        chatVC.knownSessionsProvider = { [weak self] in
            self?.sidebarVC.currentSessionsSnapshot ?? []
        }
        chatVC.onToggleAgyPanel = { [weak self] in
            self?.toggleAgyPanel()
        }
        chatVC.onAgySessionChanged = { [weak self] activeSession in
            guard let self else { return }
            self.agyVC.bindSession(activeSession)
            let lower = (activeSession?.agent ?? "").lowercased()
            let isAgy = lower.contains("agy") || lower.contains("antigravity")
            if !isAgy {
                self.agyItem.isCollapsed = true
            }
        }
        chatVC.onOpenDiffSheet = { [weak self] changes in
            self?.presentDiffSheet(changes: changes)
        }
        chatVC.onRequestStartSideChat = { [weak self] quoted in
            self?.presentStartSideChatSheet(quotedText: quoted)
        }

        agyVC.onCountsUpdated = { [weak self] counts in
            self?.chatVC.updateAgyCountsBadge(counts)
        }
        agyVC.onRequestNewSideChatSheet = { [weak self] in
            self?.presentStartSideChatSheet(quotedText: nil)
        }
        agyVC.onRequestCollapsePanel = { [weak self] in
            self?.agyItem.animator().isCollapsed = true
        }

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleOpenConversationLink(_:)),
            name: .pierOpenConversationLinkRequested,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleOpenFileLink(_:)),
            name: .pierOpenFileLinkRequested,
            object: nil
        )
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    private func expandRightPanelIfNeeded(preferredMinWidth: CGFloat = 450) {
        let wasCollapsed = agyItem.isCollapsed
        if wasCollapsed {
            agyItem.animator().isCollapsed = false
        }
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.agyItem.isCollapsed else { return }
            let totalW = self.splitView.bounds.width
            let curAgyW = self.agyVC.view.frame.width
            if totalW >= 1050 && (wasCollapsed || curAgyW < preferredMinWidth) {
                let targetAgyW = min(preferredMinWidth, floor(totalW * 0.42))
                let dividerIndex = self.splitView.subviews.count - 2
                if dividerIndex >= 0 {
                    self.splitView.setPosition(totalW - targetAgyW, ofDividerAt: dividerIndex)
                }
            }
        }
    }

    @objc private func handleOpenFileLink(_ note: Notification) {
        let rawURL = (note.userInfo?["url"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let rawPath = (note.userInfo?["path"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let fragment = (note.userInfo?["fragment"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let target = !rawURL.isEmpty ? rawURL : rawPath
        guard !target.isEmpty else { return }
        expandRightPanelIfNeeded(preferredMinWidth: 460)
        agyVC.openLinkedFile(rawPath: target, baseDir: nil, fragment: fragment)
    }

    @objc private func handleOpenConversationLink(_ note: Notification) {
        guard let convId = (note.userInfo?["conversationId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !convId.isEmpty else { return }

        // 1. Check if convId is a top-level session in the sidebar
        if let topSession = sidebarVC.currentSessionsSnapshot.first(where: {
            $0.id.caseInsensitiveCompare(convId) == .orderedSame || ($0.nativeId ?? "").caseInsensitiveCompare(convId) == .orderedSame
        }) {
            sidebarVC.selectSessionById(topSession.id)
            return
        }

        // 2. Otherwise it is a child Sub-agent or Side Question of the current Antigravity session -> open right panel directly!
        if agyItem.isCollapsed {
            agyItem.animator().isCollapsed = false
        }
        agyVC.openConversationTarget(conversationId: convId)
    }

    func toggleAgyPanel() {
        agyItem.animator().isCollapsed.toggle()
    }

    func refreshAll() {
        sidebarVC.reloadSessions()
        chatVC.refreshCurrentSession()
    }

    func togglePinCurrentSession() {
        chatVC.togglePinCurrentSession()
    }

    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(NSText.paste(_:)) {
            return chatVC.validateUserInterfaceItem(item)
        }
        return super.validateUserInterfaceItem(item)
    }

    @objc func paste(_ sender: Any?) {
        chatVC.paste(sender)
    }

    func focusSearch() {
        if sidebarItem.isCollapsed {
            sidebarItem.animator().isCollapsed = false
        }
        sidebarVC.focusSearchField()
    }

    func presentNewSessionSheet() {
        let sheet = MacNewSessionSheetController { [weak self] pending in
            self?.chatVC.startPendingSession(pending)
        }
        presentAsSheet(sheet)
    }

    func presentSettingsSheet() {
        let sheet = MacSettingsSheetController()
        presentAsSheet(sheet)
    }

    func presentDiffSheet(changes: [PierFileChange]) {
        let sheet = MacDiffSheetController(changes: changes)
        presentAsSheet(sheet)
    }

    func presentStartSideChatSheet(quotedText: String?) {
        let sheet = MacStartSideChatSheetController(quotedText: quotedText) { [weak self] question in
            guard let self else { return }
            if self.agyItem.isCollapsed {
                self.agyItem.animator().isCollapsed = false
            }
            self.agyVC.createAndOpenSideChat(quotedText: quotedText, question: question)
        }
        presentAsSheet(sheet)
    }
}

// MARK: - Start Side Chat Sheet (from Text Selection or `+` Button)

final class MacStartSideChatSheetController: NSViewController {
    private let quotedText: String?
    private let onSubmit: (String) -> Void
    private let promptView = MacSubmitTextView()

    init(quotedText: String?, onSubmit: @escaping (String) -> Void) {
        self.quotedText = quotedText?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.onSubmit = onSubmit
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func loadView() {
        let hasQuote = (quotedText?.isEmpty == false)
        let root = MacThemedView(frame: NSRect(x: 0, y: 0, width: 480, height: hasQuote ? 270 : 195))
        root.backgroundFillColor = MacTheme.canvasBase
        self.view = root
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        let titleLbl = NSTextField.makeLabel("开启 Side Chat", font: .systemFont(ofSize: 15, weight: .bold))
        let subLbl = NSTextField.makeLabel("在不打断主会话执行的前提下开启独立旁路问答", font: .systemFont(ofSize: 12), color: MacTheme.textSecondary)

        let quoteCard = MacThemedView()
        quoteCard.backgroundFillColor = MacTheme.codeBlockFill
        quoteCard.borderStrokeColor = MacTheme.hairlineSeparator
        quoteCard.borderWidthValue = 0.5
        quoteCard.cornerRadiusValue = 10
        let quoteRail = MacThemedView()
        quoteRail.backgroundFillColor = MacTheme.accent
        quoteRail.cornerRadiusValue = 1.5
        let quoteLbl = NSTextField.makeLabel(quotedText ?? "", font: MacTypography.font(size: 12.5), color: MacTheme.textSecondary, lines: 3)
        [quoteRail, quoteLbl].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            quoteCard.addSubview($0)
        }
        NSLayoutConstraint.activate([
            quoteRail.leadingAnchor.constraint(equalTo: quoteCard.leadingAnchor, constant: 10),
            quoteRail.topAnchor.constraint(equalTo: quoteCard.topAnchor, constant: 8),
            quoteRail.bottomAnchor.constraint(equalTo: quoteCard.bottomAnchor, constant: -8),
            quoteRail.widthAnchor.constraint(equalToConstant: 3),
            quoteLbl.leadingAnchor.constraint(equalTo: quoteRail.trailingAnchor, constant: 9),
            quoteLbl.trailingAnchor.constraint(equalTo: quoteCard.trailingAnchor, constant: -10),
            quoteLbl.topAnchor.constraint(equalTo: quoteCard.topAnchor, constant: 8),
            quoteLbl.bottomAnchor.constraint(equalTo: quoteCard.bottomAnchor, constant: -8)
        ])
        let hasQuote = (quotedText?.isEmpty == false)
        quoteCard.isHidden = !hasQuote

        let inputBox = MacThemedView()
        inputBox.backgroundFillColor = MacTheme.cardElevatedFill
        inputBox.borderStrokeColor = MacTheme.hairlineSeparator
        inputBox.borderWidthValue = 0.5
        inputBox.cornerRadiusValue = 12

        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true

        promptView.drawsBackground = false
        promptView.isEditable = true
        promptView.isRichText = false
        promptView.font = MacTypography.font(size: 14)
        promptView.textColor = MacTheme.textPrimary
        promptView.placeholderString = hasQuote ? "针对这段引用提问（Enter 立即开启）…" : "输入你想在 Side Chat 讨论的问题…"
        promptView.textContainerInset = NSSize(width: 10, height: 8)
        promptView.onSubmit = { [weak self] in self?.didConfirm() }
        scroll.documentView = promptView
        scroll.translatesAutoresizingMaskIntoConstraints = false
        inputBox.addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: inputBox.topAnchor, constant: 2),
            scroll.leadingAnchor.constraint(equalTo: inputBox.leadingAnchor, constant: 2),
            scroll.trailingAnchor.constraint(equalTo: inputBox.trailingAnchor, constant: -2),
            scroll.bottomAnchor.constraint(equalTo: inputBox.bottomAnchor, constant: -2)
        ])

        let cancelBtn = NSButton(title: "取消", target: self, action: #selector(didCancel))
        cancelBtn.bezelStyle = .rounded
        cancelBtn.keyEquivalent = "\u{1b}"

        let startBtn = NSButton(title: "开启 Side Chat", target: self, action: #selector(didConfirm))
        startBtn.bezelStyle = .rounded
        startBtn.keyEquivalent = "\r"

        [titleLbl, subLbl, quoteCard, inputBox, cancelBtn, startBtn].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview($0)
        }

        var constraints: [NSLayoutConstraint] = [
            titleLbl.topAnchor.constraint(equalTo: view.topAnchor, constant: 18),
            titleLbl.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            subLbl.topAnchor.constraint(equalTo: titleLbl.bottomAnchor, constant: 3),
            subLbl.leadingAnchor.constraint(equalTo: titleLbl.leadingAnchor),
            inputBox.leadingAnchor.constraint(equalTo: titleLbl.leadingAnchor),
            inputBox.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            inputBox.heightAnchor.constraint(equalToConstant: 72),
            startBtn.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -16),
            startBtn.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            cancelBtn.centerYAnchor.constraint(equalTo: startBtn.centerYAnchor),
            cancelBtn.trailingAnchor.constraint(equalTo: startBtn.leadingAnchor, constant: -8)
        ]
        if hasQuote {
            constraints.append(contentsOf: [
                quoteCard.topAnchor.constraint(equalTo: subLbl.bottomAnchor, constant: 10),
                quoteCard.leadingAnchor.constraint(equalTo: titleLbl.leadingAnchor),
                quoteCard.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
                quoteCard.heightAnchor.constraint(lessThanOrEqualToConstant: 66),
                inputBox.topAnchor.constraint(equalTo: quoteCard.bottomAnchor, constant: 10)
            ])
        } else {
            constraints.append(inputBox.topAnchor.constraint(equalTo: subLbl.bottomAnchor, constant: 12))
        }
        NSLayoutConstraint.activate(constraints)
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        view.window?.makeFirstResponder(promptView)
    }

    @objc private func didCancel() { dismiss(nil) }

    @objc private func didConfirm() {
        let q = promptView.string.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalQ = q.isEmpty && (quotedText?.isEmpty == false) ? "请解释一下这段内容。" : q
        guard !finalQ.isEmpty else { return }
        onSubmit(finalQ)
        dismiss(nil)
    }
}

// MARK: - 1:1 Port of iOS `MentionPickerViewController`

final class MacMentionPickerSheetController: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    private let sessions: [PierSession]
    private var filtered: [PierSession]
    private let onPick: (PierMentionPayload) -> Void

    private let searchField = NSSearchField()
    private let tableView = NSTableView()

    init(sessions: [PierSession], excludeSessionId: String, onPick: @escaping (PierMentionPayload) -> Void) {
        let clean = sessions.filter { $0.id != excludeSessionId && $0.archived != true }
        self.sessions = clean
        self.filtered = clean
        self.onPick = onPick
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func loadView() {
        let root = MacThemedView(frame: NSRect(x: 0, y: 0, width: 480, height: 420))
        root.backgroundFillColor = MacTheme.canvasBase

        let title = NSTextField.makeLabel("引用其他会话 (@)", font: .systemFont(ofSize: 14.5, weight: .bold))
        let cancelBtn = NSButton(title: "取消", target: self, action: #selector(didCancel))
        cancelBtn.bezelStyle = .rounded
        cancelBtn.keyEquivalent = "\u{1b}"

        searchField.placeholderString = "搜索会话标题、设备或目录…"
        searchField.sendsSearchStringImmediately = true
        searchField.delegate = self

        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("m"))
        col.resizingMask = .autoresizingMask
        tableView.addTableColumn(col)
        tableView.headerView = nil
        tableView.rowHeight = 48
        tableView.backgroundColor = .clear
        tableView.dataSource = self
        tableView.delegate = self

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.documentView = tableView

        [title, cancelBtn, searchField, scroll].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview($0)
        }

        NSLayoutConstraint.activate([
            title.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 18),
            title.topAnchor.constraint(equalTo: root.topAnchor, constant: 16),
            cancelBtn.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
            cancelBtn.centerYAnchor.constraint(equalTo: title.centerYAnchor),

            searchField.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 12),
            searchField.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
            searchField.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),

            scroll.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 10),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: root.bottomAnchor)
        ])

        self.view = root
    }

    @objc private func didCancel() { dismiss(nil) }

    func controlTextDidChange(_ obj: Notification) {
        let q = searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        filtered = q.isEmpty ? sessions : sessions.filter {
            $0.displayTitle.lowercased().contains(q)
                || $0.deviceDisplayName.lowercased().contains(q)
                || ($0.cwd ?? "").lowercased().contains(q)
        }
        tableView.reloadData()
    }

    func numberOfRows(in tableView: NSTableView) -> Int { filtered.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row >= 0 && row < filtered.count else { return nil }
        let id = NSUserInterfaceItemIdentifier("MentionRow")
        let cell = (tableView.makeView(withIdentifier: id, owner: nil) as? NSTableCellView) ?? {
            let c = NSTableCellView()
            c.identifier = id
            let iv = NSImageView()
            let t = NSTextField.makeLabel("", font: .systemFont(ofSize: 13, weight: .semibold))
            let s = NSTextField.makeLabel("", font: .systemFont(ofSize: 11.5), color: MacTheme.textSecondary)
            [iv, t, s].forEach {
                $0.translatesAutoresizingMaskIntoConstraints = false
                c.addSubview($0)
            }
            c.imageView = iv
            c.textField = t
            s.identifier = NSUserInterfaceItemIdentifier("sub")
            NSLayoutConstraint.activate([
                iv.leadingAnchor.constraint(equalTo: c.leadingAnchor, constant: 16),
                iv.centerYAnchor.constraint(equalTo: c.centerYAnchor),
                iv.widthAnchor.constraint(equalToConstant: 16),
                iv.heightAnchor.constraint(equalToConstant: 16),
                t.leadingAnchor.constraint(equalTo: iv.trailingAnchor, constant: 10),
                t.trailingAnchor.constraint(equalTo: c.trailingAnchor, constant: -16),
                t.topAnchor.constraint(equalTo: c.topAnchor, constant: 6),
                s.leadingAnchor.constraint(equalTo: t.leadingAnchor),
                s.trailingAnchor.constraint(equalTo: t.trailingAnchor),
                s.topAnchor.constraint(equalTo: t.bottomAnchor, constant: 2)
            ])
            return c
        }()
        let s = filtered[row]
        cell.imageView?.image = MacBrandLogo.image(forAgent: s.agent, size: 16)
        cell.textField?.stringValue = s.displayTitle
        if let sub = cell.subviews.first(where: { $0.identifier?.rawValue == "sub" }) as? NSTextField {
            sub.stringValue = "\(PierBrandNames.label(for: s.agent)) · \(s.deviceDisplayName) · \(s.shortPath)"
        }
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let r = tableView.selectedRow
        guard r >= 0 && r < filtered.count else { return }
        let s = filtered[r]
        let payload = PierMentionPayload(
            sessionId: s.id,
            title: s.displayTitle,
            agent: s.agent,
            deviceName: s.device?.name,
            cwd: s.cwd,
            mode: "auto"
        )
        onPick(payload)
        dismiss(nil)
    }
}

// MARK: - 1:1 Port of iOS `NewSessionViewController` (Harness Pills + Provider Channel + Model + Effort + Suggested Dir Chips + Optimistic Handoff)

final class MacNewSessionSheetController: NSViewController {
    private let onSubmit: (PendingSessionCreation) -> Void

    private let harnessRow = NSStackView()
    private var harnessButtons: [(id: String, btn: NSButton)] = []
    private let providerBtn = NSButton()
    private let modelBtn = NSButton()
    private let effortBtn = NSButton()
    private let cwdField = NSTextField()
    private let browseBtn = NSButton(title: "浏览…", target: nil, action: nil)
    private let dirChipsScroll = MacNestedScrollView()
    private let dirChipsDoc = MacThemedView()
    private let titleField = NSTextField()
    private let promptTextView = NSTextView(frame: NSRect(x: 0, y: 0, width: 480, height: 110))
    private let statusLabel = NSTextField.makeLabel("", font: .systemFont(ofSize: 12), color: MacTheme.dangerRed)
    private let cancelBtn = NSButton(title: "取消", target: nil, action: nil)
    private let createBtn = NSButton(title: "创建", target: nil, action: nil)

    private var catalog: PierCreateCatalogResponse?
    private var runtimes: [PierRuntime] = []
    private var suggestedDirs: [PierDirectoryEntry] = []

    private var selectedAgentId: String
    private var selectedChannel: PierCreateChannel?
    private var availableModels: [PierModelOption] = []
    private var selectedModel: PierModelOption?
    private var selectedEffort: String?
    private var userTouchedModel = false
    private var userTouchedEffort = false
    private var autoBypassPermissionId: String?

    init(onSubmit: @escaping (PendingSessionCreation) -> Void) {
        self.onSubmit = onSubmit
        let saved = NodeStore.shared.createSessionPrefs()
        self.selectedAgentId = saved.lastAgentId ?? "codex"
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func loadView() {
        let root = MacThemedView(frame: NSRect(x: 0, y: 0, width: 540, height: 470))
        root.backgroundFillColor = MacTheme.canvasBase
        self.view = root
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        let heading = NSTextField.makeLabel("新建会话", font: .systemFont(ofSize: 15.5, weight: .bold))
        let hLbl = NSTextField.makeLabel("Agent Harness（默认完全放行权限）", font: .systemFont(ofSize: 12, weight: .semibold), color: MacTheme.textSecondary)
        let cLbl = NSTextField.makeLabel("通道与模型", font: .systemFont(ofSize: 12, weight: .semibold), color: MacTheme.textSecondary)
        let cwdLbl = NSTextField.makeLabel("工作目录（cwd）", font: .systemFont(ofSize: 12, weight: .semibold), color: MacTheme.textSecondary)
        let titleLbl = NSTextField.makeLabel("会话标题（可选）", font: .systemFont(ofSize: 12, weight: .semibold), color: MacTheme.textSecondary)
        let promptLbl = NSTextField.makeLabel("首条指令", font: .systemFont(ofSize: 12, weight: .semibold), color: MacTheme.textSecondary)

        harnessRow.orientation = .horizontal
        harnessRow.distribution = .fillEqually
        harnessRow.spacing = 8
        rebuildHarnessButtons(runtimes: [
            PierRuntime(id: "codex", label: "Codex", canCreate: true, canFork: true, canListModels: true, supportsPierMcp: true, boundCwd: nil, supportedWireApis: nil),
            PierRuntime(id: "claude", label: "Claude", canCreate: true, canFork: true, canListModels: true, supportsPierMcp: true, boundCwd: nil, supportedWireApis: nil)
        ])

        [providerBtn, modelBtn, effortBtn].forEach {
            $0.bezelStyle = .rounded
            $0.alignment = .left
            $0.imagePosition = .imageLeading
            $0.font = .systemFont(ofSize: 12.5, weight: .medium)
            $0.target = self
        }
        providerBtn.title = "通道：加载中…"
        providerBtn.action = #selector(didClickProvider)
        modelBtn.title = "模型：加载中…"
        modelBtn.action = #selector(didClickModel)
        effortBtn.title = "推理：默认"
        effortBtn.action = #selector(didClickEffort)

        let prefs = NodeStore.shared.createSessionPrefs()
        cwdField.stringValue = prefs.lastCwd ?? ""
        cwdField.placeholderString = "/Users/..."
        titleField.placeholderString = "留空则自动生成"

        browseBtn.bezelStyle = .rounded
        browseBtn.target = self
        browseBtn.action = #selector(didBrowseFolder)

        dirChipsScroll.drawsBackground = false
        dirChipsScroll.hasHorizontalScroller = false
        dirChipsScroll.hasVerticalScroller = false
        dirChipsScroll.documentView = dirChipsDoc

        let promptScroll = NSScrollView()
        promptScroll.hasVerticalScroller = true
        promptScroll.borderType = .bezelBorder
        promptTextView.font = .systemFont(ofSize: 13.5)
        promptTextView.isRichText = false
        promptTextView.allowsUndo = true
        promptTextView.textContainerInset = NSSize(width: 8, height: 8)
        promptTextView.autoresizingMask = [.width]
        promptScroll.documentView = promptTextView

        cancelBtn.bezelStyle = .rounded
        cancelBtn.keyEquivalent = "\u{1b}"
        cancelBtn.target = self
        cancelBtn.action = #selector(didCancel)

        createBtn.bezelStyle = .rounded
        createBtn.keyEquivalent = "\r"
        createBtn.target = self
        createBtn.action = #selector(didCreate)

        [heading, hLbl, harnessRow, cLbl, providerBtn, modelBtn, effortBtn, cwdLbl, cwdField, browseBtn, dirChipsScroll, titleLbl, titleField, promptLbl, promptScroll, statusLabel, cancelBtn, createBtn].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview($0)
        }

        NSLayoutConstraint.activate([
            heading.topAnchor.constraint(equalTo: view.topAnchor, constant: 16),
            heading.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),

            hLbl.topAnchor.constraint(equalTo: heading.bottomAnchor, constant: 12),
            hLbl.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            harnessRow.topAnchor.constraint(equalTo: hLbl.bottomAnchor, constant: 6),
            harnessRow.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            harnessRow.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            harnessRow.heightAnchor.constraint(equalToConstant: 30),

            cLbl.topAnchor.constraint(equalTo: harnessRow.bottomAnchor, constant: 12),
            cLbl.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            providerBtn.topAnchor.constraint(equalTo: cLbl.bottomAnchor, constant: 6),
            providerBtn.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            providerBtn.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),

            modelBtn.topAnchor.constraint(equalTo: providerBtn.bottomAnchor, constant: 6),
            modelBtn.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            modelBtn.widthAnchor.constraint(equalToConstant: 320),

            effortBtn.centerYAnchor.constraint(equalTo: modelBtn.centerYAnchor),
            effortBtn.leadingAnchor.constraint(equalTo: modelBtn.trailingAnchor, constant: 8),
            effortBtn.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),

            cwdLbl.topAnchor.constraint(equalTo: modelBtn.bottomAnchor, constant: 12),
            cwdLbl.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            cwdField.topAnchor.constraint(equalTo: cwdLbl.bottomAnchor, constant: 6),
            cwdField.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            cwdField.trailingAnchor.constraint(equalTo: browseBtn.leadingAnchor, constant: -8),
            browseBtn.centerYAnchor.constraint(equalTo: cwdField.centerYAnchor),
            browseBtn.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),

            dirChipsScroll.topAnchor.constraint(equalTo: cwdField.bottomAnchor, constant: 6),
            dirChipsScroll.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            dirChipsScroll.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            dirChipsScroll.heightAnchor.constraint(equalToConstant: 26),

            titleLbl.topAnchor.constraint(equalTo: dirChipsScroll.bottomAnchor, constant: 10),
            titleLbl.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            titleField.topAnchor.constraint(equalTo: titleLbl.bottomAnchor, constant: 6),
            titleField.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            titleField.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),

            promptLbl.topAnchor.constraint(equalTo: titleField.bottomAnchor, constant: 12),
            promptLbl.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            promptScroll.topAnchor.constraint(equalTo: promptLbl.bottomAnchor, constant: 6),
            promptScroll.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            promptScroll.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            promptScroll.heightAnchor.constraint(equalToConstant: 96),

            statusLabel.centerYAnchor.constraint(equalTo: createBtn.centerYAnchor),
            statusLabel.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            statusLabel.trailingAnchor.constraint(lessThanOrEqualTo: cancelBtn.leadingAnchor, constant: -10),

            createBtn.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -14),
            createBtn.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            cancelBtn.centerYAnchor.constraint(equalTo: createBtn.centerYAnchor),
            cancelBtn.trailingAnchor.constraint(equalTo: createBtn.leadingAnchor, constant: -8)
        ])

        loadCatalogAndDirectories()
    }

    private static func channelPrefKey(agent: String, providerId: String?) -> String {
        "\(agent)::\(providerId ?? "native")"
    }

    private static func modelEffortPrefKey(channelKey: String, modelId: String) -> String {
        "\(channelKey)::\(modelId)"
    }

    private func rebuildHarnessButtons(runtimes list: [PierRuntime]) {
        harnessRow.arrangedSubviews.forEach {
            harnessRow.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        harnessButtons.removeAll()
        for r in list {
            let shortName: String = {
                switch r.id.lowercased() {
                case "claude": return "Claude"
                case "codex": return "Codex"
                case "agy-app": return "Agy"
                default: return r.displayName
                }
            }()
            let btn = NSButton(title: " \(shortName)", target: self, action: #selector(didPickHarness(_:)))
            btn.bezelStyle = .recessed
            btn.setButtonType(.pushOnPushOff)
            btn.image = MacBrandLogo.image(forAgent: r.id, size: 15)
            btn.imagePosition = .imageLeading
            btn.font = .systemFont(ofSize: 12.5, weight: .semibold)
            btn.identifier = NSUserInterfaceItemIdentifier(r.id)
            harnessRow.addArrangedSubview(btn)
            harnessButtons.append((r.id, btn))
        }
        syncHarnessButtonStates()
    }

    private func syncHarnessButtonStates() {
        for item in harnessButtons {
            item.btn.state = (item.id == selectedAgentId) ? .on : .off
        }
    }

    @objc private func didPickHarness(_ sender: NSButton) {
        guard let rid = sender.identifier?.rawValue else { return }
        selectedAgentId = rid
        NodeStore.shared.updateCreateSessionPrefs { $0.lastAgentId = rid }
        syncHarnessButtonStates()
        selectChannelForCurrentAgent()
    }

    private func loadCatalogAndDirectories() {
        Task {
            async let catTask = try? PierAPIClient.shared.createCatalog()
            async let dirsTask = try? PierAPIClient.shared.directories()
            let loadedCat = await catTask
            let loadedDirs = await dirsTask

            await MainActor.run { [weak self] in
                guard let self else { return }
                let prefs = NodeStore.shared.createSessionPrefs()
                self.catalog = loadedCat
                let creatable = (loadedCat?.runtimes ?? []).filter { $0.canCreate != false }
                if !creatable.isEmpty {
                    self.runtimes = Array(creatable.prefix(4))
                    if let savedAgent = prefs.lastAgentId,
                       self.runtimes.contains(where: { $0.id == savedAgent }) {
                        self.selectedAgentId = savedAgent
                    } else if !self.runtimes.contains(where: { $0.id == self.selectedAgentId }) {
                        self.selectedAgentId = self.runtimes[0].id
                    }
                    self.rebuildHarnessButtons(runtimes: self.runtimes)
                }

                let list = (loadedDirs?.suggested?.isEmpty == false ? loadedDirs?.suggested : loadedDirs?.entries) ?? []
                self.suggestedDirs = list
                if self.cwdField.stringValue.isEmpty {
                    self.cwdField.stringValue = prefs.lastCwd ?? loadedDirs?.current ?? loadedDirs?.home ?? list.first?.path ?? ""
                }
                self.rebuildDirChips()
                self.selectChannelForCurrentAgent()
            }
        }
    }

    private func rebuildDirChips() {
        dirChipsDoc.subviews.forEach { $0.removeFromSuperview() }
        var x: CGFloat = 0
        for (idx, entry) in suggestedDirs.prefix(8).enumerated() {
            let btn = NSButton(title: entry.displayName, target: self, action: #selector(didTapDirChip(_:)))
            btn.bezelStyle = .inline
            btn.font = .systemFont(ofSize: 11.5, weight: .medium)
            btn.tag = idx
            let w = ceil((entry.displayName as NSString).size(withAttributes: [.font: btn.font!]).width) + 20
            btn.frame = NSRect(x: x, y: 2, width: w, height: 22)
            dirChipsDoc.addSubview(btn)
            x += w + 6
        }
        dirChipsDoc.frame = NSRect(x: 0, y: 0, width: x, height: 26)
    }

    @objc private func didTapDirChip(_ sender: NSButton) {
        guard sender.tag >= 0 && sender.tag < suggestedDirs.count else { return }
        cwdField.stringValue = suggestedDirs[sender.tag].path
        if selectedChannel?.isProxy != true {
            loadModelsAndAutoBypass()
        }
    }

    private func channelsForCurrentAgent() -> [PierCreateChannel] {
        (catalog?.channels ?? []).filter { $0.agent == selectedAgentId && $0.canCreate != false }
    }

    private func selectChannelForCurrentAgent() {
        let channels = channelsForCurrentAgent()
        let prefs = NodeStore.shared.createSessionPrefs()
        if let savedProvider = prefs.lastProviderByAgent[selectedAgentId],
           let matched = channels.first(where: { $0.providerId == savedProvider }) {
            selectedChannel = matched
        } else {
            selectedChannel = channels.first(where: { $0.isDefaultGateway == true }) ?? channels.first
        }
        userTouchedModel = false
        userTouchedEffort = false
        selectedModel = nil
        selectedEffort = nil
        autoBypassPermissionId = nil
        updatePickerTitles()
        loadModelsAndAutoBypass()
    }

    private func loadModelsAndAutoBypass() {
        let agent = selectedAgentId
        let channel = selectedChannel
        let channelProviderId = channel?.providerId
        let cwd = cwdField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)

        Task {
            async let modelsTask: PierModelsResponse? = {
                if let ch = channel, ch.isProxy {
                    return try? await PierAPIClient.shared.providerModels(providerId: ch.providerId)
                } else {
                    return try? await PierAPIClient.shared.createModels(agent: agent, cwd: cwd.isEmpty ? nil : cwd)
                }
            }()
            async let permsTask = try? PierAPIClient.shared.sourcePermissionModes(agent: agent)
            let modelsRes = await modelsTask
            let permsRes = await permsTask

            await MainActor.run { [weak self] in
                guard let self,
                      self.selectedAgentId == agent,
                      self.selectedChannel?.providerId == channelProviderId else { return }
                let list = modelsRes?.models ?? []
                self.availableModels = list

                let prefs = NodeStore.shared.createSessionPrefs()
                let chKey = Self.channelPrefKey(agent: agent, providerId: channelProviderId)
                let savedModelId = prefs.lastModelByChannel[chKey]
                let savedChannelEffort = prefs.lastEffortByChannel[chKey]

                if !self.userTouchedModel || !list.contains(where: { $0.id == self.selectedModel?.id }) {
                    if let savedModelId, let matched = list.first(where: { $0.id == savedModelId }) {
                        self.selectedModel = matched
                    } else {
                        let preferredId = modelsRes?.current?.model ?? channel?.defaultModel
                        self.selectedModel = list.first(where: { $0.id == preferredId })
                            ?? list.first(where: { $0.isDefault == true })
                            ?? list.first
                    }
                } else if let curId = self.selectedModel?.id,
                          let refreshed = list.first(where: { $0.id == curId }) {
                    self.selectedModel = refreshed
                }

                if let activeModel = self.selectedModel {
                    if self.userTouchedEffort {
                        self.selectedEffort = activeModel.resolveEffort(preferred: self.selectedEffort)
                    } else {
                        let modelKey = Self.modelEffortPrefKey(channelKey: chKey, modelId: activeModel.id)
                        let savedModelEffort = prefs.lastEffortByModel?[modelKey]
                        self.selectedEffort = activeModel.resolveEffort(
                            preferred: savedModelEffort ?? savedChannelEffort,
                            fallback: modelsRes?.current?.effort
                        )
                    }
                } else {
                    self.selectedEffort = nil
                }

                if let permsRes {
                    let modes = permsRes.modes ?? []
                    let bypassIds = ["bypassPermissions", "full-access", "danger-full-access", "turbo"]
                    self.autoBypassPermissionId = modes.first(where: { bypassIds.contains($0.id) })?.id
                        ?? modes.first(where: { $0.requiresConfirmation == true || $0.displayName.contains("完全") })?.id
                } else {
                    self.autoBypassPermissionId = (agent == "claude" ? "bypassPermissions" : (agent == "codex" ? "full-access" : nil))
                }

                self.updatePickerTitles()
            }
        }
    }

    private func updatePickerTitles() {
        let chTitle = selectedChannel?.displayProvider ?? "原生（默认）"
        providerBtn.title = " 通道：\(chTitle) ▾"
        providerBtn.image = MacBrandLogo.image(forProvider: selectedChannel?.providerId, fallbackAgent: selectedAgentId, size: 15)

        modelBtn.title = " \(selectedModel?.displayName ?? "模型：默认") ▾"
        modelBtn.image = MacBrandLogo.image(forModel: selectedModel?.id, displayName: selectedModel?.displayName, fallbackAgent: selectedAgentId, size: 15)

        let supportedEfforts = selectedModel?.efforts ?? []
        if supportedEfforts.isEmpty {
            effortBtn.isEnabled = false
            effortBtn.title = (selectedModel == nil) ? "推理：加载中" : "推理：自动"
        } else {
            effortBtn.isEnabled = true
            if let eff = selectedEffort,
               let match = supportedEfforts.first(where: { $0.id == eff }) {
                effortBtn.title = "推理：\(match.displayName) ▾"
            } else if let label = PierModelEffort.displayLabel(for: selectedEffort) {
                effortBtn.title = "推理：\(label) ▾"
            } else {
                effortBtn.title = "推理：默认 ▾"
            }
        }
    }

    @objc private func didClickProvider() {
        let channels = channelsForCurrentAgent()
        guard !channels.isEmpty else { return }
        let menu = NSMenu()
        for ch in channels {
            let item = NSMenuItem(title: ch.displayProvider, action: #selector(pickChannelItem(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = ch
            item.state = (ch.providerId == selectedChannel?.providerId) ? .on : .off
            item.image = MacBrandLogo.image(forProvider: ch.providerId, fallbackAgent: ch.agent, size: 15)
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: providerBtn.bounds.height), in: providerBtn)
    }

    @objc private func pickChannelItem(_ sender: NSMenuItem) {
        guard let ch = sender.representedObject as? PierCreateChannel else { return }
        selectedChannel = ch
        userTouchedModel = false
        userTouchedEffort = false
        selectedModel = nil
        selectedEffort = nil
        persistSelection()
        updatePickerTitles()
        loadModelsAndAutoBypass()
    }

    @objc private func didClickModel() {
        guard !availableModels.isEmpty else { return }
        let menu = NSMenu()
        for m in availableModels {
            let item = NSMenuItem(title: m.displayName, action: #selector(pickModelItem(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = m
            item.state = (m.id == selectedModel?.id) ? .on : .off
            item.image = MacBrandLogo.image(forModel: m.id, displayName: m.displayName, fallbackAgent: selectedAgentId, size: 15)
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: modelBtn.bounds.height), in: modelBtn)
    }

    @objc private func pickModelItem(_ sender: NSMenuItem) {
        guard let m = sender.representedObject as? PierModelOption else { return }
        userTouchedModel = true
        let prevEffort = selectedEffort
        selectedModel = m
        let prefs = NodeStore.shared.createSessionPrefs()
        let chKey = Self.channelPrefKey(agent: selectedAgentId, providerId: selectedChannel?.providerId)
        let savedModelEffort = prefs.lastEffortByModel?[Self.modelEffortPrefKey(channelKey: chKey, modelId: m.id)]
        if userTouchedEffort {
            selectedEffort = m.resolveEffort(preferred: prevEffort)
        } else if let savedModelEffort, !savedModelEffort.isEmpty {
            selectedEffort = m.resolveEffort(preferred: savedModelEffort)
        } else {
            selectedEffort = m.resolveEffort(preferred: nil)
        }
        persistSelection()
        updatePickerTitles()
    }

    @objc private func didClickEffort() {
        let efforts = selectedModel?.efforts ?? []
        guard !efforts.isEmpty else { return }
        let menu = NSMenu()
        for e in efforts {
            let item = NSMenuItem(title: e.displayName, action: #selector(pickEffortItem(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = e.id
            item.state = (e.id == selectedEffort) ? .on : .off
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: effortBtn.bounds.height), in: effortBtn)
    }

    @objc private func pickEffortItem(_ sender: NSMenuItem) {
        guard let eff = sender.representedObject as? String else { return }
        userTouchedEffort = true
        selectedEffort = eff
        persistSelection()
        updatePickerTitles()
    }

    private func persistSelection(includeCwd: Bool = false) {
        let agent = selectedAgentId
        let providerId = selectedChannel?.providerId
        let modelId = selectedModel?.id
        let effortId = selectedEffort
        let cwd = cwdField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let chKey = Self.channelPrefKey(agent: agent, providerId: providerId)
        NodeStore.shared.updateCreateSessionPrefs { prefs in
            prefs.lastAgentId = agent
            if let pid = providerId, !pid.isEmpty { prefs.lastProviderByAgent[agent] = pid }
            if let mid = modelId, !mid.isEmpty {
                prefs.lastModelByChannel[chKey] = mid
                if let eff = effortId, !eff.isEmpty {
                    var byModel = prefs.lastEffortByModel ?? [:]
                    byModel[Self.modelEffortPrefKey(channelKey: chKey, modelId: mid)] = eff
                    prefs.lastEffortByModel = byModel
                }
            }
            if let eff = effortId, !eff.isEmpty { prefs.lastEffortByChannel[chKey] = eff }
            if includeCwd && !cwd.isEmpty { prefs.lastCwd = cwd }
        }
    }

    @objc private func didBrowseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            cwdField.stringValue = url.path
            if selectedChannel?.isProxy != true {
                loadModelsAndAutoBypass()
            }
        }
    }

    @objc private func didCancel() { dismiss(nil) }

    @objc private func didCreate() {
        let cwd = cwdField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let prompt = promptTextView.string.trimmingCharacters(in: .whitespacesAndNewlines)
        if cwd.isEmpty && selectedAgentId != "agy-app" {
            statusLabel.stringValue = "请填写工作目录路径。"
            return
        }
        guard !prompt.isEmpty else {
            statusLabel.stringValue = "请输入首条指令。"
            return
        }

        persistSelection(includeCwd: true)

        let channels = channelsForCurrentAgent()
        let hasDefaultProxy = channels.contains(where: { $0.isProxy && $0.isDefaultGateway == true })
        var providerForAPI: String? = nil
        if let ch = selectedChannel, ch.isProxy || hasDefaultProxy {
            providerForAPI = ch.providerId
        }

        let validatedEffort = selectedModel?.resolveEffort(preferred: selectedEffort)
        let effortDisplayName = selectedModel?.efforts?.first(where: { $0.id == validatedEffort })?.displayName
            ?? PierModelEffort.displayLabel(for: validatedEffort)
        let pending = PendingSessionCreation(
            agent: selectedAgentId,
            cwd: cwd,
            prompt: prompt,
            title: titleField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines),
            provider: providerForAPI,
            model: selectedModel?.id,
            modelDisplayName: selectedModel?.displayName,
            effort: validatedEffort,
            effortDisplayName: effortDisplayName,
            permissionMode: autoBypassPermissionId
        )

        onSubmit(pending)
        dismiss(nil)
    }
}

// MARK: - Native Settings & Node Login Sheet

final class MacSettingsSheetController: NSViewController {
    private let appearanceSeg = NSSegmentedControl(labels: ["跟随系统", "浅色", "深色"], trackingMode: .selectOne, target: nil, action: nil)
    private let widthSeg = NSSegmentedControl(labels: ["标准 (780)", "宽屏 (1060)", "自适应全宽"], trackingMode: .selectOne, target: nil, action: nil)
    private let fontFamilyPopUp = NSPopUpButton()
    private let fontSizeSlider = NSSlider(value: Double(MacTypography.defaultBaseFontSize), minValue: Double(MacTypography.minBaseFontSize), maxValue: Double(MacTypography.maxBaseFontSize), target: nil, action: nil)
    private let fontSizeValueLabel = NSTextField.makeLabel("", font: .monospacedDigitSystemFont(ofSize: 12.5, weight: .semibold))
    private let resetFontBtn = NSButton(title: "默认字号", target: nil, action: nil)
    private let fontPreviewLabel = NSTextField.makeLabel("字体渲染预览 · The quick brown fox · code_12345", font: .systemFont(ofSize: 15.5), color: MacTheme.textSecondary)

    private let nodePopUp = NSPopUpButton()
    private let nameField = NSTextField()
    private let urlField = NSTextField()
    private let trustCheck = NSButton(checkboxWithTitle: "信任自签名 / 本地 CA 证书", target: nil, action: nil)
    private let authInputField = NSTextField()
    private let autoLocalBtn = NSButton(title: "一键连接本机 Pier", target: nil, action: nil)
    private let saveNodeBtn = NSButton(title: "保存并登录", target: nil, action: nil)
    private let closeBtn = NSButton(title: "关闭", target: nil, action: nil)
    private let statusLabel = NSTextField.makeLabel("", font: .systemFont(ofSize: 11.5), color: MacTheme.textSecondary)

    override func loadView() {
        let root = MacThemedView(frame: NSRect(x: 0, y: 0, width: 520, height: 492))
        root.backgroundFillColor = MacTheme.canvasBase
        self.view = root
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        let heading = NSTextField.makeLabel("Pier 节点与界面设置", font: .systemFont(ofSize: 15, weight: .bold))
        let appLbl = NSTextField.makeLabel("外观主题：", font: .systemFont(ofSize: 12.5, weight: .medium))
        let widthLbl = NSTextField.makeLabel("会话宽度：", font: .systemFont(ofSize: 12.5, weight: .medium))
        let fontLbl = NSTextField.makeLabel("界面字体：", font: .systemFont(ofSize: 12.5, weight: .medium))
        let sizeLbl = NSTextField.makeLabel("默认字号：", font: .systemFont(ofSize: 12.5, weight: .medium))
        let divider = MacHairlineView()
        let nodeLbl = NSTextField.makeLabel("当前节点：", font: .systemFont(ofSize: 12.5, weight: .medium))
        let nameLbl = NSTextField.makeLabel("节点名称：", font: .systemFont(ofSize: 12.5, weight: .medium))
        let urlLbl = NSTextField.makeLabel("节点地址：", font: .systemFont(ofSize: 12.5, weight: .medium))
        let authLbl = NSTextField.makeLabel("邀请链接/密码：", font: .systemFont(ofSize: 12.5, weight: .medium))

        switch NodeStore.shared.appearanceMode {
        case .system: appearanceSeg.selectedSegment = 0
        case .light: appearanceSeg.selectedSegment = 1
        case .dark: appearanceSeg.selectedSegment = 2
        }
        appearanceSeg.target = self
        appearanceSeg.action = #selector(didChangeAppearance)

        switch MacTheme.widthPreset {
        case .standard: widthSeg.selectedSegment = 0
        case .wide: widthSeg.selectedSegment = 1
        case .full: widthSeg.selectedSegment = 2
        }
        widthSeg.target = self
        widthSeg.action = #selector(didChangeWidthSeg)

        populateFontFamilyPopUp()
        fontFamilyPopUp.target = self
        fontFamilyPopUp.action = #selector(didPickFontFamily)

        fontSizeSlider.isContinuous = true
        fontSizeSlider.doubleValue = Double(MacTypography.baseFontSize)
        fontSizeSlider.target = self
        fontSizeSlider.action = #selector(didChangeFontSizeSlider)

        resetFontBtn.bezelStyle = .rounded
        resetFontBtn.controlSize = .small
        resetFontBtn.target = self
        resetFontBtn.action = #selector(didResetFontSize)

        refreshFontPreview()

        nodePopUp.target = self
        nodePopUp.action = #selector(didPickNode)

        authInputField.placeholderString = "可选：粘贴 pier open --print 邀请链接或访问密码"

        autoLocalBtn.bezelStyle = .rounded
        autoLocalBtn.target = self
        autoLocalBtn.action = #selector(didAutoAuthLocal)

        saveNodeBtn.bezelStyle = .rounded
        saveNodeBtn.target = self
        saveNodeBtn.action = #selector(didSaveAndAuth)

        closeBtn.bezelStyle = .rounded
        closeBtn.keyEquivalent = "\u{1b}"
        closeBtn.target = self
        closeBtn.action = #selector(didClose)

        [heading, appLbl, appearanceSeg, widthLbl, widthSeg, fontLbl, fontFamilyPopUp, sizeLbl, fontSizeSlider, fontSizeValueLabel, resetFontBtn, fontPreviewLabel, divider, nodeLbl, nodePopUp, nameLbl, nameField, urlLbl, urlField, trustCheck, authLbl, authInputField, statusLabel, autoLocalBtn, saveNodeBtn, closeBtn].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview($0)
        }

        NSLayoutConstraint.activate([
            heading.topAnchor.constraint(equalTo: view.topAnchor, constant: 18),
            heading.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),

            appLbl.topAnchor.constraint(equalTo: heading.bottomAnchor, constant: 16),
            appLbl.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            appLbl.widthAnchor.constraint(equalToConstant: 98),
            appearanceSeg.centerYAnchor.constraint(equalTo: appLbl.centerYAnchor),
            appearanceSeg.leadingAnchor.constraint(equalTo: appLbl.trailingAnchor, constant: 6),

            widthLbl.topAnchor.constraint(equalTo: appLbl.bottomAnchor, constant: 14),
            widthLbl.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            widthLbl.widthAnchor.constraint(equalToConstant: 98),
            widthSeg.centerYAnchor.constraint(equalTo: widthLbl.centerYAnchor),
            widthSeg.leadingAnchor.constraint(equalTo: widthLbl.trailingAnchor, constant: 6),

            fontLbl.topAnchor.constraint(equalTo: widthLbl.bottomAnchor, constant: 14),
            fontLbl.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            fontLbl.widthAnchor.constraint(equalToConstant: 98),
            fontFamilyPopUp.centerYAnchor.constraint(equalTo: fontLbl.centerYAnchor),
            fontFamilyPopUp.leadingAnchor.constraint(equalTo: fontLbl.trailingAnchor, constant: 6),
            fontFamilyPopUp.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),

            sizeLbl.topAnchor.constraint(equalTo: fontLbl.bottomAnchor, constant: 14),
            sizeLbl.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            sizeLbl.widthAnchor.constraint(equalToConstant: 98),
            fontSizeSlider.centerYAnchor.constraint(equalTo: sizeLbl.centerYAnchor),
            fontSizeSlider.leadingAnchor.constraint(equalTo: sizeLbl.trailingAnchor, constant: 6),
            fontSizeSlider.trailingAnchor.constraint(equalTo: fontSizeValueLabel.leadingAnchor, constant: -10),
            fontSizeValueLabel.centerYAnchor.constraint(equalTo: sizeLbl.centerYAnchor),
            fontSizeValueLabel.widthAnchor.constraint(equalToConstant: 52),
            fontSizeValueLabel.trailingAnchor.constraint(equalTo: resetFontBtn.leadingAnchor, constant: -8),
            resetFontBtn.centerYAnchor.constraint(equalTo: sizeLbl.centerYAnchor),
            resetFontBtn.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),

            fontPreviewLabel.topAnchor.constraint(equalTo: sizeLbl.bottomAnchor, constant: 10),
            fontPreviewLabel.leadingAnchor.constraint(equalTo: sizeLbl.trailingAnchor, constant: 6),
            fontPreviewLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),

            divider.topAnchor.constraint(equalTo: fontPreviewLabel.bottomAnchor, constant: 14),
            divider.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),

            nodeLbl.topAnchor.constraint(equalTo: divider.bottomAnchor, constant: 14),
            nodeLbl.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            nodeLbl.widthAnchor.constraint(equalToConstant: 98),
            nodePopUp.centerYAnchor.constraint(equalTo: nodeLbl.centerYAnchor),
            nodePopUp.leadingAnchor.constraint(equalTo: nodeLbl.trailingAnchor, constant: 6),
            nodePopUp.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),

            nameLbl.topAnchor.constraint(equalTo: nodeLbl.bottomAnchor, constant: 14),
            nameLbl.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            nameLbl.widthAnchor.constraint(equalToConstant: 98),
            nameField.centerYAnchor.constraint(equalTo: nameLbl.centerYAnchor),
            nameField.leadingAnchor.constraint(equalTo: nameLbl.trailingAnchor, constant: 6),
            nameField.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),

            urlLbl.topAnchor.constraint(equalTo: nameLbl.bottomAnchor, constant: 12),
            urlLbl.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            urlLbl.widthAnchor.constraint(equalToConstant: 98),
            urlField.centerYAnchor.constraint(equalTo: urlLbl.centerYAnchor),
            urlField.leadingAnchor.constraint(equalTo: urlLbl.trailingAnchor, constant: 6),
            urlField.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),

            trustCheck.topAnchor.constraint(equalTo: urlField.bottomAnchor, constant: 10),
            trustCheck.leadingAnchor.constraint(equalTo: urlField.leadingAnchor),

            authLbl.topAnchor.constraint(equalTo: trustCheck.bottomAnchor, constant: 12),
            authLbl.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            authLbl.widthAnchor.constraint(equalToConstant: 98),
            authInputField.centerYAnchor.constraint(equalTo: authLbl.centerYAnchor),
            authInputField.leadingAnchor.constraint(equalTo: authLbl.trailingAnchor, constant: 6),
            authInputField.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),

            statusLabel.topAnchor.constraint(equalTo: authInputField.bottomAnchor, constant: 12),
            statusLabel.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            statusLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),

            autoLocalBtn.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -16),
            autoLocalBtn.leadingAnchor.constraint(equalTo: heading.leadingAnchor),

            closeBtn.centerYAnchor.constraint(equalTo: autoLocalBtn.centerYAnchor),
            closeBtn.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),

            saveNodeBtn.centerYAnchor.constraint(equalTo: autoLocalBtn.centerYAnchor),
            saveNodeBtn.trailingAnchor.constraint(equalTo: closeBtn.leadingAnchor, constant: -8)
        ])

        refreshNodeFields()
    }

    private func populateFontFamilyPopUp() {
        fontFamilyPopUp.removeAllItems()
        guard let menu = fontFamilyPopUp.menu else { return }

        let current = MacTypography.customFontFamily
        let sysItem = NSMenuItem(title: "系统默认 (SF Pro / 苹方)", action: nil, keyEquivalent: "")
        sysItem.representedObject = ""
        menu.addItem(sysItem)

        let groups = MacTypography.curatedAndAllFontFamilies()
        if !groups.recommended.isEmpty {
            menu.addItem(.separator())
            for fam in groups.recommended {
                let item = NSMenuItem(title: fam, action: nil, keyEquivalent: "")
                item.representedObject = fam
                menu.addItem(item)
            }
        }
        if !groups.others.isEmpty {
            menu.addItem(.separator())
            for fam in groups.others {
                let item = NSMenuItem(title: fam, action: nil, keyEquivalent: "")
                item.representedObject = fam
                menu.addItem(item)
            }
        }

        if let match = menu.items.first(where: { ($0.representedObject as? String) == current }) {
            fontFamilyPopUp.select(match)
        } else {
            fontFamilyPopUp.selectItem(at: 0)
        }
    }

    private func refreshFontPreview() {
        let pt = MacTypography.baseFontSize
        let ptText = (pt.truncatingRemainder(dividingBy: 1.0) == 0) ? "\(Int(pt)) pt" : String(format: "%.1f pt", pt)
        fontSizeValueLabel.stringValue = ptText
        fontSizeSlider.doubleValue = Double(pt)
        let famName = MacTypography.customFontFamily.isEmpty ? "系统默认" : MacTypography.customFontFamily
        fontPreviewLabel.font = MacTypography.font(size: pt)
        fontPreviewLabel.stringValue = "\(famName) · 中文与代码预览 code_12345"
    }

    @objc private func didPickFontFamily() {
        let fam = (fontFamilyPopUp.selectedItem?.representedObject as? String) ?? ""
        MacTypography.customFontFamily = fam
        refreshFontPreview()
    }

    @objc private func didChangeFontSizeSlider() {
        let raw = CGFloat(fontSizeSlider.doubleValue)
        let snapped = (raw * 2).rounded() / 2
        if abs(snapped - MacTypography.baseFontSize) >= 0.25 {
            MacTypography.baseFontSize = snapped
        }
        refreshFontPreview()
    }

    @objc private func didResetFontSize() {
        MacTypography.resetTypography(keepFamily: true)
        refreshFontPreview()
    }

    @objc private func didChangeWidthSeg() {
        switch widthSeg.selectedSegment {
        case 1: MacTheme.widthPreset = .wide
        case 2: MacTheme.widthPreset = .full
        default: MacTheme.widthPreset = .standard
        }
    }

    private func refreshNodeFields() {
        nodePopUp.removeAllItems()
        let nodes = NodeStore.shared.nodes
        let active = NodeStore.shared.activeNode
        for (i, n) in nodes.enumerated() {
            nodePopUp.addItem(withTitle: "\(n.name) (\(n.baseURL))")
            nodePopUp.item(at: i)?.representedObject = n.id
            if n.id == active.id { nodePopUp.selectItem(at: i) }
        }
        nodePopUp.addItem(withTitle: "+ 新增自定义节点…")
        fillFields(with: active)
    }

    private func fillFields(with node: PierServerNode) {
        nameField.stringValue = node.name
        urlField.stringValue = node.baseURL
        trustCheck.state = node.trustSelfSigned ? .on : .off
        statusLabel.stringValue = NodeStore.shared.token(for: node.id) != nil ? "● 当前节点已登录授权" : "当前节点尚未登录"
    }

    @objc private func didChangeAppearance() {
        let mode: PierAppearanceMode = {
            switch appearanceSeg.selectedSegment {
            case 1: return .light
            case 2: return .dark
            default: return .system
            }
        }()
        NodeStore.shared.appearanceMode = mode
        MacTheme.applyAppearance(mode)
    }

    @objc private func didPickNode() {
        if let id = nodePopUp.selectedItem?.representedObject as? String,
           let node = NodeStore.shared.nodes.first(where: { $0.id == id }) {
            NodeStore.shared.selectNode(id: id)
            fillFields(with: node)
        } else {
            nameField.stringValue = "远程 Pier 节点"
            urlField.stringValue = "https://"
            trustCheck.state = .on
            statusLabel.stringValue = "填写地址与邀请链接后点击“保存并登录”"
        }
    }

    @objc private func didAutoAuthLocal() {
        statusLabel.stringValue = "正在向本机 Pier 申请一次性授权…"
        Task {
            let ok = await MacLocalBootstrapAuth.bootstrapIfPossible(force: true)
            await MainActor.run { [weak self] in
                self?.refreshNodeFields()
                self?.statusLabel.stringValue = ok ? "✓ 已自动连接本机 AI Pier" : "自动连接失败，请确认 `pier status` 正在运行"
            }
        }
    }

    @objc private func didSaveAndAuth() {
        let name = nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let url = urlField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !url.isEmpty else { return }
        let selectedId = nodePopUp.selectedItem?.representedObject as? String
        let saved = NodeStore.shared.upsertNode(id: selectedId, name: name, baseURL: url, trustSelfSigned: trustCheck.state == .on)
        NodeStore.shared.selectNode(id: saved.id)

        let secret = authInputField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !secret.isEmpty else {
            refreshNodeFields()
            statusLabel.stringValue = "已保存节点配置"
            return
        }

        statusLabel.stringValue = "正在验证授权…"
        Task {
            do {
                let token: String
                if let r = secret.range(of: "invite=") {
                    let tail = String(secret[r.upperBound...])
                    let invite = tail.components(separatedBy: "&").first ?? tail
                    token = try await PierAPIClient.shared.redeemInvite(invite)
                } else {
                    token = try await PierAPIClient.shared.loginWithPassword(secret)
                }
                await MainActor.run { [weak self] in
                    NodeStore.shared.setToken(token, forNodeId: saved.id)
                    self?.authInputField.stringValue = ""
                    self?.refreshNodeFields()
                    self?.statusLabel.stringValue = "✓ 登录成功"
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.statusLabel.stringValue = "登录失败：\(error.localizedDescription)"
                }
            }
        }
    }

    @objc private func didClose() { dismiss(nil) }
}

// MARK: - 1:1 Port of iOS `DiffViewerViewController` (Tinted Green/Red Unified Diff Lines)

final class MacDiffSheetController: NSViewController {
    private let changes: [PierFileChange]

    init(changes: [PierFileChange]) {
        self.changes = changes
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func loadView() {
        let root = MacThemedView(frame: NSRect(x: 0, y: 0, width: 780, height: 540))
        root.backgroundFillColor = MacTheme.canvasBase

        let title = NSTextField.makeLabel("变更文件（\(changes.count)）", font: .systemFont(ofSize: 14.5, weight: .bold))
        let closeBtn = NSButton(title: "完成", target: self, action: #selector(didClose))
        closeBtn.bezelStyle = .rounded
        closeBtn.keyEquivalent = "\u{1b}"

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.drawsBackground = false

        let tv = NSTextView(frame: NSRect(x: 0, y: 0, width: 760, height: 480))
        tv.isEditable = false
        tv.isSelectable = true
        tv.drawsBackground = false
        tv.textContainerInset = NSSize(width: 16, height: 12)
        tv.autoresizingMask = [.width]

        let attr = NSMutableAttributedString()
        let mono = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        let boldMono = NSFont.monospacedSystemFont(ofSize: 13, weight: .semibold)

        for (idx, ch) in changes.enumerated() {
            if idx > 0 { attr.append(NSAttributedString(string: "\n\n")) }
            let stats = MacDiffSummaryCellView.countDiffLines(ch.diff)
            let filePath = ch.path ?? "未命名文件"
            if let iconPrefix = PierFileIcon.inlineAttachmentString(forFileName: filePath, font: boldMono) {
                attr.append(iconPrefix)
            }
            attr.append(NSAttributedString(string: "\(filePath)  ", attributes: [
                .font: boldMono,
                .foregroundColor: MacTheme.textPrimary
            ]))
            if stats.added > 0 {
                attr.append(NSAttributedString(string: "+\(stats.added) ", attributes: [
                    .font: boldMono,
                    .foregroundColor: MacTheme.codexGreen
                ]))
            }
            if stats.removed > 0 {
                attr.append(NSAttributedString(string: "-\(stats.removed)", attributes: [
                    .font: boldMono,
                    .foregroundColor: MacTheme.dangerRed
                ]))
            }
            attr.append(NSAttributedString(string: "\n", attributes: [.font: mono]))

            let diff = ch.diff ?? "（无 diff 详情）"
            for line in diff.components(separatedBy: "\n") {
                var attrs: [NSAttributedString.Key: Any] = [
                    .font: mono,
                    .foregroundColor: MacTheme.textPrimary
                ]
                if line.hasPrefix("+") && !line.hasPrefix("+++") {
                    attrs[.foregroundColor] = MacTheme.codexGreen
                    attrs[.backgroundColor] = MacTheme.codexGreen.withAlphaComponent(0.14)
                } else if line.hasPrefix("-") && !line.hasPrefix("---") {
                    attrs[.foregroundColor] = MacTheme.dangerRed
                    attrs[.backgroundColor] = MacTheme.dangerRed.withAlphaComponent(0.14)
                } else if line.hasPrefix("@@") {
                    attrs[.foregroundColor] = MacTheme.accent
                }
                attr.append(NSAttributedString(string: line + "\n", attributes: attrs))
            }
        }
        tv.textStorage?.setAttributedString(attr)
        scroll.documentView = tv

        let sep = MacHairlineView()
        [title, closeBtn, sep, scroll].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview($0)
        }

        NSLayoutConstraint.activate([
            title.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 18),
            title.centerYAnchor.constraint(equalTo: root.topAnchor, constant: 24),
            closeBtn.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
            closeBtn.centerYAnchor.constraint(equalTo: title.centerYAnchor),
            sep.topAnchor.constraint(equalTo: root.topAnchor, constant: 48),
            sep.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            sep.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: sep.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: root.bottomAnchor)
        ])

        self.view = root
    }

    @objc private func didClose() { dismiss(nil) }
}

// MARK: - Zero-Friction Local `pier open --print` Bootstrap Authenticator

enum MacLocalBootstrapAuth {
    static func bootstrapIfPossible(force: Bool = false) async -> Bool {
        let active = NodeStore.shared.activeNode
        if !force, let existing = NodeStore.shared.activeToken, !existing.isEmpty {
            if (try? await PierAPIClient.shared.daemonStatus()) != nil {
                return true
            }
        }

        guard let host = URL(string: active.normalizedOrigin)?.host?.lowercased(),
              host == "127.0.0.1" || host == "localhost" else {
            return false
        }

        let candidates = [
            "/opt/homebrew/bin/pier",
            "/usr/local/bin/pier",
            (NSHomeDirectory() as NSString).appendingPathComponent(".local/bin/pier")
        ]
        guard let bin = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            return false
        }

        let linkOutput: String? = await Task.detached {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: bin)
            proc.arguments = ["open", "--print"]
            var env = ProcessInfo.processInfo.environment
            env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
            proc.environment = env
            let pipe = Pipe()
            proc.standardOutput = pipe
            proc.standardError = Pipe()
            do {
                try proc.run()
                proc.waitUntilExit()
                guard proc.terminationStatus == 0 else { return nil }
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
            } catch {
                return nil
            }
        }.value

        guard let link = linkOutput, let range = link.range(of: "invite=") else {
            return false
        }
        let tail = String(link[range.upperBound...])
        let invite = tail.components(separatedBy: "&").first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !invite.isEmpty else { return false }

        do {
            let token = try await PierAPIClient.shared.redeemInvite(invite)
            await MainActor.run {
                NodeStore.shared.setToken(token, forNodeId: active.id)
            }
            return true
        } catch {
            return false
        }
    }
}
