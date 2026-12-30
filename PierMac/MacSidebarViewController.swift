import AppKit
import QuartzCore

/// 1:1 macOS AppKit port of iOS `SessionsViewController` + `InboxLiveSessionCell` + `SessionCardCell`:
/// - Compact single-row 44pt top bar (traffic-light safe): `[● SSE] [全部 N ▾]` (combined Filter + Server Node menu) + `[🔍] [＋]`
/// - On-demand collapsible search bar (`0pt` height when hidden, opens via 🔍 or ⌘F)
/// - Exact server session ordering (`GET /api/sessions`) split into `进行中` live highlight cards and `最近` crisp 3-line rows
final class MacSidebarViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    private enum FilterKind: Equatable {
        case all
        case running
        case pinned
        case agent(String)
        case archived
    }

    private enum SidebarRow {
        case sectionHeader(title: String, isPinnedSection: Bool)
        case sessionRow(session: PierSession, isLive: Bool, isUnread: Bool, isPinned: Bool, hideSeparator: Bool)
    }

    var onSelectSession: ((PierSession) -> Void)?
    var onRequestNewSession: (() -> Void)?
    var onRequestSettings: (() -> Void)?

    private var allSessions: [PierSession] = []
    private var rows: [SidebarRow] = []
    private var readCursors: [String: String] = [:]
    private var selectedSessionId: String?
    private var currentFilter: FilterKind = .all
    private var searchQuery: String = ""
    private var isSearchVisible = false

    private var catalogSSE: PierSSEClient?
    private var reloadDebounce: DispatchWorkItem?
    private var searchDebounce: DispatchWorkItem?
    private var isProgrammaticSelect = false

    // Single-row top bar (44pt, aligned with unified window titlebar, clearing traffic lights at x >= 76)
    private let topBar = MacThemedView()
    private let sseDotButton = NSButton()
    private let filterMenuButton = NSButton()
    private let searchToggleButton = NSButton()
    private let composeButton = NSButton()
    private let topDivider = MacHairlineView()

    // On-demand collapsible search bar (0pt when hidden, matching iOS SessionsViewController!)
    private let searchBarWrap = MacThemedView()
    private let searchField = NSSearchField()
    private let cancelSearchBtn = NSButton()
    private var searchHeightConstraint: NSLayoutConstraint!

    private let scrollView = NSScrollView()
    private let tableView = NSTableView()
    private let emptyLabel = NSTextField.makeLabel("暂无会话", font: .systemFont(ofSize: 13), color: MacTheme.textTertiary)

    override func loadView() {
        let root = MacThemedView(frame: NSRect(x: 0, y: 0, width: 295, height: 740))
        root.backgroundFillColor = MacTheme.sidebarFill
        self.view = root
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        setupUI()
        setupNotifications()
        rebuildFilterAndNodeMenu()
        startSSEAndLoad()
    }

    deinit {
        catalogSSE?.stop()
        NotificationCenter.default.removeObserver(self)
    }

    private func setupUI() {
        // 1) Compact Single-Row Top Bar (traffic lights occupy x: 14..70)
        sseDotButton.bezelStyle = .inline
        sseDotButton.isBordered = false
        sseDotButton.image = NSImage(systemSymbolName: "circle.fill", accessibilityDescription: "连接状态 / 点击刷新")
        sseDotButton.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 8.5, weight: .bold)
        sseDotButton.contentTintColor = MacTheme.textTertiary
        sseDotButton.toolTip = "点击刷新会话目录"
        sseDotButton.target = self
        sseDotButton.action = #selector(didClickForceRefresh)

        filterMenuButton.bezelStyle = .inline
        filterMenuButton.isBordered = false
        filterMenuButton.font = .systemFont(ofSize: 13.5, weight: .semibold)
        filterMenuButton.contentTintColor = MacTheme.textPrimary
        filterMenuButton.title = "会话 ▾"
        filterMenuButton.lineBreakMode = .byTruncatingTail
        filterMenuButton.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        filterMenuButton.target = self
        filterMenuButton.action = #selector(didClickFilterMenuButton)

        configureIconButton(searchToggleButton, symbol: "magnifyingglass", size: 13.5, tooltip: "搜索会话 (⌘F)", action: #selector(toggleSearchBar))
        configureIconButton(composeButton, symbol: "plus", size: 14.5, tooltip: "新建会话 (⌘N)", action: #selector(didClickNew))

        [sseDotButton, filterMenuButton, searchToggleButton, composeButton].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            topBar.addSubview($0)
        }

        NSLayoutConstraint.activate([
            sseDotButton.leadingAnchor.constraint(equalTo: topBar.leadingAnchor, constant: 15),
            sseDotButton.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            sseDotButton.widthAnchor.constraint(equalToConstant: 16),
            sseDotButton.heightAnchor.constraint(equalToConstant: 20),

            filterMenuButton.leadingAnchor.constraint(equalTo: sseDotButton.trailingAnchor, constant: 4),
            filterMenuButton.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            filterMenuButton.trailingAnchor.constraint(lessThanOrEqualTo: searchToggleButton.leadingAnchor, constant: -6),

            composeButton.trailingAnchor.constraint(equalTo: topBar.trailingAnchor, constant: -10),
            composeButton.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            composeButton.widthAnchor.constraint(equalToConstant: 26),
            composeButton.heightAnchor.constraint(equalToConstant: 26),

            searchToggleButton.trailingAnchor.constraint(equalTo: composeButton.leadingAnchor, constant: -2),
            searchToggleButton.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            searchToggleButton.widthAnchor.constraint(equalToConstant: 26),
            searchToggleButton.heightAnchor.constraint(equalToConstant: 26)
        ])

        // 2) On-demand Collapsible Search Bar (0pt height by default!)
        searchBarWrap.isHidden = true
        searchField.placeholderString = "搜索会话、目录或 Agent…"
        searchField.font = .systemFont(ofSize: 12.5)
        searchField.sendsSearchStringImmediately = true
        searchField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        searchField.delegate = self

        cancelSearchBtn.bezelStyle = .inline
        cancelSearchBtn.isBordered = false
        cancelSearchBtn.title = "取消"
        cancelSearchBtn.font = .systemFont(ofSize: 12, weight: .medium)
        cancelSearchBtn.contentTintColor = MacTheme.linkBlue
        cancelSearchBtn.target = self
        cancelSearchBtn.action = #selector(closeSearchBar)

        [searchField, cancelSearchBtn].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            searchBarWrap.addSubview($0)
        }

        NSLayoutConstraint.activate([
            searchField.leadingAnchor.constraint(equalTo: searchBarWrap.leadingAnchor, constant: 12),
            searchField.centerYAnchor.constraint(equalTo: searchBarWrap.centerYAnchor),
            searchField.trailingAnchor.constraint(equalTo: cancelSearchBtn.leadingAnchor, constant: -6),

            cancelSearchBtn.trailingAnchor.constraint(equalTo: searchBarWrap.trailingAnchor, constant: -12),
            cancelSearchBtn.centerYAnchor.constraint(equalTo: searchBarWrap.centerYAnchor)
        ])

        // 3) iOS-Style Clean Session List Table (no ugly macOS blue source-list bars)
        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("session"))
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

        let ctxMenu = NSMenu()
        ctxMenu.delegate = self
        tableView.menu = ctxMenu

        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.documentView = tableView

        emptyLabel.alignment = .center
        emptyLabel.isHidden = true

        [topBar, searchBarWrap, topDivider, scrollView, emptyLabel].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview($0)
        }
        searchHeightConstraint = searchBarWrap.heightAnchor.constraint(equalToConstant: 0)

        NSLayoutConstraint.activate([
            topBar.topAnchor.constraint(equalTo: view.topAnchor),
            topBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            topBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            topBar.heightAnchor.constraint(equalToConstant: MacTheme.headerBarHeight),

            searchBarWrap.topAnchor.constraint(equalTo: topBar.bottomAnchor),
            searchBarWrap.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            searchBarWrap.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            searchHeightConstraint,

            topDivider.topAnchor.constraint(equalTo: searchBarWrap.bottomAnchor),
            topDivider.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            topDivider.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            scrollView.topAnchor.constraint(equalTo: topDivider.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            emptyLabel.centerXAnchor.constraint(equalTo: scrollView.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: scrollView.centerYAnchor)
        ])
    }

    private func configureIconButton(_ btn: NSButton, symbol: String, size: CGFloat, tooltip: String, action: Selector) {
        btn.bezelStyle = .inline
        btn.isBordered = false
        btn.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)
        btn.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: size, weight: .medium)
        btn.contentTintColor = MacTheme.textSecondary
        btn.toolTip = tooltip
        btn.target = self
        btn.action = action
    }

    private func setupNotifications() {
        NotificationCenter.default.addObserver(self, selector: #selector(handleNodeOrAuthChange), name: .pierNodeDidChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleNodeOrAuthChange), name: .pierAuthDidChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(reloadSessions), name: .pierSessionsShouldRefresh, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handlePinnedSessionsChanged), name: .pierPinnedSessionsDidChange, object: nil)
    }

    @objc private func handlePinnedSessionsChanged() {
        rebuildFilterAndNodeMenu()
        applyFiltersAndReload()
    }

    @objc private func handleNodeOrAuthChange() {
        allSessions.removeAll()
        rows.removeAll()
        tableView.reloadData()
        rebuildFilterAndNodeMenu()
        startSSEAndLoad()
    }

    // MARK: - Search Bar Toggle (Exact iOS Behavior)

    func focusSearchField() {
        if !isSearchVisible {
            openSearchBar()
        } else {
            view.window?.makeFirstResponder(searchField)
        }
    }

    @objc private func toggleSearchBar() {
        if isSearchVisible {
            closeSearchBar()
        } else {
            openSearchBar()
        }
    }

    private func openSearchBar() {
        isSearchVisible = true
        searchBarWrap.isHidden = false
        searchHeightConstraint.constant = 38
        searchToggleButton.contentTintColor = MacTheme.linkBlue
        view.window?.makeFirstResponder(searchField)
    }

    @objc private func closeSearchBar() {
        isSearchVisible = false
        searchField.stringValue = ""
        searchQuery = ""
        searchHeightConstraint.constant = 0
        searchBarWrap.isHidden = true
        searchToggleButton.contentTintColor = MacTheme.textSecondary
        applyFiltersAndReload()
    }

    func controlTextDidChange(_ obj: Notification) {
        let next = searchField.stringValue
        searchDebounce?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.searchQuery = next
            self?.applyFiltersAndReload()
        }
        searchDebounce = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.07, execute: work)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            closeSearchBar()
            return true
        }
        return false
    }

    // MARK: - Combined Filter & Server Node Menu (1:1 iOS SessionsViewController.rebuildFilterMenu)

    private var combinedMenu = NSMenu()

    private func rebuildFilterAndNodeMenu() {
        let active = allSessions.filter { $0.archived != true }
        let liveCount = active.filter { isSessionLive($0) }.count
        let pinnedCount = active.filter { isEffectivePinned($0) }.count

        let menu = NSMenu()

        let headerFilter = NSMenuItem.sectionHeader(title: "筛选会话")
        menu.addItem(headerFilter)

        let allItem = NSMenuItem(title: "全部（\(active.count)）", action: #selector(selectFilterAll), keyEquivalent: "")
        allItem.target = self
        allItem.state = (currentFilter == .all) ? .on : .off
        allItem.image = NSImage(systemSymbolName: "tray.full", accessibilityDescription: nil)
        menu.addItem(allItem)

        let runItem = NSMenuItem(title: liveCount > 0 ? "进行中（\(liveCount)）" : "进行中", action: #selector(selectFilterRunning), keyEquivalent: "")
        runItem.target = self
        runItem.state = (currentFilter == .running) ? .on : .off
        runItem.image = NSImage(systemSymbolName: "bolt.fill", accessibilityDescription: nil)
        menu.addItem(runItem)

        let pinFilterItem = NSMenuItem(title: pinnedCount > 0 ? "已置顶（\(pinnedCount)）" : "已置顶", action: #selector(selectFilterPinned), keyEquivalent: "")
        pinFilterItem.target = self
        pinFilterItem.state = (currentFilter == .pinned) ? .on : .off
        pinFilterItem.image = NSImage(systemSymbolName: "pin.fill", accessibilityDescription: nil)
        menu.addItem(pinFilterItem)

        var seenAgents = Set<String>()
        for s in active {
            let label = PierBrandNames.label(for: s.agent)
            if seenAgents.insert(label).inserted {
                let count = active.filter { PierBrandNames.label(for: $0.agent) == label }.count
                let agItem = NSMenuItem(title: "\(label)（\(count)）", action: #selector(selectFilterAgent(_:)), keyEquivalent: "")
                agItem.target = self
                agItem.representedObject = label
                agItem.state = (currentFilter == .agent(label)) ? .on : .off
                agItem.image = MacBrandLogo.image(forAgent: s.agent, size: 15)
                menu.addItem(agItem)
            }
        }

        let archItem = NSMenuItem(title: "已归档", action: #selector(selectFilterArchived), keyEquivalent: "")
        archItem.target = self
        archItem.state = (currentFilter == .archived) ? .on : .off
        archItem.image = NSImage(systemSymbolName: "archivebox", accessibilityDescription: nil)
        menu.addItem(archItem)

        menu.addItem(.separator())
        menu.addItem(NSMenuItem.sectionHeader(title: "服务器节点"))

        for node in NodeStore.shared.nodes {
            let ni = NSMenuItem(title: "\(node.name)  (\(node.normalizedOrigin))", action: #selector(selectServerNode(_:)), keyEquivalent: "")
            ni.target = self
            ni.representedObject = node.id
            ni.state = (node.id == NodeStore.shared.activeNodeId) ? .on : .off
            menu.addItem(ni)
        }

        let settingsItem = NSMenuItem(title: "节点与界面设置…", action: #selector(didClickSettings), keyEquivalent: ",")
        settingsItem.target = self
        settingsItem.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)
        menu.addItem(settingsItem)

        combinedMenu = menu

        switch currentFilter {
        case .all:
            filterMenuButton.title = active.isEmpty ? "会话 ▾" : "全部 \(active.count) ▾"
        case .running:
            filterMenuButton.title = "进行中 \(liveCount) ▾"
        case .pinned:
            filterMenuButton.title = "已置顶 \(pinnedCount) ▾"
        case .agent(let label):
            filterMenuButton.title = "\(label) ▾"
        case .archived:
            filterMenuButton.title = "已归档 ▾"
        }
    }

    @objc private func didClickFilterMenuButton() {
        let pt = NSPoint(x: 0, y: filterMenuButton.bounds.height + 4)
        combinedMenu.popUp(positioning: nil, at: pt, in: filterMenuButton)
    }

    @objc private func selectFilterAll() { switchFilter(.all) }
    @objc private func selectFilterRunning() { switchFilter(.running) }
    @objc private func selectFilterPinned() { switchFilter(.pinned) }
    @objc private func selectFilterArchived() { switchFilter(.archived) }
    @objc private func selectFilterAgent(_ sender: NSMenuItem) {
        if let label = sender.representedObject as? String { switchFilter(.agent(label)) }
    }

    private func switchFilter(_ next: FilterKind) {
        let wasArchived = (currentFilter == .archived)
        currentFilter = next
        rebuildFilterAndNodeMenu()
        if (next == .archived) != wasArchived {
            reloadSessions()
        } else {
            applyFiltersAndReload()
        }
    }

    @objc private func selectServerNode(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        selectedSessionId = nil
        NodeStore.shared.selectNode(id: id)
    }

    // MARK: - SSE & Data Loading

    private func startSSEAndLoad() {
        catalogSSE?.stop()
        guard NodeStore.shared.activeToken != nil else {
            sseDotButton.contentTintColor = MacTheme.dangerRed
            allSessions.removeAll()
            applyFiltersAndReload()
            return
        }

        let client = PierSSEClient(sessionId: nil)
        client.onStateChange = { [weak self] st in
            switch st {
            case .connected: self?.sseDotButton.contentTintColor = MacTheme.codexGreen
            case .connecting: self?.sseDotButton.contentTintColor = MacTheme.approvalAmber
            case .disconnected: self?.sseDotButton.contentTintColor = MacTheme.dangerRed
            }
        }
        client.onCatalogRevision = { [weak self] _ in
            self?.scheduleDebouncedReload()
        }
        client.onPierEvent = { [weak self] ev in
            let interesting = [
                "session.activity", "session.updated", "session.discovered",
                "session.removed", "approval.requested", "approval.resolved",
                "turn.completed", "turn.failed", "turn.interrupted"
            ]
            if interesting.contains(ev.type) {
                self?.scheduleDebouncedReload()
            }
        }
        catalogSSE = client
        client.start()
        reloadSessions()
    }

    private func scheduleDebouncedReload() {
        reloadDebounce?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.reloadSessions() }
        reloadDebounce = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    @objc func reloadSessions() {
        guard NodeStore.shared.activeToken != nil else { return }
        NodeStore.shared.syncPinnedSessionsFromServer()
        let showHidden = (currentFilter == .archived)
        Task {
            async let listTask = PierAPIClient.shared.listSessions(includeHidden: showHidden, useETag: true)
            async let cursorsTask = PierAPIClient.shared.readReadCursors()
            do {
                let sessions = try await listTask
                let cursors = (try? await cursorsTask) ?? [:]
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    // Preserve exact server order (matching iOS SessionsViewController 1:1!)
                    self.allSessions = sessions
                    self.readCursors = cursors
                    self.rebuildFilterAndNodeMenu()
                    self.applyFiltersAndReload()
                }
            } catch {
                // ignore transient network blip
            }
        }
    }

    /// Exact iOS unread rule (`lastCompletedAt > readCursor + 1s`).
    private func isSessionUnread(_ session: PierSession) -> Bool {
        guard let completed = PierDateFormatter.parse(session.lastCompletedAt) else { return false }
        guard let cursorRaw = readCursors[session.id], let readAt = PierDateFormatter.parse(cursorRaw) else {
            return true
        }
        return completed.timeIntervalSince(readAt) > 1.0
    }

    private func isEffectivePinned(_ session: PierSession) -> Bool {
        NodeStore.shared.isSessionPinned(session.id)
    }

    private func effectivePinnedTimestamp(_ session: PierSession) -> Double {
        NodeStore.shared.pinnedAt(for: session.id) ?? 0
    }

    private func isSessionLive(_ session: PierSession) -> Bool {
        if session.activity?.isRunning == true || session.activity?.needsAttention == true {
            return true
        }
        if session.agent == "agy-app" && session.activity?.isActivelyWorking == true {
            return true
        }
        return false
    }

    private func applyFiltersAndReload() {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        let matched = allSessions.filter { s in
            switch currentFilter {
            case .all:
                if s.archived == true { return false }
            case .running:
                if s.archived == true { return false }
                if !isSessionLive(s) { return false }
            case .pinned:
                if s.archived == true { return false }
                if !isEffectivePinned(s) { return false }
            case .agent(let label):
                if s.archived == true || PierBrandNames.label(for: s.agent) != label { return false }
            case .archived:
                if s.archived != true { return false }
            }

            if q.isEmpty { return true }
            return s.displayTitle.lowercased().contains(q)
                || s.deviceDisplayName.lowercased().contains(q)
                || (s.cwd ?? "").lowercased().contains(q)
                || PierBrandNames.label(for: s.agent).lowercased().contains(q)
                || s.id.lowercased().contains(q)
        }

        var pinnedList: [PierSession] = []
        var liveInbox: [PierSession] = []
        var recent: [PierSession] = []

        if currentFilter == .archived {
            recent = matched
        } else if currentFilter == .pinned {
            pinnedList = matched.sorted { effectivePinnedTimestamp($0) > effectivePinnedTimestamp($1) }
        } else {
            pinnedList = matched
                .filter { isEffectivePinned($0) }
                .sorted { effectivePinnedTimestamp($0) > effectivePinnedTimestamp($1) }
            let unpinned = matched.filter { !isEffectivePinned($0) }
            if currentFilter == .all || currentFilter == .running {
                liveInbox = unpinned.filter { isSessionLive($0) }
                recent = unpinned.filter { !isSessionLive($0) }
            } else {
                recent = unpinned
            }
        }

        let orderedCandidates = pinnedList + liveInbox + recent
        if selectedSessionId == nil, let firstSession = orderedCandidates.first {
            selectedSessionId = firstSession.id
            onSelectSession?(firstSession)
        }

        func appendSessionRows(_ list: [PierSession], forcePinned: Bool? = nil, into out: inout [SidebarRow]) {
            for (idx, s) in list.enumerated() {
                let nextIsSelected = (idx + 1 < list.count) && (list[idx + 1].id == selectedSessionId)
                let live = isSessionLive(s)
                out.append(.sessionRow(
                    session: s,
                    isLive: live,
                    isUnread: !live && isSessionUnread(s),
                    isPinned: forcePinned ?? isEffectivePinned(s),
                    hideSeparator: idx == list.count - 1 || nextIsSelected
                ))
            }
        }

        var nextRows: [SidebarRow] = []
        if !pinnedList.isEmpty {
            nextRows.append(.sectionHeader(title: "置顶", isPinnedSection: true))
            appendSessionRows(pinnedList, forcePinned: true, into: &nextRows)
        }

        if !liveInbox.isEmpty {
            nextRows.append(.sectionHeader(title: "进行中", isPinnedSection: false))
            appendSessionRows(liveInbox, forcePinned: false, into: &nextRows)
        }

        if !recent.isEmpty {
            if !pinnedList.isEmpty || !liveInbox.isEmpty {
                nextRows.append(.sectionHeader(title: "最近", isPinnedSection: false))
            }
            appendSessionRows(recent, into: &nextRows)
        }

        rows = nextRows
        emptyLabel.isHidden = !rows.isEmpty
        tableView.reloadData()
    }

    func selectSessionById(_ sessionId: String) {
        selectedSessionId = sessionId
        applyFiltersAndReload()
        if let idx = rows.firstIndex(where: { sessionForRow($0)?.id == sessionId }),
           let s = sessionForRow(rows[idx]) {
            tableView.scrollRowToVisible(idx)
            onSelectSession?(s)
        }
    }

    var currentSessionsSnapshot: [PierSession] {
        allSessions
    }

    private func sessionForRow(_ row: SidebarRow) -> PierSession? {
        switch row {
        case .sectionHeader: return nil
        case .sessionRow(let s, _, _, _, _): return s
        }
    }

    @objc private func didClickForceRefresh() {
        Task {
            try? await PierAPIClient.shared.refreshCatalog(includeHidden: false)
            await MainActor.run { [weak self] in self?.reloadSessions() }
        }
    }

    @objc private func didClickNew() { onRequestNewSession?() }
    @objc private func didClickSettings() { onRequestSettings?() }

    // MARK: - NSTableViewDataSource & Delegate

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        guard row >= 0 && row < rows.count else { return 54 }
        switch rows[row] {
        case .sectionHeader:
            return 24
        case .sessionRow(let s, _, _, _, _):
            return (s.realPreview != nil) ? 72 : 54
        }
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        guard row >= 0 && row < rows.count else { return false }
        if case .sectionHeader = rows[row] { return false }
        return true
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row >= 0 && row < rows.count else { return nil }
        switch rows[row] {
        case .sectionHeader(let title, let isPinnedSection):
            let id = NSUserInterfaceItemIdentifier("iOSSectionHeader")
            let cell = (tableView.makeView(withIdentifier: id, owner: nil) as? MacSectionHeaderCell)
                ?? { let c = MacSectionHeaderCell(); c.identifier = id; return c }()
            cell.configure(title: title, showPinIcon: isPinnedSection)
            return cell

        case .sessionRow(let s, let isLive, let isUnread, let isPinned, let hideSep):
            let id = NSUserInterfaceItemIdentifier("iOSSessionCardCell")
            let cell = (tableView.makeView(withIdentifier: id, owner: nil) as? MaciOSSessionCardCell)
                ?? { let c = MaciOSSessionCardCell(); c.identifier = id; return c }()
            cell.configure(
                session: s,
                isLive: isLive,
                isUnread: isUnread,
                isPinned: isPinned,
                isSelected: s.id == selectedSessionId,
                hideSeparator: hideSep
            )
            cell.onTogglePin = {
                NodeStore.shared.toggleSessionPinned(s.id)
            }
            return cell
        }
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !isProgrammaticSelect else { return }
        let r = tableView.selectedRow
        guard r >= 0 && r < rows.count, let session = sessionForRow(rows[r]) else { return }
        isProgrammaticSelect = true
        tableView.deselectRow(r)
        isProgrammaticSelect = false

        selectedSessionId = session.id
        if let completed = session.lastCompletedAt {
            readCursors[session.id] = completed
        }
        Task { try? await PierAPIClient.shared.markSessionsRead([session.id]) }

        applyFiltersAndReload()
        onSelectSession?(session)
    }
}

// MARK: - Context Menu (Rename / Copy ID / Archive)

extension MacSidebarViewController: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let r = tableView.clickedRow
        guard r >= 0 && r < rows.count, let s = sessionForRow(rows[r]) else { return }

        let isPinned = NodeStore.shared.isSessionPinned(s.id)
        let pinItem = NSMenuItem(title: isPinned ? "取消置顶" : "置顶会话", action: #selector(ctxTogglePin(_:)), keyEquivalent: "")
        pinItem.target = self
        pinItem.representedObject = s
        pinItem.image = NSImage(systemSymbolName: isPinned ? "pin.slash" : "pin", accessibilityDescription: nil)
        menu.addItem(pinItem)

        menu.addItem(.separator())

        let renameItem = NSMenuItem(title: "重命名会话…", action: #selector(ctxRename(_:)), keyEquivalent: "")
        renameItem.target = self
        renameItem.representedObject = s
        renameItem.image = NSImage(systemSymbolName: "pencil", accessibilityDescription: nil)
        menu.addItem(renameItem)

        let copyItem = NSMenuItem(title: "复制会话 ID", action: #selector(ctxCopyId(_:)), keyEquivalent: "")
        copyItem.target = self
        copyItem.representedObject = s
        copyItem.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil)
        menu.addItem(copyItem)

        menu.addItem(.separator())

        let isArchived = (s.archived == true)
        let archItem = NSMenuItem(title: isArchived ? "取消归档" : "归档会话", action: #selector(ctxToggleArchive(_:)), keyEquivalent: "")
        archItem.target = self
        archItem.representedObject = s
        archItem.image = NSImage(systemSymbolName: isArchived ? "tray.and.arrow.up" : "archivebox", accessibilityDescription: nil)
        menu.addItem(archItem)
    }

    @objc private func ctxTogglePin(_ sender: NSMenuItem) {
        guard let s = sender.representedObject as? PierSession else { return }
        NodeStore.shared.toggleSessionPinned(s.id)
    }

    @objc private func ctxCopyId(_ sender: NSMenuItem) {
        guard let s = sender.representedObject as? PierSession else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s.id, forType: .string)
    }

    @objc private func ctxRename(_ sender: NSMenuItem) {
        guard let s = sender.representedObject as? PierSession, let win = view.window else { return }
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
                await MainActor.run { self?.reloadSessions() }
            }
        }
    }

    @objc private func ctxToggleArchive(_ sender: NSMenuItem) {
        guard let s = sender.representedObject as? PierSession else { return }
        let next = !(s.archived == true)
        Task {
            try? await PierAPIClient.shared.patchSession(id: s.id, archived: next)
            await MainActor.run { [weak self] in self?.reloadSessions() }
        }
    }
}

// MARK: - iOS Section Header (`置顶` / `进行中` / `最近`)

private final class MacSectionHeaderCell: NSTableCellView {
    private let pinIcon = NSImageView()
    private let label = NSTextField.makeLabel("", font: .systemFont(ofSize: 11.5, weight: .semibold), color: MacTheme.textTertiary)

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        pinIcon.image = NSImage(systemSymbolName: "pin.fill", accessibilityDescription: nil)
        pinIcon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 10.0, weight: .semibold)
        pinIcon.contentTintColor = MacTheme.textTertiary
        pinIcon.isHidden = true
        addSubview(pinIcon)
        addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(title: String, showPinIcon: Bool = false) {
        label.stringValue = title
        pinIcon.isHidden = !showPinIcon
        needsLayout = true
    }

    override func layout() {
        super.layout()
        if !pinIcon.isHidden {
            pinIcon.frame = NSRect(x: 16, y: 6.5, width: 11, height: 11)
            label.frame = NSRect(x: 31, y: 5, width: max(60, bounds.width - 47), height: 15)
        } else {
            label.frame = NSRect(x: 16, y: 5, width: max(60, bounds.width - 32), height: 15)
        }
    }
}

