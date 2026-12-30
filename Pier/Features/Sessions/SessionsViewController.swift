import UIKit

final class SessionsViewController: UIViewController {
    private enum FilterKind: Equatable {
        case all
        case running
        case pinned
        case agent(String)
        case archived
    }

    private enum SectionKind: Equatable {
        case pinned
        case live
        case recent
    }

    private struct SectionModel {
        let kind: SectionKind
        let title: String
        let items: [PierSession]
    }

    private let backdrop = PierBackdropView()
    private let searchContainer = GlassCardView(style: .standard, cornerRadius: 18)
    private let searchField = UITextField()
    private let cancelSearchButton = UIButton(type: .system)
    private let offlineBanner = GlassCardView(style: .danger, cornerRadius: 14)
    private let offlineLabel = UILabel()
    private let tableView = UITableView(frame: .zero, style: .plain)
    private let refreshControl = UIRefreshControl()
    private let emptyView = PierEmptyStateView()

    // Compact single-row top bar controls (native UIBarButtonItem for zero Liquid Glass clipping)
    private var sseStatusItem: UIBarButtonItem!
    private var filterBarItem: UIBarButtonItem!

    private var allSessions: [PierSession] = []
    private var liveInboxSessions: [PierSession] = []
    private var recentSessions: [PierSession] = []
    private var sections: [SectionModel] = []
    private var readCursors: [String: String] = [:]
    private var currentFilter: FilterKind = .all
    private var searchQuery: String = ""
    private var isSearchVisible = false
    private var sseClient: PierSSEClient?
    private var debouncedReloadWork: DispatchWorkItem?
    private var isLoading = false

    private var searchHeightConstraint: NSLayoutConstraint!
    private var offlineTopConstraint: NSLayoutConstraint!