// MARK: - Antigravity-Style 2×2 Pulsing Four-Dot Running Indicator (`11×11pt`)

final class MacRunningFourDotsView: NSView {
    private static let animKey = "pierFourDotsWave"
    private static let period: CFTimeInterval = 1.2

    private var dotLayers: [CALayer] = []
    private var isRunningState = false
    private var isAttentionState = false

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        ensureDotLayers()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func ensureDotLayers() {
        guard let host = self.layer else { return }
        if dotLayers.count != 4 {
            dotLayers.forEach { $0.removeFromSuperlayer() }
            dotLayers = (0..<4).map { _ in
                let dl = CALayer()
                dl.cornerRadius = 2.0
                host.addSublayer(dl)
                return dl
            }
        }
        updateDotColors()
        layoutDotFrames()
    }

    private func layoutDotFrames() {
        guard dotLayers.count == 4 else { return }
        let ox = max(0, (bounds.width - 11.0) * 0.5)
        let oy = max(0, (bounds.height - 11.0) * 0.5)
        // Clockwise order: Top-Left (0), Top-Right (1), Bottom-Right (2), Bottom-Left (3)
        let coords: [(CGFloat, CGFloat)] = [(0, 0), (7, 0), (7, 7), (0, 7)]
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (idx, dl) in dotLayers.enumerated() {
            let (x, y) = coords[idx]
            dl.frame = CGRect(x: ox + x, y: oy + y, width: 4.0, height: 4.0)
            dl.cornerRadius = 2.0
        }
        CATransaction.commit()
    }

    private func updateDotColors() {
        guard dotLayers.count == 4 else { return }
        let baseColor = isAttentionState ? MacTheme.approvalAmber : MacTheme.textPrimary
        var cgColor: CGColor = NSColor.white.cgColor
        effectiveAppearance.performAsCurrentDrawingAppearance {
            cgColor = baseColor.cgColor
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for dl in dotLayers {
            dl.backgroundColor = cgColor
        }
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateDotColors()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        ensureDotLayers()
        syncAnimations()
    }

    override func layout() {
        super.layout()
        ensureDotLayers()
        syncAnimations()
    }

    func configure(isRunning: Bool, needsAttention: Bool) {
        let colorChanged = (isAttentionState != needsAttention)
        isRunningState = isRunning
        isAttentionState = needsAttention
        isHidden = !isRunning
        ensureDotLayers()
        if colorChanged {
            updateDotColors()
        }
        syncAnimations()
    }

    private func syncAnimations() {
        guard dotLayers.count == 4 else { return }
        if !isRunningState || isHidden || window == nil {
            for dl in dotLayers {
                dl.removeAnimation(forKey: Self.animKey)
            }
            return
        }
        if dotLayers[0].animation(forKey: Self.animKey) != nil {
            return
        }
        let now = CACurrentMediaTime()
        let cycleOrigin = now - now.truncatingRemainder(dividingBy: Self.period) - Self.period
        let waveValues: [NSNumber] = [0.78, 0.68, 0.46, 0.24, 0.15, 0.24, 0.46, 0.68, 0.78]
        let keyTimes: [NSNumber] = [0.0, 0.125, 0.25, 0.375, 0.5, 0.625, 0.75, 0.875, 1.0]

        for (idx, dl) in dotLayers.enumerated() {
            let anim = CAKeyframeAnimation(keyPath: "opacity")
            anim.values = waveValues
            anim.keyTimes = keyTimes
            anim.duration = Self.period
            anim.repeatCount = .infinity
            anim.isRemovedOnCompletion = false
            anim.calculationMode = .linear
            anim.beginTime = cycleOrigin + Double(idx) * (Self.period / 4.0)
            dl.add(anim, forKey: Self.animKey)
        }
    }
}

// MARK: - Unified Clean Session Row (No Emphasized Live Box; Antigravity 4-Dot Pulse Left of Pin)

private final class MaciOSSessionCardCell: NSTableCellView {
    var onTogglePin: (() -> Void)?