    override func viewDidLoad() {
        super.viewDidLoad()
        setupNavBar()
        setupUI()
        setupSSE()
        loadSessions(useETag: false)

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleNodeChanged),
            name: .pierNodeDidChange,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleSessionsShouldRefresh),
            name: .pierSessionsShouldRefresh,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handlePinnedSessionsChanged),
            name: .pierPinnedSessionsDidChange,
            object: nil
        )
    }

    @objc private func handlePinnedSessionsChanged() {
        rebuildFilterMenu()
        applyFilters()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if navigationController?.viewControllers.count == 1,
           let mainTab = tabBarController as? MainTabBarController {
            mainTab.syncTabBarVisibility(for: navigationController!, animated: animated)
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        loadSessions(useETag: true)
    }

    deinit {
        sseClient?.stop()
    }

    // MARK: - Compact Single-Row Top Bar (No Large Title, No Permanent Search/Filter Rows)

    private func setupNavBar() {
        navigationController?.navigationBar.prefersLargeTitles = false
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.title = nil

        // Native UIBarButtonItems so iOS 26/27 Liquid Glass pills auto-size cleanly with zero wrapping/clipping!
        let dotCfg = UIImage.SymbolConfiguration(pointSize: 9, weight: .bold)
        sseStatusItem = UIBarButtonItem(
            image: UIImage(systemName: "circle.fill", withConfiguration: dotCfg),
            style: .plain,
            target: self,
            action: #selector(didPullToRefresh)
        )
        sseStatusItem.tintColor = PierTheme.textTertiary

        filterBarItem = UIBarButtonItem(title: "会话 ▾", menu: nil)
        filterBarItem.setTitleTextAttributes([
            .font: UIFont.systemFont(ofSize: 15.5, weight: .semibold)
        ], for: .normal)
        filterBarItem.setTitleTextAttributes([
            .font: UIFont.systemFont(ofSize: 15.5, weight: .semibold)
        ], for: .highlighted)
        filterBarItem.tintColor = PierTheme.textPrimary

        navigationItem.leftBarButtonItems = [sseStatusItem, filterBarItem]

        // Right: Search toggle + Compose (+) in the exact same single row
        let composeBtn = UIBarButtonItem(
            image: UIImage(systemName: "plus"),
            style: .plain,
            target: self,
            action: #selector(didTapCompose)
        )
        let searchBtn = UIBarButtonItem(
            image: UIImage(systemName: "magnifyingglass"),
            style: .plain,
            target: self,
            action: #selector(toggleSearchBar)
        )
        navigationItem.rightBarButtonItems = [composeBtn, searchBtn]

        rebuildFilterMenu()
    }

    private func setupUI() {
        view.addSubview(backdrop)
        backdrop.translatesAutoresizingMaskIntoConstraints = false

        // Table extends edge-to-edge right under the single-row Liquid Glass navigation bar!
        tableView.backgroundColor = .clear
        tableView.separatorStyle = .none
        tableView.dataSource = self
        tableView.delegate = self
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 76
        tableView.sectionHeaderTopPadding = 0
        tableView.contentInset = UIEdgeInsets(top: 2, left: 0, bottom: 20, right: 0)
        tableView.keyboardDismissMode = .onDrag
        tableView.register(InboxLiveSessionCell.self, forCellReuseIdentifier: InboxLiveSessionCell.reuseId)
        tableView.register(SessionCardCell.self, forCellReuseIdentifier: SessionCardCell.reuseId)
        refreshControl.addTarget(self, action: #selector(didPullToRefresh), for: .valueChanged)
        tableView.refreshControl = refreshControl
        tableView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(tableView)

        // Collapsible on-demand Liquid Glass search overlay (0pt when hidden!)
        searchContainer.isHidden = true
        searchContainer.alpha = 0
        searchContainer.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(searchContainer)

        searchField.placeholder = "搜索会话、目录或 Agent…"
        searchField.font = .systemFont(ofSize: 15)
        searchField.textColor = PierTheme.textPrimary
        searchField.clearButtonMode = .whileEditing
        searchField.returnKeyType = .search
        searchField.autocorrectionType = .no
        searchField.addTarget(self, action: #selector(searchTextDidChange), for: .editingChanged)
        searchField.translatesAutoresizingMaskIntoConstraints = false

        var cancelCfg = UIButton.Configuration.plain()
        cancelCfg.title = "取消"
        cancelCfg.baseForegroundColor = PierTheme.accent
        cancelCfg.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 6, bottom: 4, trailing: 6)
        cancelSearchButton.configuration = cancelCfg
        cancelSearchButton.setContentHuggingPriority(.required, for: .horizontal)
        cancelSearchButton.addTarget(self, action: #selector(closeSearchBar), for: .touchUpInside)

        let searchIcon = UIImageView(image: UIImage(systemName: "magnifyingglass"))
        searchIcon.tintColor = PierTheme.textTertiary
        searchIcon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        searchIcon.setContentHuggingPriority(.required, for: .horizontal)

        let searchRow = UIStackView(arrangedSubviews: [searchIcon, searchField, cancelSearchButton])
        searchRow.axis = .horizontal
        searchRow.alignment = .center
        searchRow.spacing = 8
        searchRow.translatesAutoresizingMaskIntoConstraints = false
        searchContainer.addSubview(searchRow)

        // Connection degraded banner (hidden normally -> 0pt)
        offlineBanner.isHidden = true
        offlineBanner.translatesAutoresizingMaskIntoConstraints = false
        offlineLabel.text = "实时连接中断，正在自动重连…"
        offlineLabel.font = .systemFont(ofSize: 12.5, weight: .medium)
        offlineLabel.textColor = PierTheme.dangerRed
        offlineLabel.textAlignment = .center
        offlineLabel.translatesAutoresizingMaskIntoConstraints = false
        offlineBanner.addSubview(offlineLabel)
        view.addSubview(offlineBanner)

        emptyView.isHidden = true
        emptyView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(emptyView)

        searchHeightConstraint = searchContainer.heightAnchor.constraint(equalToConstant: 0)
        offlineTopConstraint = offlineBanner.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 4)

        NSLayoutConstraint.activate([
            backdrop.topAnchor.constraint(equalTo: view.topAnchor),
            backdrop.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            backdrop.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            tableView.topAnchor.constraint(equalTo: view.topAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            searchContainer.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 4),
            searchContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 14),
            searchContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -14),
            searchHeightConstraint,

            searchRow.topAnchor.constraint(equalTo: searchContainer.glassContentView.topAnchor, constant: 4),
            searchRow.bottomAnchor.constraint(equalTo: searchContainer.glassContentView.bottomAnchor, constant: -4),
            searchRow.leadingAnchor.constraint(equalTo: searchContainer.glassContentView.leadingAnchor, constant: 12),
            searchRow.trailingAnchor.constraint(equalTo: searchContainer.glassContentView.trailingAnchor, constant: -8),

            offlineTopConstraint,
            offlineBanner.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            offlineBanner.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            offlineLabel.topAnchor.constraint(equalTo: offlineBanner.glassContentView.topAnchor, constant: 7),
            offlineLabel.bottomAnchor.constraint(equalTo: offlineBanner.glassContentView.bottomAnchor, constant: -7),
            offlineLabel.leadingAnchor.constraint(equalTo: offlineBanner.glassContentView.leadingAnchor, constant: 12),
            offlineLabel.trailingAnchor.constraint(equalTo: offlineBanner.glassContentView.trailingAnchor, constant: -12),

            emptyView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            emptyView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            emptyView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            emptyView.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
    }

    // MARK: - Search Bar Toggle (Animated)

    @objc private func toggleSearchBar() {
        if isSearchVisible {
            closeSearchBar()
        } else {
            openSearchBar()
        }
    }

    private func openSearchBar() {
        isSearchVisible = true
        searchContainer.isHidden = false
        searchHeightConstraint.constant = 42
        offlineTopConstraint.constant = 52
        UIView.animate(withDuration: 0.25, delay: 0, usingSpringWithDamping: 0.86, initialSpringVelocity: 0.4) {
            self.searchContainer.alpha = 1
            self.tableView.contentInset.top = 52
            self.view.layoutIfNeeded()
        }
        searchField.becomeFirstResponder()
    }

    @objc private func closeSearchBar() {
        isSearchVisible = false
        searchField.resignFirstResponder()
        searchField.text = ""
        searchQuery = ""
        applyFilters()
        searchHeightConstraint.constant = 0
        offlineTopConstraint.constant = 4
        UIView.animate(withDuration: 0.22, animations: {
            self.searchContainer.alpha = 0
            self.tableView.contentInset.top = 2
            self.view.layoutIfNeeded()
        }, completion: { _ in
            if !self.isSearchVisible {
                self.searchContainer.isHidden = true
            }
        })
    }

    @objc private func searchTextDidChange() {
        searchQuery = searchField.text ?? ""
        applyFilters()
    }

    // MARK: - SSE & Data Loading

    private func setupSSE() {
        sseClient?.stop()
        let client = PierSSEClient(sessionId: nil)
        client.onStateChange = { [weak self] state in
            guard let self = self else { return }
            switch state {
            case .connected:
                self.sseStatusItem.tintColor = PierTheme.codexGreen
                self.setOfflineBannerVisible(false)
            case .connecting:
                self.sseStatusItem.tintColor = PierTheme.approvalAmber
                self.setOfflineBannerVisible(false)
            case .disconnected:
                self.sseStatusItem.tintColor = PierTheme.dangerRed
                self.setOfflineBannerVisible(!self.allSessions.isEmpty)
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
        client.onUnauthorized = { [weak self] in
            self?.handleUnauthorized()
        }
        sseClient = client
        client.start()
    }

    private func setOfflineBannerVisible(_ visible: Bool) {
        offlineBanner.isHidden = !visible
        let baseTop: CGFloat = isSearchVisible ? 52 : 2
        tableView.contentInset.top = visible ? (baseTop + 40) : baseTop
    }

    private func scheduleDebouncedReload() {
        debouncedReloadWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.loadSessions(useETag: true)
        }
        debouncedReloadWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    @objc private func handleSessionsShouldRefresh() {
        loadSessions(useETag: false)
    }

    @objc private func handleNodeChanged() {
        allSessions.removeAll()
        liveInboxSessions.removeAll()
        recentSessions.removeAll()
        sections.removeAll()
        tableView.reloadData()
        setupSSE()
        loadSessions(useETag: false)
    }

    @objc private func didPullToRefresh() {
        Task {
            try? await PierAPIClient.shared.refreshCatalog(includeHidden: false)
            await MainActor.run {
                self.loadSessions(useETag: false)
            }
        }
    }

    private func loadSessions(useETag: Bool) {
        guard !isLoading else { return }
        isLoading = true
        NodeStore.shared.syncPinnedSessionsFromServer()
        let showHidden = (currentFilter == .archived)

        if allSessions.isEmpty && !refreshControl.isRefreshing {
            emptyView.isHidden = false
            emptyView.configure(
                symbol: "arrow.triangle.2.circlepath",
                title: "正在同步工作区会话…",
                message: NodeStore.shared.activeNode.normalizedOrigin
            )
        }

        Task {
            do {
                async let sessionsTask = PierAPIClient.shared.listSessions(includeHidden: showHidden, useETag: useETag)
                async let cursorsTask = try? PierAPIClient.shared.readReadCursors()
                let sessions = try await sessionsTask
                let cursors = await cursorsTask ?? [:]
                await MainActor.run {
                    self.isLoading = false
                    self.refreshControl.endRefreshing()
                    // Preserve exact server order from GET /api/sessions (already ranked by recencyAt ?? updatedAt, matching AI Pier Web)
                    self.allSessions = sessions
                    self.readCursors = cursors
                    self.rebuildFilterMenu()
                    self.applyFilters()
                }
            } catch {
                await MainActor.run {
                    self.isLoading = false
                    self.refreshControl.endRefreshing()
                    if let apiErr = error as? PierAPIError, apiErr.isUnauthorized {
                        self.handleUnauthorized()
                        return
                    }
                    if self.allSessions.isEmpty {
                        self.emptyView.isHidden = false
                        self.emptyView.configure(
                            symbol: "wifi.exclamationmark",
                            title: "无法加载会话",
                            message: error.localizedDescription,
                            buttonTitle: "重试"
                        ) { [weak self] in
                            self?.loadSessions(useETag: false)
                        }
                    }
                }
            }
        }
    }

    private func handleUnauthorized() {
        NodeStore.shared.setToken(nil)
    }

    // MARK: - Single-Row Filter & Node Dropdown Menu

    private func rebuildFilterMenu() {
        let active = allSessions.filter { $0.archived != true }
        let liveCount = active.filter { $0.activity?.isRunning == true || $0.activity?.needsAttention == true }.count
        let pinnedCount = active.filter { NodeStore.shared.isSessionPinned($0.id) }.count

        func selectFilter(_ kind: FilterKind) {
            let wasArchived = (self.currentFilter == .archived)
            self.currentFilter = kind
            self.rebuildFilterMenu()
            if (kind == .archived) != wasArchived {
                self.loadSessions(useETag: false)
            } else {
                self.applyFilters()
            }
        }

        var filterActions: [UIAction] = [
            UIAction(
                title: "全部（\(active.count)）",
                image: UIImage(systemName: "tray.full"),
                state: currentFilter == .all ? .on : .off
            ) { _ in selectFilter(.all) },
            UIAction(
                title: liveCount > 0 ? "进行中（\(liveCount)）" : "进行中",
                image: UIImage(systemName: "bolt.fill"),
                state: currentFilter == .running ? .on : .off
            ) { _ in selectFilter(.running) },
            UIAction(
                title: pinnedCount > 0 ? "已置顶（\(pinnedCount)）" : "已置顶",
                image: UIImage(systemName: "pin.fill"),
                state: currentFilter == .pinned ? .on : .off
            ) { _ in selectFilter(.pinned) }
        ]

        var seenAgents = Set<String>()
        for s in active {
            let label = PierTheme.brandLabel(for: s.agent)
            if seenAgents.insert(label).inserted {
                let count = active.filter { PierTheme.brandLabel(for: $0.agent) == label }.count
                filterActions.append(UIAction(
                    title: "\(label)（\(count)）",
                    image: PierBrandLogo.image(forAgent: s.agent, size: 18),
                    state: currentFilter == .agent(label) ? .on : .off
                ) { _ in selectFilter(.agent(label)) })
            }
        }

        filterActions.append(UIAction(
            title: "已归档",
            image: UIImage(systemName: "archivebox"),
            state: currentFilter == .archived ? .on : .off
        ) { _ in selectFilter(.archived) })

        let nodeActions: [UIAction] = NodeStore.shared.nodes.map { node in
            UIAction(
                title: node.name,
                subtitle: node.normalizedOrigin,
                state: node.id == NodeStore.shared.activeNodeId ? .on : .off
            ) { _ in
                NodeStore.shared.selectNode(id: node.id)
            }
        }
        let addNodeAction = UIAction(title: "新增节点…", image: UIImage(systemName: "plus.circle")) { [weak self] _ in
            let editor = NodeEditorViewController(node: nil) { saved in
                NodeStore.shared.selectNode(id: saved.id)
            }
            self?.present(UINavigationController(rootViewController: editor), animated: true)
        }
        let nodesMenu = UIMenu(title: "切换服务器节点", image: UIImage(systemName: "server.rack"), children: nodeActions + [addNodeAction])
        let filtersGroup = UIMenu(title: "筛选会话", options: .displayInline, children: filterActions)
        filterBarItem.menu = UIMenu(children: [filtersGroup, nodesMenu])

        // Native single-line title on UIBarButtonItem (auto-sizes Liquid Glass pill)
        switch currentFilter {
        case .all:
            filterBarItem.title = active.isEmpty ? "会话 ▾" : "全部 \(active.count) ▾"
        case .running:
            filterBarItem.title = "进行中 \(liveCount) ▾"
        case .pinned:
            filterBarItem.title = "已置顶 \(pinnedCount) ▾"
        case .agent(let label):
            filterBarItem.title = "\(label) ▾"
        case .archived:
            filterBarItem.title = "已归档 ▾"
        }
    }

    private func applyFilters() {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        let matched = allSessions.filter { s in
            switch currentFilter {
            case .all:
                if s.archived == true { return false }
            case .running:
                if s.archived == true { return false }
                if s.activity?.isRunning != true && s.activity?.needsAttention != true { return false }
            case .pinned:
                if s.archived == true { return false }
                if !NodeStore.shared.isSessionPinned(s.id) { return false }
            case .agent(let label):
                if s.archived == true || PierTheme.brandLabel(for: s.agent) != label { return false }
            case .archived:
                if s.archived != true { return false }
            }

            if q.isEmpty { return true }
            return s.displayTitle.lowercased().contains(q)
                || s.deviceDisplayName.lowercased().contains(q)
                || (s.cwd ?? "").lowercased().contains(q)
                || PierTheme.brandLabel(for: s.agent).lowercased().contains(q)
                || s.id.lowercased().contains(q)
        }

        let isLiveSession: (PierSession) -> Bool = { s in
            if s.activity?.isRunning == true || s.activity?.needsAttention == true {
                return true
            }
            if s.agent == "agy-app" && s.activity?.isActivelyWorking == true {
                return true
            }
            return false
        }

        var nextSections: [SectionModel] = []
        if currentFilter == .archived {
            liveInboxSessions = []
            recentSessions = matched
            if !matched.isEmpty {
                nextSections.append(SectionModel(kind: .recent, title: "已归档", items: matched))
            }
        } else if currentFilter == .pinned {
            let pinnedSorted = matched.sorted {
                (NodeStore.shared.pinnedAt(for: $0.id) ?? 0) > (NodeStore.shared.pinnedAt(for: $1.id) ?? 0)
            }
            liveInboxSessions = pinnedSorted.filter(isLiveSession)
            recentSessions = pinnedSorted.filter { !isLiveSession($0) }
            if !pinnedSorted.isEmpty {
                nextSections.append(SectionModel(kind: .pinned, title: "置顶", items: pinnedSorted))
            }
        } else {
            let pinnedSorted = matched
                .filter { NodeStore.shared.isSessionPinned($0.id) }
                .sorted { (NodeStore.shared.pinnedAt(for: $0.id) ?? 0) > (NodeStore.shared.pinnedAt(for: $1.id) ?? 0) }
            let unpinned = matched.filter { !NodeStore.shared.isSessionPinned($0.id) }

            if !pinnedSorted.isEmpty {
                nextSections.append(SectionModel(kind: .pinned, title: "置顶", items: pinnedSorted))
            }
            if currentFilter == .all || currentFilter == .running {
                let live = unpinned.filter(isLiveSession)
                let rec = unpinned.filter { !isLiveSession($0) }
                liveInboxSessions = live
                recentSessions = rec
                if !live.isEmpty {
                    nextSections.append(SectionModel(kind: .live, title: "进行中", items: live))
                }
                if !rec.isEmpty {
                    nextSections.append(SectionModel(kind: .recent, title: "最近", items: rec))
                }
            } else {
                liveInboxSessions = []
                recentSessions = unpinned
                if !unpinned.isEmpty {
                    nextSections.append(SectionModel(kind: .recent, title: "最近", items: unpinned))
                }
            }
        }

        sections = nextSections
        tableView.reloadData()

        let total = sections.reduce(0) { $0 + $1.items.count }
        if total == 0 {
            emptyView.isHidden = false
            emptyView.configure(
                symbol: "bubble.left.and.text.bubble.right",
                title: q.isEmpty ? "暂无会话" : "没有匹配的会话",
                message: q.isEmpty ? "点击右上角 ＋ 创建新的 Agent 会话。" : "换个关键词或筛选条件试试。",
                buttonTitle: q.isEmpty ? "新建会话" : nil
            ) { [weak self] in
                self?.didTapCompose()
            }
        } else {
            emptyView.isHidden = true
        }
    }

    private func session(at indexPath: IndexPath) -> PierSession {
        sections[indexPath.section].items[indexPath.row]
    }

    private func isSessionUnread(_ session: PierSession) -> Bool {
        guard let completed = PierDateFormatter.parse(session.lastCompletedAt) else { return false }
        guard let cursorRaw = readCursors[session.id], let readAt = PierDateFormatter.parse(cursorRaw) else {
            return true
        }
        return completed.timeIntervalSince(readAt) > 1.0
    }

    @objc private func didTapCompose() {
        let vc = NewSessionViewController { [weak self] pending in
            guard let self = self else { return }
            let detail = SessionDetailViewController(pendingCreation: pending, knownSessions: self.allSessions)
            self.navigationController?.pushViewController(detail, animated: false)
        }
        present(UINavigationController(rootViewController: vc), animated: true)
    }

    private func promptRename(session: PierSession) {
        let alert = UIAlertController(title: "重命名会话", message: nil, preferredStyle: .alert)
        alert.addTextField { tf in
            tf.text = session.displayTitle
            tf.placeholder = "输入新标题"
        }
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "保存", style: .default) { [weak self] _ in
            let title = (alert.textFields?.first?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { return }
            Task {
                try? await PierAPIClient.shared.patchSession(id: session.id, title: title)
                await MainActor.run { self?.loadSessions(useETag: false) }
            }
        })
        present(alert, animated: true)
    }
}

extension SessionsViewController: UITableViewDataSource, UITableViewDelegate {
    func numberOfSections(in tableView: UITableView) -> Int { sections.count }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        guard section >= 0 && section < sections.count else { return 0 }
        return sections[section].items.count
    }

    func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        guard section >= 0 && section < sections.count else { return nil }
        let sec = sections[section]
        if sections.count == 1 && sec.kind == .recent && currentFilter != .archived { return nil }

        let wrap = UIView()
        let lbl = UILabel()
        lbl.font = .systemFont(ofSize: 11.5, weight: .semibold)
        lbl.textColor = PierTheme.textTertiary
        lbl.text = sec.kind == .pinned ? "📌 置顶" : sec.title
        lbl.translatesAutoresizingMaskIntoConstraints = false
        wrap.addSubview(lbl)
        NSLayoutConstraint.activate([
            lbl.leadingAnchor.constraint(equalTo: wrap.leadingAnchor, constant: 18),
            lbl.trailingAnchor.constraint(equalTo: wrap.trailingAnchor, constant: -18),
            lbl.topAnchor.constraint(equalTo: wrap.topAnchor, constant: 4),
            lbl.bottomAnchor.constraint(equalTo: wrap.bottomAnchor, constant: -2)
        ])
        return wrap
    }

    func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        guard section >= 0 && section < sections.count else { return 0 }
        let sec = sections[section]
        if sections.count == 1 && sec.kind == .recent && currentFilter != .archived { return 0 }
        return 22
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let sec = sections[indexPath.section]
        let s = sec.items[indexPath.row]
        let isPinned = NodeStore.shared.isSessionPinned(s.id)
        let isLive = (s.activity?.isRunning == true || s.activity?.needsAttention == true || (s.agent == "agy-app" && s.activity?.isActivelyWorking == true))

        let cell = tableView.dequeueReusableCell(withIdentifier: SessionCardCell.reuseId, for: indexPath) as! SessionCardCell
        let isLast = indexPath.row == sec.items.count - 1
        cell.configure(session: s, isLive: isLive, isUnread: !isLive && isSessionUnread(s), isPinned: isPinned, hideSeparator: isLast)
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        let s = session(at: indexPath)
        Task { try? await PierAPIClient.shared.markSessionsRead([s.id]) }
        let detail = SessionDetailViewController(session: s, knownSessions: allSessions)
        navigationController?.pushViewController(detail, animated: true)
    }

    func tableView(
        _ tableView: UITableView,
        leadingSwipeActionsConfigurationForRowAt indexPath: IndexPath
    ) -> UISwipeActionsConfiguration? {
        let s = session(at: indexPath)
        let isPinned = NodeStore.shared.isSessionPinned(s.id)
        let pinAction = UIContextualAction(style: .normal, title: isPinned ? "取消置顶" : "置顶") { _, _, done in
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            NodeStore.shared.toggleSessionPinned(s.id)
            done(true)
        }
        pinAction.image = UIImage(systemName: isPinned ? "pin.slash.fill" : "pin.fill")
        pinAction.backgroundColor = isPinned ? PierTheme.textSecondary : PierTheme.accent
        return UISwipeActionsConfiguration(actions: [pinAction])
    }

    func tableView(
        _ tableView: UITableView,
        contextMenuConfigurationForRowAt indexPath: IndexPath,
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        let s = session(at: indexPath)
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            let isPinned = NodeStore.shared.isSessionPinned(s.id)
            let pinAct = UIAction(
                title: isPinned ? "取消置顶" : "置顶会话",
                image: UIImage(systemName: isPinned ? "pin.slash" : "pin")
            ) { _ in
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                NodeStore.shared.toggleSessionPinned(s.id)
            }
            let renameAct = UIAction(title: "重命名会话", image: UIImage(systemName: "pencil")) { _ in
                self?.promptRename(session: s)
            }
            let copyAct = UIAction(title: "复制会话 ID", image: UIImage(systemName: "doc.on.doc")) { _ in
                UIPasteboard.general.string = s.id
            }
            let isArchived = (s.archived == true)
            let archAct = UIAction(
                title: isArchived ? "取消归档" : "归档会话",
                image: UIImage(systemName: isArchived ? "tray.and.arrow.up" : "archivebox")
            ) { _ in
                Task {
                    try? await PierAPIClient.shared.patchSession(id: s.id, archived: !isArchived)
                    await MainActor.run { self?.loadSessions(useETag: false) }
                }
            }
            return UIMenu(children: [pinAct, renameAct, copyAct, archAct])
        }
    }

    func tableView(
        _ tableView: UITableView,
        trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath
    ) -> UISwipeActionsConfiguration? {
        let s = session(at: indexPath)
        let isArchived = s.archived == true
        let archiveAction = UIContextualAction(style: .normal, title: isArchived ? "取消归档" : "归档") { [weak self] _, _, done in
            Task {
                try? await PierAPIClient.shared.patchSession(id: s.id, archived: !isArchived)
                await MainActor.run {
                    self?.loadSessions(useETag: false)
                    done(true)
                }
            }
        }
        archiveAction.backgroundColor = PierTheme.accent

        let renameAction = UIContextualAction(style: .normal, title: "重命名") { [weak self] _, _, done in
            self?.promptRename(session: s)
            done(true)
        }
        renameAction.backgroundColor = PierTheme.textSecondary
        return UISwipeActionsConfiguration(actions: [archiveAction, renameAction])
    }
}