    private let selectionBg = MacThemedView()
    private let brandLogoView = NSImageView()
    private let titleLabel = NSTextField.makeLabel("", font: .systemFont(ofSize: 13.5, weight: .semibold), color: MacTheme.textPrimary)
    private let unreadDot = MacThemedView()
    private let runningDotsView = MacRunningFourDotsView()
    private let pinButton = NSButton()
    private let timeLabel = NSTextField.makeLabel("", font: .systemFont(ofSize: 11.5), color: MacTheme.textTertiary)
    private let previewLabel = NSTextField.makeLabel("", font: .systemFont(ofSize: 12.0), color: MacTheme.textSecondary)
    private let agentLabel = NSTextField.makeLabel("", font: .systemFont(ofSize: 11.5, weight: .medium))
    private let pathLabel = NSTextField.makeLabel("", font: .monospacedSystemFont(ofSize: 11.0, weight: .regular), color: MacTheme.textTertiary)
    private let separator = MacThemedView()
    private var trackingAreaRef: NSTrackingArea?
    private var isPinnedSession = false
    private var isLiveSession = false
    private var isHovered = false

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        selectionBg.cornerRadiusValue = 10
        unreadDot.cornerRadiusValue = 3.5
        unreadDot.backgroundFillColor = MacTheme.linkBlue
        runningDotsView.isHidden = true
        pathLabel.lineBreakMode = .byTruncatingMiddle
        separator.backgroundFillColor = MacTheme.hairlineSeparator

        pinButton.bezelStyle = .inline
        pinButton.isBordered = false
        pinButton.target = self
        pinButton.action = #selector(didClickPin)
        pinButton.isHidden = true

        [selectionBg, brandLogoView, titleLabel, unreadDot, runningDotsView, pinButton, timeLabel, previewLabel, agentLabel, pathLabel, separator].forEach {
            addSubview($0)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func prepareForReuse() {
        super.prepareForReuse()
        isHovered = false
        onTogglePin = nil
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let old = trackingAreaRef { removeTrackingArea(old) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        syncPinAppearance()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        syncPinAppearance()
    }

    @objc private func didClickPin() {
        onTogglePin?()
    }

    private func syncPinAppearance() {
        let visible = isPinnedSession || isHovered
        pinButton.isHidden = !visible
        pinButton.image = NSImage(systemSymbolName: isPinnedSession ? "pin.fill" : "pin", accessibilityDescription: isPinnedSession ? "取消置顶" : "置顶会话")
        pinButton.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 10.5, weight: .semibold)
        pinButton.contentTintColor = isPinnedSession ? MacTheme.accent : MacTheme.textSecondary
        pinButton.toolTip = isPinnedSession ? "取消置顶" : "置顶会话"
        needsLayout = true
    }

    func configure(
        session: PierSession,
        isLive: Bool,
        isUnread: Bool,
        isPinned: Bool,
        isSelected: Bool,
        hideSeparator: Bool
    ) {
        self.isPinnedSession = isPinned
        self.isLiveSession = isLive

        // No emphasized box/border for running sessions — only subtle neutral selection fill when selected
        selectionBg.backgroundFillColor = isSelected ? MacTheme.selectedRowFill : .clear
        brandLogoView.image = MacBrandLogo.image(forAgent: session.agent, size: 18)
        unreadDot.isHidden = !isUnread || isLive

        titleLabel.stringValue = session.displayTitle
        runningDotsView.configure(isRunning: isLive, needsAttention: session.activity?.needsAttention == true)
        timeLabel.isHidden = isLive
        timeLabel.stringValue = isLive ? "" : PierDateFormatter.relativeString(from: session.displayTimestamp)

        if let preview = session.realPreview {
            previewLabel.stringValue = preview.replacingOccurrences(of: "\n", with: " ")
            previewLabel.textColor = MacTheme.textSecondary
            previewLabel.isHidden = false
        } else {
            previewLabel.stringValue = ""
            previewLabel.isHidden = true
        }

        agentLabel.stringValue = PierBrandNames.label(for: session.agent)
        agentLabel.textColor = MacTheme.brandColor(for: session.agent)

        if session.activity?.isWaitingApproval == true {
            pathLabel.font = .systemFont(ofSize: 11.5, weight: .medium)
            pathLabel.textColor = MacTheme.approvalAmber
            pathLabel.lineBreakMode = .byTruncatingTail
            pathLabel.stringValue = "等待审批"
        } else if session.activity?.isWaitingInput == true {
            pathLabel.font = .systemFont(ofSize: 11.5, weight: .medium)
            pathLabel.textColor = MacTheme.approvalAmber
            pathLabel.lineBreakMode = .byTruncatingTail
            pathLabel.stringValue = "等待输入"
        } else if isLive,
                  let focusText = session.activity?.focus?.text?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !focusText.isEmpty {
            pathLabel.font = .systemFont(ofSize: 11.5, weight: .regular)
            pathLabel.textColor = MacTheme.textSecondary
            pathLabel.lineBreakMode = .byTruncatingTail
            pathLabel.stringValue = focusText
        } else if isLive,
                  let waitText = session.activity?.waitingSummary,
                  !waitText.isEmpty {
            pathLabel.font = .systemFont(ofSize: 11.5, weight: .regular)
            pathLabel.textColor = MacTheme.textSecondary
            pathLabel.lineBreakMode = .byTruncatingTail
            pathLabel.stringValue = waitText
        } else {
            pathLabel.font = .monospacedSystemFont(ofSize: 11.0, weight: .regular)
            pathLabel.textColor = MacTheme.textTertiary
            pathLabel.lineBreakMode = .byTruncatingMiddle
            pathLabel.stringValue = session.shortPath.isEmpty ? session.deviceDisplayName : session.shortPath
        }

        separator.isHidden = hideSeparator || isSelected
        syncPinAppearance()
    }

    override func layout() {
        super.layout()
        let w = max(180, bounds.width)
        let h = bounds.height

        selectionBg.frame = NSRect(x: 6, y: 2, width: w - 12, height: h - 4)
        brandLogoView.frame = NSRect(x: 15, y: floor((h - 18) * 0.5), width: 18, height: 18)

        let leftTextX: CGFloat = 44
        let rightEdgePad: CGFloat = 14
        var rightCursor = w - rightEdgePad

        if !pinButton.isHidden {
            pinButton.frame = NSRect(x: rightCursor - 17, y: 8.5, width: 17, height: 17)
            rightCursor = pinButton.frame.minX - 6
        }

        let rightIndicatorMinX: CGFloat
        if isLiveSession {
            runningDotsView.frame = NSRect(x: rightCursor - 11, y: 11.5, width: 11, height: 11)
            rightIndicatorMinX = runningDotsView.frame.minX
        } else {
            // Exact fitting width so time ("1m", "12/28") NEVER clips to "1..."!
            let timeW = timeLabel.exactFittingWidth
            timeLabel.frame = NSRect(x: rightCursor - timeW, y: 9, width: timeW, height: 16)
            rightIndicatorMinX = timeLabel.frame.minX
        }

        var titleMaxX = rightIndicatorMinX - 7
        if !unreadDot.isHidden {
            unreadDot.frame = NSRect(x: titleMaxX - 7, y: 13.5, width: 7, height: 7)
            titleMaxX -= 13
        }
        titleLabel.frame = NSRect(x: leftTextX, y: 8, width: max(40, titleMaxX - leftTextX), height: 18)

        let metaY: CGFloat
        if !previewLabel.isHidden {
            previewLabel.frame = NSRect(x: leftTextX, y: 28, width: max(50, w - leftTextX - rightEdgePad), height: 16)
            metaY = 47
        } else {
            metaY = 29
        }

        let agentW = agentLabel.exactFittingWidth
        agentLabel.frame = NSRect(x: leftTextX, y: metaY, width: agentW, height: 15)
        let pathX = agentLabel.frame.maxX + 6
        pathLabel.frame = NSRect(x: pathX, y: metaY, width: max(30, w - pathX - rightEdgePad), height: 15)

        separator.frame = NSRect(x: leftTextX, y: h - 1, width: max(40, w - leftTextX - rightEdgePad), height: 1)
    }
}
