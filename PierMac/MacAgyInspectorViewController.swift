import AppKit
import WebKit

/// Right-hand Antigravity & Remote File Preview Inspector Panel (aligned 44pt unified header + WebKit SVG/Markdown preview + `MacComposerBarView` for Side Chat).
final class MacAgyInspectorViewController: NSViewController, WKNavigationDelegate {
    private struct LinkedFileRequest: Equatable {
        let path: String
        let baseDir: String?
        let fragment: String?
        let displayName: String
    }

    private enum DetailRoute: Equatable {
        case none
        case transcript(targetId: String, targetKind: String, title: String)
        case artifact(item: AgyArtifactItem)
        case linkedFile(req: LinkedFileRequest)
    }

    var onCountsUpdated: ((AgyPanelCounts?) -> Void)?
    var onRequestNewSideChatSheet: (() -> Void)?
    var onRequestCollapsePanel: (() -> Void)?

    private var currentSession: PierSession?
    private var overview: AgyPanelOverview?
    private var selectedTab: Int = 0
    private var route: DetailRoute = .none

    // Overview UI (44pt header bar aligned horizontally with Sidebar & Main Chat)
    private let overviewContainer = MacThemedView()
    private let tabSegmented = NSSegmentedControl(labels: ["Side Chat", "Sub-agents", "文档"], trackingMode: .selectOne, target: nil, action: nil)
    private let overviewNewSideBtn = NSButton()
    private let overviewRefreshBtn = NSButton()
    private let overviewDivider = MacHairlineView()
    private let listScrollView = NSScrollView()
    private let listTableView = NSTableView()
    private let listDelegate = OverviewListAdapter()
    private let overviewStatusLabel = NSTextField.makeLabel("", font: .systemFont(ofSize: 12.5), color: MacTheme.textTertiary, lines: 3)

    // Transcript Drill-down UI (Side Chat & Sub-agents)
    private let transcriptContainer = MacThemedView()
    private let trBackBtn = NSButton()
    private let trTitleLabel = NSTextField.makeLabel("", font: .systemFont(ofSize: 13, weight: .semibold))
    private let trRefreshBtn = NSButton()
    private let trHeaderDivider = MacHairlineView()
    private let trScrollView = NSScrollView()
    private let trTableView = NSTableView()
    private let trAdapter = TranscriptTableAdapter()

    // Side Chat Bottom Reply Bar (reusing iOS-unified `MacComposerBarView`!)
    private let sidecarNoticeBar = MacThemedView()
    private let sidecarNoticeLabel = NSTextField.makeLabel("", font: .systemFont(ofSize: 11.5), color: MacTheme.approvalAmber, lines: 2)
    private let sidecarRetryBtn = NSButton()
    private var sidecarNoticeHeight: NSLayoutConstraint!
    private let sideChatComposer = MacComposerBarView()
    private var sideComposerHeight: NSLayoutConstraint!

    private var currentTranscript: AgyTranscriptResponse?
    private var optimisticReplyText: String?
    private var awaitingReplySince: Date?
    private var isSendingReply = false
    private var replyPollTask: Task<Void, Never>?
    private var lastTranscriptWidth: Int = 0
    private var activePopover: NSPopover?

    // Artifact & Remote Linked File Drill-down UI
    private let artifactContainer = MacThemedView()
    private let artBackBtn = NSButton()
    private let artFileIconView = NSImageView()
    private let artTitleLabel = NSTextField.makeLabel("", font: .systemFont(ofSize: 13, weight: .semibold))
    private let artModeBtn = NSButton()
    private let artCopyBtn = NSButton()
    private let artFinderBtn = NSButton()
    private let artCloseBtn = NSButton()
    private let artHeaderDivider = MacHairlineView()
    private lazy var artWebView: WKWebView = {
        let cfg = WKWebViewConfiguration()
        let wv = WKWebView(frame: .zero, configuration: cfg)
        wv.allowsMagnification = true
        wv.navigationDelegate = self
        wv.setValue(false, forKey: "drawsBackground")
        return wv
    }()
    private let artRawScroll = NSScrollView()
    private let artRawTextView = NSTextView(frame: NSRect(x: 0, y: 0, width: 360, height: 400))
    private var artCopyTrailingToFinder: NSLayoutConstraint!
    private var artCopyTrailingToClose: NSLayoutConstraint!
    private var loadedArtifact: AgyArtifactContentResponse?
    private var currentFileFragment: String?
    private var fileBackStack: [DetailRoute] = []
    private var fileLoadRevision: Int = 0
    private var showRawArtifact = false

    override func loadView() {
        let root = MacThemedView(frame: NSRect(x: 0, y: 0, width: 390, height: 740))
        root.backgroundFillColor = MacTheme.panelFill
        self.view = root
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        setupOverviewUI()
        setupTranscriptUI()
        setupArtifactUI()
        showRoute(.none)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleTypographyDidChange),
            name: .pierTypographyDidChange,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleAppearanceDidChange),
            name: .pierAppearanceDidChange,
            object: nil
        )
    }

    deinit {
        replyPollTask?.cancel()
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func handleAppearanceDidChange() {
        if !artifactContainer.isHidden && loadedArtifact != nil {
            renderLoadedArtifact()
        }
    }

    @objc private func handleTypographyDidChange() {
        artRawTextView.font = MacTypography.codeFont()
        if !transcriptContainer.isHidden && !trAdapter.rows.isEmpty {
            trTableView.reloadData()
            trTableView.noteHeightOfRows(withIndexesChanged: IndexSet(integersIn: 0..<trAdapter.rows.count))
        }
        if !artifactContainer.isHidden && loadedArtifact != nil {
            renderLoadedArtifact()
        }
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        if !transcriptContainer.isHidden {
            let w = Int(trTableView.bounds.width)
            if w > 100 && abs(w - lastTranscriptWidth) >= 2 {
                lastTranscriptWidth = w
                if !trAdapter.rows.isEmpty {
                    trTableView.noteHeightOfRows(withIndexesChanged: IndexSet(integersIn: 0..<trAdapter.rows.count))
                }
            }
        }
    }

    // MARK: - Setup Overview List (44pt Header Bar)

    private func setupOverviewUI() {
        overviewContainer.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(overviewContainer)

        tabSegmented.selectedSegment = 0
        tabSegmented.segmentStyle = .rounded
        tabSegmented.controlSize = .small
        tabSegmented.font = .systemFont(ofSize: 11.5, weight: .medium)
        tabSegmented.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        tabSegmented.target = self
        tabSegmented.action = #selector(didChangeTab)

        overviewNewSideBtn.bezelStyle = .inline
        overviewNewSideBtn.isBordered = false
        overviewNewSideBtn.image = NSImage(systemSymbolName: "plus", accessibilityDescription: "新建 Side Chat")
        overviewNewSideBtn.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 13.0, weight: .semibold)
        overviewNewSideBtn.contentTintColor = MacTheme.accent
        overviewNewSideBtn.toolTip = "新建 Side Chat"
        overviewNewSideBtn.target = self
        overviewNewSideBtn.action = #selector(didTapNewSideChat)

        overviewRefreshBtn.bezelStyle = .inline
        overviewRefreshBtn.isBordered = false
        overviewRefreshBtn.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: "刷新面板")
        overviewRefreshBtn.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 12.5, weight: .medium)
        overviewRefreshBtn.contentTintColor = MacTheme.textSecondary
        overviewRefreshBtn.target = self
        overviewRefreshBtn.action = #selector(didRefreshOverview)

        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("agyItem"))
        col.resizingMask = .autoresizingMask
        listTableView.addTableColumn(col)
        listTableView.headerView = nil
        listTableView.usesAutomaticRowHeights = false
        listTableView.rowHeight = 56
        listTableView.intercellSpacing = .zero
        listTableView.backgroundColor = .clear
        listTableView.selectionHighlightStyle = .none
        listTableView.style = .plain
        listTableView.dataSource = listDelegate
        listTableView.delegate = listDelegate

        listDelegate.onSelectRow = { [weak self] row in
            self?.handleSelectOverviewRow(row)
        }

        listScrollView.drawsBackground = false
        listScrollView.hasVerticalScroller = true
        listScrollView.autohidesScrollers = true
        listScrollView.documentView = listTableView

        overviewStatusLabel.alignment = .center

        [tabSegmented, overviewNewSideBtn, overviewRefreshBtn, overviewDivider, listScrollView, overviewStatusLabel].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            overviewContainer.addSubview($0)
        }

        NSLayoutConstraint.activate([
            overviewContainer.topAnchor.constraint(equalTo: view.topAnchor),
            overviewContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            overviewContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            overviewContainer.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            tabSegmented.leadingAnchor.constraint(equalTo: overviewContainer.leadingAnchor, constant: 12),
            tabSegmented.trailingAnchor.constraint(lessThanOrEqualTo: overviewNewSideBtn.leadingAnchor, constant: -6),
            tabSegmented.centerYAnchor.constraint(equalTo: overviewContainer.topAnchor, constant: MacTheme.headerBarHeight * 0.5),

            overviewRefreshBtn.trailingAnchor.constraint(equalTo: overviewContainer.trailingAnchor, constant: -10),
            overviewRefreshBtn.centerYAnchor.constraint(equalTo: tabSegmented.centerYAnchor),
            overviewRefreshBtn.widthAnchor.constraint(equalToConstant: 24),
            overviewRefreshBtn.heightAnchor.constraint(equalToConstant: 24),

            overviewNewSideBtn.trailingAnchor.constraint(equalTo: overviewRefreshBtn.leadingAnchor, constant: -4),
            overviewNewSideBtn.centerYAnchor.constraint(equalTo: tabSegmented.centerYAnchor),
            overviewNewSideBtn.widthAnchor.constraint(equalToConstant: 24),
            overviewNewSideBtn.heightAnchor.constraint(equalToConstant: 24),

            overviewDivider.topAnchor.constraint(equalTo: overviewContainer.topAnchor, constant: MacTheme.headerBarHeight),
            overviewDivider.leadingAnchor.constraint(equalTo: overviewContainer.leadingAnchor),
            overviewDivider.trailingAnchor.constraint(equalTo: overviewContainer.trailingAnchor),

            listScrollView.topAnchor.constraint(equalTo: overviewDivider.bottomAnchor),
            listScrollView.leadingAnchor.constraint(equalTo: overviewContainer.leadingAnchor),
            listScrollView.trailingAnchor.constraint(equalTo: overviewContainer.trailingAnchor),
            listScrollView.bottomAnchor.constraint(equalTo: overviewContainer.bottomAnchor),

            overviewStatusLabel.centerXAnchor.constraint(equalTo: listScrollView.centerXAnchor),
            overviewStatusLabel.centerYAnchor.constraint(equalTo: listScrollView.centerYAnchor),
            overviewStatusLabel.leadingAnchor.constraint(equalTo: overviewContainer.leadingAnchor, constant: 24),
            overviewStatusLabel.trailingAnchor.constraint(equalTo: overviewContainer.trailingAnchor, constant: -24)
        ])
    }

    // MARK: - Setup Transcript Drill-down (Side Chat + Sub-agent)

    private func setupTranscriptUI() {
        transcriptContainer.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(transcriptContainer)

        trBackBtn.bezelStyle = .inline
        trBackBtn.isBordered = false
        trBackBtn.title = " 返回"
        trBackBtn.image = NSImage(systemSymbolName: "chevron.left", accessibilityDescription: "返回")
        trBackBtn.imagePosition = .imageLeading
        trBackBtn.font = .systemFont(ofSize: 12.5, weight: .medium)
        trBackBtn.contentTintColor = MacTheme.accent
        trBackBtn.target = self
        trBackBtn.action = #selector(didBackToList)

        trRefreshBtn.bezelStyle = .inline
        trRefreshBtn.isBordered = false
        trRefreshBtn.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: "刷新对话")
        trRefreshBtn.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 12.5, weight: .medium)
        trRefreshBtn.contentTintColor = MacTheme.textSecondary
        trRefreshBtn.target = self
        trRefreshBtn.action = #selector(didRefreshTranscript)

        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("trCol"))
        col.resizingMask = .autoresizingMask
        trTableView.addTableColumn(col)
        trTableView.headerView = nil
        trTableView.usesAutomaticRowHeights = false
        trTableView.intercellSpacing = .zero
        trTableView.backgroundColor = .clear
        trTableView.selectionHighlightStyle = .none
        trTableView.style = .plain
        trTableView.dataSource = trAdapter
        trTableView.delegate = trAdapter

        trAdapter.scrollView = trScrollView
        trAdapter.onRequestPopover = { [weak self] cell, steps in
            self?.presentAgyWorkPopover(from: cell, steps: steps)
        }

        trScrollView.drawsBackground = false
        trScrollView.hasVerticalScroller = true
        trScrollView.autohidesScrollers = true
        trScrollView.contentInsets = NSEdgeInsets(top: 8, left: 0, bottom: 10, right: 0)
        trScrollView.automaticallyAdjustsContentInsets = false
        trScrollView.documentView = trTableView

        // Sidecar Notice Banner
        sidecarNoticeBar.backgroundFillColor = MacTheme.glassAmberTint
        sidecarNoticeBar.cornerRadiusValue = 10

        sidecarRetryBtn.bezelStyle = .inline
        sidecarRetryBtn.title = "重新检测"
        sidecarRetryBtn.font = .systemFont(ofSize: 11, weight: .semibold)
        sidecarRetryBtn.target = self
        sidecarRetryBtn.action = #selector(didRefreshTranscript)

        [sidecarNoticeLabel, sidecarRetryBtn].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            sidecarNoticeBar.addSubview($0)
        }
        NSLayoutConstraint.activate([
            sidecarNoticeLabel.leadingAnchor.constraint(equalTo: sidecarNoticeBar.leadingAnchor, constant: 10),
            sidecarNoticeLabel.centerYAnchor.constraint(equalTo: sidecarNoticeBar.centerYAnchor),
            sidecarNoticeLabel.trailingAnchor.constraint(lessThanOrEqualTo: sidecarRetryBtn.leadingAnchor, constant: -6),
            sidecarRetryBtn.trailingAnchor.constraint(equalTo: sidecarNoticeBar.trailingAnchor, constant: -10),
            sidecarRetryBtn.centerYAnchor.constraint(equalTo: sidecarNoticeBar.centerYAnchor)
        ])

        // Unified `MacComposerBarView` for Side Chat replies!
        sideChatComposer.useCenteredColumn = false
        sideChatComposer.setPlusButtonVisible(false)
        sideChatComposer.setPlaceholder("回复 Side Chat…")
        sideChatComposer.setModelPresentation(
            title: "Side Chat",
            modelId: nil,
            agent: "agy-app",
            models: [],
            selectedEffort: nil,
            onSelectModel: { _ in },
            onSelectEffort: { _ in }
        )
        sideChatComposer.onSend = { [weak self] text in
            self?.didSendSideChatReply(text: text)
        }
        sideChatComposer.onHeightDidChange = { [weak self] h, animated in
            guard let self, !self.sideChatComposer.isHidden else { return }
            if animated {
                NSAnimationContext.runAnimationGroup({ ctx in
                    ctx.duration = 0.22
                    ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                    self.sideComposerHeight.animator().constant = h
                }, completionHandler: { [weak self] in
                    self?.sideChatComposer.needsLayout = true
                    self?.view.layoutSubtreeIfNeeded()
                })
            } else {
                self.sideComposerHeight.constant = h
                self.sideChatComposer.needsLayout = true
            }
        }

        [trBackBtn, trTitleLabel, trRefreshBtn, trHeaderDivider, trScrollView, sidecarNoticeBar, sideChatComposer].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            transcriptContainer.addSubview($0)
        }
        sidecarNoticeHeight = sidecarNoticeBar.heightAnchor.constraint(equalToConstant: 0)
        sideComposerHeight = sideChatComposer.heightAnchor.constraint(equalToConstant: sideChatComposer.desiredTotalHeight)

        NSLayoutConstraint.activate([
            transcriptContainer.topAnchor.constraint(equalTo: view.topAnchor),
            transcriptContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            transcriptContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            transcriptContainer.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            trBackBtn.leadingAnchor.constraint(equalTo: transcriptContainer.leadingAnchor, constant: 12),
            trBackBtn.centerYAnchor.constraint(equalTo: transcriptContainer.topAnchor, constant: MacTheme.headerBarHeight * 0.5),

            trTitleLabel.leadingAnchor.constraint(equalTo: trBackBtn.trailingAnchor, constant: 8),
            trTitleLabel.centerYAnchor.constraint(equalTo: trBackBtn.centerYAnchor),
            trTitleLabel.trailingAnchor.constraint(lessThanOrEqualTo: trRefreshBtn.leadingAnchor, constant: -8),

            trRefreshBtn.trailingAnchor.constraint(equalTo: transcriptContainer.trailingAnchor, constant: -12),
            trRefreshBtn.centerYAnchor.constraint(equalTo: trBackBtn.centerYAnchor),
            trRefreshBtn.widthAnchor.constraint(equalToConstant: 24),
            trRefreshBtn.heightAnchor.constraint(equalToConstant: 24),

            trHeaderDivider.topAnchor.constraint(equalTo: transcriptContainer.topAnchor, constant: MacTheme.headerBarHeight),
            trHeaderDivider.leadingAnchor.constraint(equalTo: transcriptContainer.leadingAnchor),
            trHeaderDivider.trailingAnchor.constraint(equalTo: transcriptContainer.trailingAnchor),

            trScrollView.topAnchor.constraint(equalTo: trHeaderDivider.bottomAnchor),
            trScrollView.leadingAnchor.constraint(equalTo: transcriptContainer.leadingAnchor),
            trScrollView.trailingAnchor.constraint(equalTo: transcriptContainer.trailingAnchor),
            trScrollView.bottomAnchor.constraint(equalTo: sidecarNoticeBar.topAnchor, constant: -2),

            sidecarNoticeBar.leadingAnchor.constraint(equalTo: transcriptContainer.leadingAnchor, constant: 12),
            sidecarNoticeBar.trailingAnchor.constraint(equalTo: transcriptContainer.trailingAnchor, constant: -12),
            sidecarNoticeBar.bottomAnchor.constraint(equalTo: sideChatComposer.topAnchor),
            sidecarNoticeHeight,

            sideChatComposer.leadingAnchor.constraint(equalTo: transcriptContainer.leadingAnchor),
            sideChatComposer.trailingAnchor.constraint(equalTo: transcriptContainer.trailingAnchor),
            sideChatComposer.bottomAnchor.constraint(equalTo: transcriptContainer.bottomAnchor),
            sideComposerHeight
        ])
    }

    // MARK: - Setup Artifact Drill-down

    private func setupArtifactUI() {
        artifactContainer.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(artifactContainer)

        artBackBtn.bezelStyle = .inline
        artBackBtn.isBordered = false
        artBackBtn.title = " 返回"
        artBackBtn.image = NSImage(systemSymbolName: "chevron.left", accessibilityDescription: "返回")
        artBackBtn.imagePosition = .imageLeading
        artBackBtn.font = .systemFont(ofSize: 12.5, weight: .medium)
        artBackBtn.contentTintColor = MacTheme.accent
        artBackBtn.setContentCompressionResistancePriority(.required, for: .horizontal)
        artBackBtn.target = self
        artBackBtn.action = #selector(didBackFromArtifact)

        artTitleLabel.lineBreakMode = .byTruncatingMiddle
        artTitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        artModeBtn.bezelStyle = .recessed
        artModeBtn.controlSize = .small
        artModeBtn.title = "源码"
        artModeBtn.font = .systemFont(ofSize: 11, weight: .medium)
        artModeBtn.setContentCompressionResistancePriority(.required, for: .horizontal)
        artModeBtn.target = self
        artModeBtn.action = #selector(didToggleArtifactMode)

        artCopyBtn.bezelStyle = .inline
        artCopyBtn.isBordered = false
        artCopyBtn.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: "复制")
        artCopyBtn.contentTintColor = MacTheme.textSecondary
        artCopyBtn.toolTip = "复制文档或图片"
        artCopyBtn.target = self
        artCopyBtn.action = #selector(didCopyArtifact)

        artFinderBtn.bezelStyle = .inline
        artFinderBtn.isBordered = false
        artFinderBtn.image = NSImage(systemSymbolName: "folder", accessibilityDescription: "在 Finder 中显示")
        artFinderBtn.contentTintColor = MacTheme.textSecondary
        artFinderBtn.toolTip = "在 Finder 中显示本机文件"
        artFinderBtn.target = self
        artFinderBtn.action = #selector(didRevealArtifactInFinder)

        artCloseBtn.bezelStyle = .inline
        artCloseBtn.isBordered = false
        artCloseBtn.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "收起右侧面板")
        artCloseBtn.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 11.5, weight: .semibold)
        artCloseBtn.contentTintColor = MacTheme.textTertiary
        artCloseBtn.toolTip = "收起右侧面板"
        artCloseBtn.target = self
        artCloseBtn.action = #selector(didClickClosePanel)

        artRawTextView.drawsBackground = false
        artRawTextView.isEditable = false
        artRawTextView.isSelectable = true
        artRawTextView.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        artRawTextView.textColor = MacTheme.textPrimary
        artRawTextView.textContainerInset = NSSize(width: 14, height: 12)
        artRawTextView.autoresizingMask = [.width]
        artRawScroll.drawsBackground = false
        artRawScroll.hasVerticalScroller = true
        artRawScroll.autohidesScrollers = true
        artRawScroll.documentView = artRawTextView

        artFileIconView.imageScaling = .scaleProportionallyUpOrDown

        [artBackBtn, artFileIconView, artTitleLabel, artModeBtn, artCopyBtn, artFinderBtn, artCloseBtn, artHeaderDivider, artWebView, artRawScroll].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            artifactContainer.addSubview($0)
        }

        artCopyTrailingToFinder = artCopyBtn.trailingAnchor.constraint(equalTo: artFinderBtn.leadingAnchor, constant: -4)
        artCopyTrailingToClose = artCopyBtn.trailingAnchor.constraint(equalTo: artCloseBtn.leadingAnchor, constant: -4)
        artCopyTrailingToClose.isActive = false

        NSLayoutConstraint.activate([
            artifactContainer.topAnchor.constraint(equalTo: view.topAnchor),
            artifactContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            artifactContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            artifactContainer.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            artBackBtn.leadingAnchor.constraint(equalTo: artifactContainer.leadingAnchor, constant: 12),
            artBackBtn.centerYAnchor.constraint(equalTo: artifactContainer.topAnchor, constant: MacTheme.headerBarHeight * 0.5),

            artFileIconView.leadingAnchor.constraint(equalTo: artBackBtn.trailingAnchor, constant: 8),
            artFileIconView.centerYAnchor.constraint(equalTo: artBackBtn.centerYAnchor),
            artFileIconView.widthAnchor.constraint(equalToConstant: 16),
            artFileIconView.heightAnchor.constraint(equalToConstant: 16),

            artTitleLabel.leadingAnchor.constraint(equalTo: artFileIconView.trailingAnchor, constant: 5),
            artTitleLabel.centerYAnchor.constraint(equalTo: artBackBtn.centerYAnchor),
            artTitleLabel.trailingAnchor.constraint(lessThanOrEqualTo: artModeBtn.leadingAnchor, constant: -6),

            artCloseBtn.trailingAnchor.constraint(equalTo: artifactContainer.trailingAnchor, constant: -10),
            artCloseBtn.centerYAnchor.constraint(equalTo: artBackBtn.centerYAnchor),
            artCloseBtn.widthAnchor.constraint(equalToConstant: 22),
            artCloseBtn.heightAnchor.constraint(equalToConstant: 22),

            artFinderBtn.trailingAnchor.constraint(equalTo: artCloseBtn.leadingAnchor, constant: -4),
            artFinderBtn.centerYAnchor.constraint(equalTo: artBackBtn.centerYAnchor),
            artFinderBtn.widthAnchor.constraint(equalToConstant: 22),
            artFinderBtn.heightAnchor.constraint(equalToConstant: 22),

            artCopyTrailingToFinder,
            artCopyBtn.centerYAnchor.constraint(equalTo: artBackBtn.centerYAnchor),
            artCopyBtn.widthAnchor.constraint(equalToConstant: 22),
            artCopyBtn.heightAnchor.constraint(equalToConstant: 22),

            artModeBtn.trailingAnchor.constraint(equalTo: artCopyBtn.leadingAnchor, constant: -6),
            artModeBtn.centerYAnchor.constraint(equalTo: artBackBtn.centerYAnchor),

            artHeaderDivider.topAnchor.constraint(equalTo: artifactContainer.topAnchor, constant: MacTheme.headerBarHeight),
            artHeaderDivider.leadingAnchor.constraint(equalTo: artifactContainer.leadingAnchor),
            artHeaderDivider.trailingAnchor.constraint(equalTo: artifactContainer.trailingAnchor),

            artWebView.topAnchor.constraint(equalTo: artHeaderDivider.bottomAnchor),
            artWebView.leadingAnchor.constraint(equalTo: artifactContainer.leadingAnchor),
            artWebView.trailingAnchor.constraint(equalTo: artifactContainer.trailingAnchor),
            artWebView.bottomAnchor.constraint(equalTo: artifactContainer.bottomAnchor),

            artRawScroll.topAnchor.constraint(equalTo: artHeaderDivider.bottomAnchor),
            artRawScroll.leadingAnchor.constraint(equalTo: artifactContainer.leadingAnchor),
            artRawScroll.trailingAnchor.constraint(equalTo: artifactContainer.trailingAnchor),
            artRawScroll.bottomAnchor.constraint(equalTo: artifactContainer.bottomAnchor)
        ])
    }

    // MARK: - Session Binding & Overview Loading

    private var isCurrentSessionAgy: Bool {
        let lower = (currentSession?.agent ?? "").lowercased()
        return lower.contains("agy") || lower.contains("antigravity")
    }

    func bindSession(_ session: PierSession?) {
        let sameId = (currentSession?.id != nil && currentSession?.id == session?.id)
        currentSession = session
        if sameId {
            return
        }
        replyPollTask?.cancel()
        overview = nil
        currentTranscript = nil
        loadedArtifact = nil
        currentFileFragment = nil
        fileBackStack.removeAll()
        showRoute(.none)

        guard let session, isCurrentSessionAgy else {
            onCountsUpdated?(nil)
            updateOverviewUI(errorText: "点击会话中的文件链接即可在此预览文档或图片")
            return
        }
        loadOverview(sessionId: session.id, autoSwitchEmptyTab: true)
    }

    private func loadOverview(sessionId: String, autoSwitchEmptyTab: Bool) {
        overviewStatusLabel.stringValue = "正在加载 Agy 面板…"
        overviewStatusLabel.isHidden = false

        Task {
            do {
                let ov = try await PierAPIClient.shared.agyPanelOverview(sessionId: sessionId)
                await MainActor.run { [weak self] in
                    guard let self, self.currentSession?.id == sessionId else { return }
                    self.overview = ov
                    self.onCountsUpdated?(ov.counts)
                    self.tabSegmented.setLabel("Side (\(ov.counts.sideQuestions))", forSegment: 0)
                    self.tabSegmented.setLabel("Sub (\(ov.counts.subagents))", forSegment: 1)
                    self.tabSegmented.setLabel("文档 (\(ov.counts.artifacts))", forSegment: 2)

                    if autoSwitchEmptyTab {
                        if ov.counts.sideQuestions > 0 {
                            self.selectedTab = 0
                        } else if ov.counts.subagents > 0 {
                            self.selectedTab = 1
                        } else if ov.counts.artifacts > 0 {
                            self.selectedTab = 2
                        }
                        self.tabSegmented.selectedSegment = self.selectedTab
                    }
                    self.updateOverviewUI(errorText: nil)
                }
            } catch {
                await MainActor.run { [weak self] in
                    guard let self, self.currentSession?.id == sessionId else { return }
                    self.updateOverviewUI(errorText: "加载失败：\(error.localizedDescription)")
                }
            }
        }
    }

    private func updateOverviewUI(errorText: String?) {
        if let err = errorText {
            listDelegate.items = []
            listTableView.reloadData()
            overviewStatusLabel.stringValue = err
            overviewStatusLabel.isHidden = false
            return
        }
        guard let ov = overview else { return }
        if !ov.supported {
            listDelegate.items = []
            listTableView.reloadData()
            overviewStatusLabel.stringValue = "当前会话不是 Antigravity 会话"
            overviewStatusLabel.isHidden = false
            return
        }

        switch selectedTab {
        case 0:
            listDelegate.items = ov.sideQuestions.map { sq in
                OverviewRowModel(
                    symbol: "text.bubble",
                    tint: MacTheme.geminiBlue,
                    title: sq.title,
                    subtitle: sq.hasTranscript ? "Side Chat · \(PierDateFormatter.relativeString(from: sq.updatedAt))" : "暂无消息"
                )
            }
        case 1:
            listDelegate.items = ov.subagents.map { sa in
                let prefix = sa.nestingDepth > 1 ? "L\(sa.nestingDepth) · " : ""
                return OverviewRowModel(
                    symbol: sa.running ? "bolt.horizontal.circle.fill" : "person.2",
                    tint: sa.running ? MacTheme.codexGreen : MacTheme.accent,
                    title: sa.title,
                    subtitle: "\(prefix)\(sa.role) · \(sa.shortStatus) · \(PierDateFormatter.relativeString(from: sa.updatedAt))"
                )
            }
        default:
            listDelegate.items = ov.artifacts.map { art in
                let sym = (art.kind == "image") ? "photo" : ((art.kind == "markdown") ? "doc.richtext" : "doc.text")
                let sub = art.summary?.isEmpty == false ? "\(art.categoryLabel) · \(art.summary!)" : "\(art.categoryLabel) · \(art.formattedSize)"
                return OverviewRowModel(
                    symbol: sym,
                    tint: art.userFacing ? MacTheme.accent : MacTheme.textSecondary,
                    customImage: PierFileIcon.image(forFileName: art.name, size: 18),
                    title: art.name,
                    subtitle: sub
                )
            }
        }

        listTableView.reloadData()
        overviewNewSideBtn.isHidden = !(overview?.supported == true && selectedTab == 0)
        if listDelegate.items.isEmpty {
            overviewStatusLabel.stringValue = selectedTab == 0 ? "当前会话暂无 Side Chat（可划词右键或点右上角 ＋ 开启）" : (selectedTab == 1 ? "当前会话暂无 Sub-agents" : "当前会话暂无相关文档")
            overviewStatusLabel.isHidden = false
        } else {
            overviewStatusLabel.isHidden = true
        }
    }

    @objc private func didTapNewSideChat() {
        onRequestNewSideChatSheet?()
    }

    func openConversationTarget(conversationId: String) {
        let target = conversationId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty, let sid = currentSession?.id else { return }

        if let ov = overview {
            if let sa = ov.subagents.first(where: { $0.id.caseInsensitiveCompare(target) == .orderedSame }) {
                selectedTab = 1
                tabSegmented.selectedSegment = 1
                updateOverviewUI(errorText: nil)
                optimisticReplyText = nil
                trAdapter.resetExpansionState()
                showRoute(.transcript(targetId: sa.id, targetKind: "subagent", title: sa.title))
                fetchTranscript(scrollToBottom: true)
                return
            }
            if let sq = ov.sideQuestions.first(where: { $0.id.caseInsensitiveCompare(target) == .orderedSame }) {
                selectedTab = 0
                tabSegmented.selectedSegment = 0
                updateOverviewUI(errorText: nil)
                optimisticReplyText = nil
                trAdapter.resetExpansionState()
                showRoute(.transcript(targetId: sq.id, targetKind: "side_question", title: sq.title))
                fetchTranscript(scrollToBottom: true)
                return
            }
        }

        // Refresh overview in case this sub-agent was just spawned, then open directly
        Task {
            let ov = try? await PierAPIClient.shared.agyPanelOverview(sessionId: sid)
            await MainActor.run { [weak self] in
                guard let self, self.currentSession?.id == sid else { return }
                if let ov {
                    self.overview = ov
                    self.onCountsUpdated?(ov.counts)
                    self.tabSegmented.setLabel("Side (\(ov.counts.sideQuestions))", forSegment: 0)
                    self.tabSegmented.setLabel("Sub (\(ov.counts.subagents))", forSegment: 1)
                    self.tabSegmented.setLabel("文档 (\(ov.counts.artifacts))", forSegment: 2)
                }
                if let sa = ov?.subagents.first(where: { $0.id.caseInsensitiveCompare(target) == .orderedSame }) {
                    self.selectedTab = 1
                    self.tabSegmented.selectedSegment = 1
                    self.updateOverviewUI(errorText: nil)
                    self.optimisticReplyText = nil
                    self.trAdapter.resetExpansionState()
                    self.showRoute(.transcript(targetId: sa.id, targetKind: "subagent", title: sa.title))
                    self.fetchTranscript(scrollToBottom: true)
                } else if let sq = ov?.sideQuestions.first(where: { $0.id.caseInsensitiveCompare(target) == .orderedSame }) {
                    self.selectedTab = 0
                    self.tabSegmented.selectedSegment = 0
                    self.updateOverviewUI(errorText: nil)
                    self.optimisticReplyText = nil
                    self.trAdapter.resetExpansionState()
                    self.showRoute(.transcript(targetId: sq.id, targetKind: "side_question", title: sq.title))
                    self.fetchTranscript(scrollToBottom: true)
                } else {
                    self.selectedTab = 1
                    self.tabSegmented.selectedSegment = 1
                    self.updateOverviewUI(errorText: nil)
                    self.optimisticReplyText = nil
                    self.trAdapter.resetExpansionState()
                    self.showRoute(.transcript(targetId: target, targetKind: "subagent", title: "Sub-agent (\(target.prefix(8)))"))
                    self.fetchTranscript(scrollToBottom: true)
                }
            }
        }
    }

    func createAndOpenSideChat(quotedText: String?, question: String) {
        guard let sid = currentSession?.id else { return }
        selectedTab = 0
        tabSegmented.selectedSegment = 0
        overviewStatusLabel.stringValue = "正在开启 Side Chat…"
        overviewStatusLabel.isHidden = false
        showRoute(.none)

        Task {
            do {
                let res = try await PierAPIClient.shared.createAgySideChat(
                    sessionId: sid,
                    quotedText: quotedText,
                    text: question
                )
                let ov = try? await PierAPIClient.shared.agyPanelOverview(sessionId: sid)
                await MainActor.run { [weak self] in
                    guard let self, self.currentSession?.id == sid else { return }
                    if let ov {
                        self.overview = ov
                        self.onCountsUpdated?(ov.counts)
                        self.tabSegmented.setLabel("Side (\(ov.counts.sideQuestions))", forSegment: 0)
                        self.tabSegmented.setLabel("Sub (\(ov.counts.subagents))", forSegment: 1)
                        self.tabSegmented.setLabel("文档 (\(ov.counts.artifacts))", forSegment: 2)
                        self.updateOverviewUI(errorText: nil)
                    }
                    let title = res.title ?? "Side Chat"
                    self.optimisticReplyText = nil
                    self.trAdapter.resetExpansionState()
                    self.showRoute(.transcript(targetId: res.targetId, targetKind: "side_question", title: title))
                    self.fetchTranscript(scrollToBottom: true)
                    self.startReplyPolling(targetId: res.targetId, targetKind: "side_question", previousTotalEntries: 0)
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.overviewStatusLabel.stringValue = "创建 Side Chat 失败：\(error.localizedDescription)"
                    self?.overviewStatusLabel.isHidden = false
                }
            }
        }
    }

    // MARK: - Navigation & Drill-down Actions

    private func showRoute(_ next: DetailRoute) {
        route = next
        overviewContainer.isHidden = (next != .none)
        switch next {
        case .none:
            transcriptContainer.isHidden = true
            artifactContainer.isHidden = true
            replyPollTask?.cancel()
        case .transcript(_, let kind, let title):
            transcriptContainer.isHidden = false
            artifactContainer.isHidden = true
            trTitleLabel.stringValue = title
            let isSideChat = (kind == "side_question")
            let canTalk = isSideChat || (kind == "subagent")
            sideChatComposer.isHidden = !canTalk
            sideChatComposer.setPlaceholder(isSideChat ? "回复 Side Chat…" : "向 Sub-agent 发消息…")
            sideChatComposer.setModelPresentation(
                title: isSideChat ? "Side Chat" : "Sub-agent",
                modelId: nil,
                agent: "agy-app",
                models: [],
                selectedEffort: nil,
                onSelectModel: { _ in },
                onSelectEffort: { _ in }
            )
            sideComposerHeight.constant = canTalk ? sideChatComposer.desiredTotalHeight : 0
            if !canTalk {
                sidecarNoticeBar.isHidden = true
                sidecarNoticeHeight.constant = 0
            }
        case .artifact(let item):
            transcriptContainer.isHidden = true
            artifactContainer.isHidden = false
            syncArtifactBackButtonTitle()
            artFileIconView.image = PierFileIcon.image(forFileName: item.name, size: 16)
            artTitleLabel.stringValue = item.name

        case .linkedFile(let req):
            transcriptContainer.isHidden = true
            artifactContainer.isHidden = false
            syncArtifactBackButtonTitle()
            artFileIconView.image = PierFileIcon.image(forFileName: req.displayName, size: 16)
            artTitleLabel.stringValue = req.displayName
        }
    }

    private func syncArtifactBackButtonTitle() {
        if !fileBackStack.isEmpty || isCurrentSessionAgy {
            artBackBtn.title = " 返回"
            artBackBtn.image = NSImage(systemSymbolName: "chevron.left", accessibilityDescription: "返回")
        } else {
            artBackBtn.title = " 关闭"
            artBackBtn.image = NSImage(systemSymbolName: "chevron.left", accessibilityDescription: "关闭")
        }
    }

    private func handleSelectOverviewRow(_ row: Int) {
        guard let ov = overview else { return }
        switch selectedTab {
        case 0 where row < ov.sideQuestions.count:
            let sq = ov.sideQuestions[row]
            optimisticReplyText = nil
            trAdapter.resetExpansionState()
            showRoute(.transcript(targetId: sq.id, targetKind: "side_question", title: sq.title))
            fetchTranscript(scrollToBottom: true)

        case 1 where row < ov.subagents.count:
            let sa = ov.subagents[row]
            optimisticReplyText = nil
            trAdapter.resetExpansionState()
            showRoute(.transcript(targetId: sa.id, targetKind: "subagent", title: sa.title))
            fetchTranscript(scrollToBottom: true)

        case 2 where row < ov.artifacts.count:
            let art = ov.artifacts[row]
            fileBackStack.removeAll()
            currentFileFragment = nil
            showRawArtifact = false
            loadedArtifact = nil
            showRoute(.artifact(item: art))
            fetchArtifact(item: art)

        default:
            break
        }
    }

    @objc private func didChangeTab() {
        selectedTab = tabSegmented.selectedSegment
        updateOverviewUI(errorText: nil)
    }

    @objc private func didRefreshOverview() {
        guard let sid = currentSession?.id else { return }
        loadOverview(sessionId: sid, autoSwitchEmptyTab: false)
    }

    @objc private func didBackToList() {
        fileBackStack.removeAll()
        showRoute(.none)
    }

    @objc private func didClickClosePanel() {
        onRequestCollapsePanel?()
    }

    @objc private func didBackFromArtifact() {
        if let prev = fileBackStack.popLast() {
            switch prev {
            case .artifact(let item):
                showRawArtifact = false
                loadedArtifact = nil
                currentFileFragment = nil
                showRoute(.artifact(item: item))
                fetchArtifact(item: item)
            case .linkedFile(let req):
                showRawArtifact = false
                loadedArtifact = nil
                currentFileFragment = req.fragment
                showRoute(.linkedFile(req: req))
                fetchLinkedFile(req: req)
            default:
                showRoute(prev)
            }
            return
        }
        if isCurrentSessionAgy {
            selectedTab = 2
            tabSegmented.selectedSegment = 2
            updateOverviewUI(errorText: nil)
            showRoute(.none)
        } else {
            onRequestCollapsePanel?()
        }
    }

    @objc private func didRefreshTranscript() {
        fetchTranscript(scrollToBottom: false)
    }

    // MARK: - Transcript Loading & Side Chat Messaging

    private func fetchTranscript(scrollToBottom: Bool) {
        guard let sid = currentSession?.id,
              case .transcript(let targetId, let targetKind, _) = route else { return }

        Task {
            do {
                let tr = try await PierAPIClient.shared.agyPanelTranscript(
                    sessionId: sid,
                    targetId: targetId,
                    targetKind: targetKind,
                    limit: 250
                )
                await MainActor.run { [weak self] in
                    guard let self,
                          case .transcript(let curTarget, _, _) = self.route,
                          curTarget == targetId else { return }
                    self.currentTranscript = tr
                    if let opt = self.optimisticReplyText,
                       tr.entries.contains(where: { $0.kind == "user" && $0.text.trimmingCharacters(in: .whitespacesAndNewlines) == opt }) {
                        self.optimisticReplyText = nil
                    }
                    if let since = self.awaitingReplySince {
                        let hasAssistantReply = tr.entries.last?.kind == "assistant"
                            && (!(tr.entries.last?.text.isEmpty ?? true) || !(tr.entries.last?.toolCalls?.isEmpty ?? true))
                        if hasAssistantReply || (tr.running != true && self.optimisticReplyText == nil && Date().timeIntervalSince(since) > 8.0) {
                            self.awaitingReplySince = nil
                        }
                    }
                    self.trAdapter.updateRows(
                        AgyTranscriptFolder.fold(
                            tr,
                            optimisticUserText: self.optimisticReplyText,
                            isAwaitingReply: self.awaitingReplySince != nil || self.isSendingReply,
                            awaitingSince: self.awaitingReplySince
                        ),
                        in: self.trTableView
                    )
                    self.lastTranscriptWidth = Int(self.trTableView.bounds.width)

                    let canTalk = (targetKind == "side_question" || targetKind == "subagent")
                    if canTalk {
                        let canSend = tr.canSend ?? false
                        self.sideChatComposer.setControlsEnabled(canSend)
                        if canSend {
                            self.sidecarNoticeBar.isHidden = true
                            self.sidecarNoticeHeight.constant = 0
                        } else {
                            self.sidecarNoticeBar.isHidden = false
                            self.sidecarNoticeLabel.stringValue = tr.sidecarReason ?? "需在 Antigravity 启用 AI Pier Bridge Sidecar 后才可发消息"
                            self.sidecarNoticeHeight.constant = 36
                        }
                        self.sideChatComposer.setBusy(self.isSendingReply)
                    }

                    if scrollToBottom && !self.trAdapter.rows.isEmpty {
                        self.trTableView.scrollRowToVisible(self.trAdapter.rows.count - 1)
                    }
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.sidecarNoticeBar.isHidden = false
                    self?.sidecarNoticeLabel.stringValue = error.localizedDescription
                    self?.sidecarNoticeHeight.constant = 36
                }
            }
        }
    }

    private func didSendSideChatReply(text: String) {
        guard !isSendingReply,
              let sid = currentSession?.id,
              case .transcript(let targetId, let targetKind, _) = route,
              (targetKind == "side_question" || targetKind == "subagent") else { return }

        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        isSendingReply = true
        sideChatComposer.clearDraft()
        sideChatComposer.setBusy(true)
        optimisticReplyText = trimmed
        let sendStart = Date()
        awaitingReplySince = sendStart

        if let tr = currentTranscript {
            trAdapter.updateRows(
                AgyTranscriptFolder.fold(tr, optimisticUserText: trimmed, isAwaitingReply: true, awaitingSince: sendStart),
                in: trTableView
            )
            if !trAdapter.rows.isEmpty {
                trTableView.scrollRowToVisible(trAdapter.rows.count - 1)
            }
        }

        let prevTotal = currentTranscript?.totalEntries ?? 0
        Task {
            do {
                _ = try await PierAPIClient.shared.sendAgySideQuestion(
                    sessionId: sid,
                    targetId: targetId,
                    text: trimmed
                )
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.isSendingReply = false
                    self.sideChatComposer.setBusy(false)
                    self.startReplyPolling(targetId: targetId, targetKind: targetKind, previousTotalEntries: prevTotal)
                }
            } catch {
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.isSendingReply = false
                    self.sideChatComposer.setBusy(false)
                    self.optimisticReplyText = nil
                    self.awaitingReplySince = nil
                    self.sideChatComposer.setDraftText(trimmed)
                    if let tr = self.currentTranscript {
                        self.trAdapter.updateRows(AgyTranscriptFolder.fold(tr), in: self.trTableView)
                    }
                    self.sidecarNoticeBar.isHidden = false
                    self.sidecarNoticeLabel.stringValue = error.localizedDescription
                    self.sidecarNoticeHeight.constant = 38
                }
            }
        }
    }

    private func startReplyPolling(targetId: String, targetKind: String, previousTotalEntries: Int) {
        replyPollTask?.cancel()
        guard let sid = currentSession?.id else { return }
        replyPollTask = Task { [weak self] in
            for _ in 0..<22 {
                try? await Task.sleep(nanoseconds: 1_400_000_000)
                guard !Task.isCancelled, let self else { return }
                guard let tr = try? await PierAPIClient.shared.agyPanelTranscript(
                    sessionId: sid,
                    targetId: targetId,
                    targetKind: targetKind,
                    limit: 250
                ) else { continue }

                let settled = tr.totalEntries > previousTotalEntries + 1
                    && tr.entries.last?.kind == "assistant"
                    && !(tr.entries.last?.text.isEmpty ?? true)
                    && tr.running != true

                await MainActor.run { [weak self] in
                    guard let self,
                          case .transcript(let curId, _, _) = self.route,
                          curId == targetId else { return }
                    self.currentTranscript = tr
                    self.optimisticReplyText = nil
                    if settled {
                        self.awaitingReplySince = nil
                    }
                    self.trAdapter.updateRows(
                        AgyTranscriptFolder.fold(
                            tr,
                            isAwaitingReply: self.awaitingReplySince != nil,
                            awaitingSince: self.awaitingReplySince
                        ),
                        in: self.trTableView
                    )
                    if !self.trAdapter.rows.isEmpty {
                        self.trTableView.scrollRowToVisible(self.trAdapter.rows.count - 1)
                    }
                }
                if settled { return }
            }
        }
    }

    private func presentAgyWorkPopover(from anchor: NSView, steps: [MacWorkStepItem]) {
        activePopover?.close()
        let vc = MacWorkGroupPopoverController(steps: steps, pierMessagesById: [:], loadedBodies: [:], onCacheBody: nil)
        let pop = NSPopover()
        pop.behavior = .semitransient
        pop.contentSize = NSSize(width: 640, height: 420)
        pop.contentViewController = vc
        pop.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minX)
        activePopover = pop
    }

    // MARK: - Artifact & Remote Linked File Loading & Rendering

    func openLinkedFile(rawPath: String, baseDir: String? = nil, fragment: String? = nil, pushHistory: Bool = false) {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, currentSession != nil else { return }

        if pushHistory {
            switch route {
            case .artifact, .linkedFile:
                fileBackStack.append(route)
            default:
                break
            }
        } else {
            fileBackStack.removeAll()
        }

        // Extract `#L10-L20` fragment if embedded inside `rawPath`
        var resolvedFragment = fragment?.trimmingCharacters(in: .whitespacesAndNewlines)
        if (resolvedFragment == nil || resolvedFragment?.isEmpty == true),
           let hashIdx = trimmed.firstIndex(of: "#") {
            resolvedFragment = String(trimmed[trimmed.index(after: hashIdx)...])
        }

        let displayName = Self.displayNameForFileReference(trimmed)
        let req = LinkedFileRequest(path: trimmed, baseDir: baseDir, fragment: resolvedFragment, displayName: displayName)
        showRawArtifact = false
        loadedArtifact = nil
        currentFileFragment = resolvedFragment
        showRoute(.linkedFile(req: req))
        fetchLinkedFile(req: req)
    }

    private static func displayNameForFileReference(_ raw: String) -> String {
        var cleaned = raw
        if let h = cleaned.firstIndex(of: "#") { cleaned = String(cleaned[..<h]) }
        if let q = cleaned.firstIndex(of: "?") { cleaned = String(cleaned[..<q]) }
        if let u = URL(string: cleaned), u.isFileURL {
            let last = u.lastPathComponent
            if !last.isEmpty { return last }
        }
        let decoded = cleaned.removingPercentEncoding ?? cleaned
        let last = (decoded as NSString).lastPathComponent
        return last.isEmpty ? decoded : last
    }

    private func updateFinderButtonVisibility(localURL: URL?) {
        let showFinder = (localURL != nil)
        artFinderBtn.isHidden = !showFinder
        artCopyTrailingToFinder.isActive = showFinder
        artCopyTrailingToClose.isActive = !showFinder
    }

    private func prepareArtifactLoadingState(displayName: String) {
        artFileIconView.image = PierFileIcon.image(forFileName: displayName, size: 16)
        artTitleLabel.stringValue = displayName
        artModeBtn.isHidden = true
        artModeBtn.title = "源码"
        updateFinderButtonVisibility(localURL: nil)
        artWebView.isHidden = true
        artRawScroll.isHidden = false
        artRawTextView.font = MacTypography.codeFont()
        artRawTextView.string = "正在加载 \(displayName)…"
    }

    private func fetchArtifact(item: AgyArtifactItem) {
        guard let sid = currentSession?.id else { return }
        fileLoadRevision += 1
        let rev = fileLoadRevision
        prepareArtifactLoadingState(displayName: item.name)

        Task {
            do {
                let res = try await PierAPIClient.shared.agyPanelArtifact(sessionId: sid, relPath: item.relPath)
                await MainActor.run { [weak self] in
                    guard let self, self.fileLoadRevision == rev else { return }
                    self.loadedArtifact = res
                    self.renderLoadedArtifact()
                }
            } catch {
                await MainActor.run { [weak self] in
                    guard let self, self.fileLoadRevision == rev else { return }
                    self.artRawTextView.string = "加载失败：\(error.localizedDescription)"
                }
            }
        }
    }

    private func fetchLinkedFile(req: LinkedFileRequest) {
        guard let sid = currentSession?.id else { return }
        fileLoadRevision += 1
        let rev = fileLoadRevision
        prepareArtifactLoadingState(displayName: req.displayName)

        Task {
            do {
                let res = try await PierAPIClient.shared.agyPanelReadFile(
                    sessionId: sid,
                    path: req.path,
                    baseDir: req.baseDir
                )
                await MainActor.run { [weak self] in
                    guard let self, self.fileLoadRevision == rev else { return }
                    self.loadedArtifact = res
                    self.artFileIconView.image = PierFileIcon.image(forFileName: res.name, size: 16)
                    self.artTitleLabel.stringValue = res.name
                    self.renderLoadedArtifact()
                }
            } catch {
                await MainActor.run { [weak self] in
                    guard let self, self.fileLoadRevision == rev else { return }
                    self.artRawTextView.string = "加载失败：\(error.localizedDescription)"
                }
            }
        }
    }

    private var isEffectiveDarkAppearance: Bool {
        let match = view.effectiveAppearance.bestMatch(from: [.darkAqua, .vibrantDark, .aqua, .vibrantLight])
        return match == .darkAqua || match == .vibrantDark
    }

    private func renderLoadedArtifact() {
        guard let art = loadedArtifact else { return }

        let canToggleRaw = (art.kind == "markdown" || art.kind == "svg")
        artModeBtn.isHidden = !canToggleRaw
        artModeBtn.title = showRawArtifact ? "渲染" : "源码"
        updateFinderButtonVisibility(localURL: resolvedLocalFinderURL(for: art))

        if !showRawArtifact {
            if art.kind == "svg" || (art.kind == "image" && art.encoding == "base64") {
                artRawScroll.isHidden = true
                artWebView.isHidden = false
                let html = PierDocumentHTMLBuilder.buildMediaViewerHTML(art: art, isDark: isEffectiveDarkAppearance)
                artWebView.loadHTMLString(html, baseURL: URL(string: "about:blank"))
                return
            }

            if art.kind == "pdf", art.encoding == "base64", let data = Data(base64Encoded: art.content) {
                artRawScroll.isHidden = true
                artWebView.isHidden = false
                artWebView.load(data, mimeType: "application/pdf", characterEncodingName: "utf-8", baseURL: URL(string: "about:blank")!)
                return
            }

            if art.kind == "markdown" {
                artRawScroll.isHidden = true
                artWebView.isHidden = false
                let html = PierDocumentHTMLBuilder.buildMarkdownHTML(
                    art: art,
                    isDark: isEffectiveDarkAppearance,
                    customFontFamily: MacTypography.customFontFamily,
                    baseFontSize: MacTypography.artifactFontSize
                )
                artWebView.loadHTMLString(html, baseURL: URL(string: "about:blank"))
                return
            }
        }

        if art.encoding == "utf8", !art.content.isEmpty {
            artRawScroll.isHidden = true
            artWebView.isHidden = false
            let html = PierDocumentHTMLBuilder.buildCodeViewerHTML(
                art: art,
                lineRange: AgyArtifactContentResponse.parseLineFragment(currentFileFragment),
                isDark: isEffectiveDarkAppearance,
                customFontFamily: MacTypography.customFontFamily,
                codeFontSize: MacTypography.codeFontSize
            )
            artWebView.loadHTMLString(html, baseURL: URL(string: "about:blank"))
            return
        }

        artWebView.isHidden = true
        artRawScroll.isHidden = false
        artRawTextView.font = MacTypography.codeFont()
        artRawTextView.string = "不支持文本预览的二进制文件（\(art.mimeType)，\(art.sizeBytes) B）"
        scrollRawTextToLineFragmentIfNeeded()
    }

    private func scrollRawTextToLineFragmentIfNeeded() {
        guard let lineRange = AgyArtifactContentResponse.parseLineFragment(currentFileFragment) else {
            artRawTextView.scrollToBeginningOfDocument(nil)
            return
        }
        let ns = artRawTextView.string as NSString
        guard ns.length > 0 else { return }

        var curLine = 1
        var idx = 0
        var startUTF16: Int?
        var endUTF16: Int = ns.length

        while idx < ns.length {
            let lineBounds = ns.lineRange(for: NSRange(location: idx, length: 0))
            if curLine == lineRange.start {
                startUTF16 = lineBounds.location
            }
            if curLine == lineRange.end {
                endUTF16 = lineBounds.location + lineBounds.length
                break
            }
            idx = lineBounds.location + lineBounds.length
            curLine += 1
        }

        if let s = startUTF16 {
            let sel = NSRange(location: s, length: max(0, min(ns.length - s, endUTF16 - s)))
            artRawTextView.setSelectedRange(sel)
            artRawTextView.scrollRangeToVisible(sel)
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
                openLinkedFile(rawPath: pathVal, baseDir: loadedArtifact?.dirPath, fragment: url.fragment, pushHistory: true)
            }
            decisionHandler(.cancel)
            return
        }
        if url.isFileURL || scheme == "file" {
            openLinkedFile(rawPath: url.absoluteString, baseDir: loadedArtifact?.dirPath, fragment: url.fragment, pushHistory: true)
            decisionHandler(.cancel)
            return
        }
        if scheme == "conversation" {
            let rawTarget = (url.host ?? "") + url.path
            let convId = rawTarget.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
            if !convId.isEmpty {
                NotificationCenter.default.post(
                    name: .pierOpenConversationLinkRequested,
                    object: nil,
                    userInfo: ["conversationId": convId]
                )
            }
            decisionHandler(.cancel)
            return
        }
        if scheme == "http" || scheme == "https" {
            NSWorkspace.shared.open(url)
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.cancel)
    }

    @objc private func didToggleArtifactMode() {
        showRawArtifact.toggle()
        artModeBtn.title = showRawArtifact ? "渲染" : "源码"
        renderLoadedArtifact()
    }

    @objc private func didCopyArtifact() {
        guard let art = loadedArtifact, !art.content.isEmpty else { return }
        NSPasteboard.general.clearContents()
        if art.kind == "image", art.encoding == "base64",
           let data = Data(base64Encoded: art.content),
           let img = NSImage(data: data) {
            NSPasteboard.general.writeObjects([img])
        } else {
            NSPasteboard.general.setString(art.content, forType: .string)
        }
        artCopyBtn.image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: nil)
        artCopyBtn.contentTintColor = MacTheme.codexGreen
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            self?.artCopyBtn.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil)
            self?.artCopyBtn.contentTintColor = MacTheme.textSecondary
        }
    }

    private func resolvedLocalFinderURL(for art: AgyArtifactContentResponse) -> URL? {
        let host = URL(string: NodeStore.shared.activeNode.normalizedOrigin)?.host?.lowercased() ?? ""
        guard host == "127.0.0.1" || host == "localhost" else { return nil }
        if let resolved = art.resolvedPath, !resolved.isEmpty,
           FileManager.default.fileExists(atPath: resolved) {
            return URL(fileURLWithPath: resolved)
        }
        guard let nativeId = overview?.nativeId ?? currentSession?.nativeId, !nativeId.isEmpty else { return nil }
        let home = FileManager.default.homeDirectoryForCurrentUser
        let url = home
            .appendingPathComponent(".gemini/antigravity/brain")
            .appendingPathComponent(nativeId)
            .appendingPathComponent(art.relPath)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    @objc private func didRevealArtifactInFinder() {
        guard let art = loadedArtifact,
              let url = resolvedLocalFinderURL(for: art) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}

// MARK: - Overview List NSTableView Adapter

private struct OverviewRowModel {
    let symbol: String
    let tint: NSColor
    var customImage: NSImage? = nil
    let title: String
    let subtitle: String
}

private final class OverviewListAdapter: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    var items: [OverviewRowModel] = []
    var onSelectRow: ((Int) -> Void)?

    func numberOfRows(in tableView: NSTableView) -> Int { items.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row >= 0 && row < items.count else { return nil }
        let id = NSUserInterfaceItemIdentifier("AgyOverviewCell")
        let cell = (tableView.makeView(withIdentifier: id, owner: nil) as? AgyOverviewRowCell)
            ?? { let c = AgyOverviewRowCell(); c.identifier = id; return c }()
        cell.configure(items[row], isLast: row == items.count - 1)
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard let tv = notification.object as? NSTableView else { return }
        let r = tv.selectedRow
        guard r >= 0 && r < items.count else { return }
        tv.deselectRow(r)
        onSelectRow?(r)
    }
}

private final class AgyOverviewRowCell: NSTableCellView {
    private let hoverBg = MacThemedView()
    private let icon = NSImageView()
    private let titleLbl = NSTextField.makeLabel("", font: .systemFont(ofSize: 13.0, weight: .semibold))
    private let subLbl = NSTextField.makeLabel("", font: .systemFont(ofSize: 11.5), color: MacTheme.textSecondary)
    private let chev = NSImageView()
    private let sep = MacThemedView()
    private var hoverArea: NSTrackingArea?

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        hoverBg.cornerRadiusValue = 10
        chev.image = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: nil)
        chev.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
        chev.contentTintColor = MacTheme.textTertiary
        sep.backgroundFillColor = MacTheme.hairlineSeparator
        [hoverBg, icon, titleLbl, subLbl, chev, sep].forEach { addSubview($0) }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let old = hoverArea { removeTrackingArea(old) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow], owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        hoverBg.backgroundFillColor = MacTheme.chipFill
    }

    override func mouseExited(with event: NSEvent) {
        hoverBg.backgroundFillColor = .clear
    }

    func configure(_ item: OverviewRowModel, isLast: Bool) {
        if let custom = item.customImage {
            icon.image = custom
            icon.symbolConfiguration = nil
            icon.contentTintColor = nil
        } else {
            icon.image = NSImage(systemSymbolName: item.symbol, accessibilityDescription: nil)
            icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .medium)
            icon.contentTintColor = item.tint
        }
        titleLbl.stringValue = item.title
        subLbl.stringValue = item.subtitle
        sep.isHidden = isLast
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let w = max(180, bounds.width)
        hoverBg.frame = NSRect(x: 6, y: 2, width: w - 12, height: bounds.height - 4)
        icon.frame = NSRect(x: 14, y: 18, width: 18, height: 18)
        chev.frame = NSRect(x: w - 22, y: 22, width: 10, height: 12)
        titleLbl.frame = NSRect(x: 38, y: 9, width: max(60, w - 66), height: 18)
        subLbl.frame = NSRect(x: 38, y: 29, width: max(60, w - 66), height: 16)
        sep.frame = NSRect(x: 38, y: bounds.height - 0.5, width: max(40, w - 52), height: 0.5)
    }
}

// MARK: - Folded Transcript NSTableView Adapter (Markdown + Animated Expandable/Scrollable WorkGroup)

private final class TranscriptTableAdapter: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    private(set) var rows: [AgyFoldedTranscriptRow] = []
    private var expandedGroupIds = Set<String>()
    private var groupInSingleStepIds = Set<String>()
    weak var scrollView: NSScrollView?
    var onRequestPopover: ((NSView, [MacWorkStepItem]) -> Void)?

    func resetExpansionState() {
        expandedGroupIds.removeAll()
        groupInSingleStepIds.removeAll()
    }

    func updateRows(_ next: [AgyFoldedTranscriptRow], in tableView: NSTableView) {
        rows = next
        tableView.reloadData()
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        guard row >= 0 && row < rows.count else { return 32 }
        let w = max(220, tableView.bounds.width)
        switch rows[row] {
        case .user(let id, let text, _):
            return MacUserMessageCellView.measureSize(
                cacheId: "agy-u-\(id)",
                text: text,
                tableWidth: w,
                useCenteredColumn: false
            ).rowHeight

        case .assistant(let id, let text, _, _):
            return MacAssistantMessageCellView.measureHeight(
                cacheId: "agy-a-\(id)",
                markdown: text,
                hasStatus: false,
                tableWidth: w,
                fontSize: MacTypography.artifactFontSize,
                useCenteredColumn: false
            )

        case .workGroup(let gid, let steps, _, _):
            return MacWorkGroupCellView.measuredHeight(
                stepCount: steps.count,
                isExpanded: expandedGroupIds.contains(gid),
                isViewingSingleStep: groupInSingleStepIds.contains(gid)
            )
        }
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row >= 0 && row < rows.count else { return nil }
        switch rows[row] {
        case .user(let id, let text, let at):
            let cid = NSUserInterfaceItemIdentifier("AgyUserCell")
            let cell = (tableView.makeView(withIdentifier: cid, owner: nil) as? MacUserMessageCellView)
                ?? { let c = MacUserMessageCellView(); c.identifier = cid; return c }()
            cell.useCenteredChatColumn = false
            cell.configure(id: "agy-u-\(id)", text: text, at: at)
            return cell

        case .assistant(_, let text, _, _):
            let cid = NSUserInterfaceItemIdentifier("AgyAsstCell")
            let cell = (tableView.makeView(withIdentifier: cid, owner: nil) as? MacAssistantMessageCellView)
                ?? { let c = MacAssistantMessageCellView(); c.identifier = cid; return c }()
            cell.useCenteredChatColumn = false
            cell.configure(markdown: text, fontSize: MacTypography.artifactFontSize)
            return cell

        case .workGroup(let gid, let steps, let isRunning, let timing):
            let cid = NSUserInterfaceItemIdentifier("AgyWorkGroupCell")
            let cell = (tableView.makeView(withIdentifier: cid, owner: nil) as? MacWorkGroupCellView)
                ?? { let c = MacWorkGroupCellView(); c.identifier = cid; return c }()
            cell.useCenteredChatColumn = false
            let summary = AgyTranscriptFolder.summaryForGroup(steps: steps, isRunning: isRunning)
            let unified = steps.map { MacWorkStepItem.fromAgyFoldedStep($0) }
            let isExpanded = expandedGroupIds.contains(gid)

            cell.configure(
                header: (summary.symbol, summary.title, summary.countBadge),
                steps: unified,
                timing: timing,
                isRunning: isRunning,
                isExpanded: isExpanded
            )
            cell.onToggleExpand = { [weak self, weak tableView, weak cell] in
                guard let self, let tableView, let cell else { return }
                let nowExpanded: Bool
                if self.expandedGroupIds.contains(gid) {
                    self.expandedGroupIds.remove(gid)
                    self.groupInSingleStepIds.remove(gid)
                    nowExpanded = false
                } else {
                    self.expandedGroupIds.insert(gid)
                    nowExpanded = true
                }
                cell.setExpandedAnimated(nowExpanded)
                if let idx = self.rows.firstIndex(where: { $0.id == gid }) {
                    tableView.noteHeightOfRows(withIndexesChanged: IndexSet(integer: idx))
                    let totalRows = self.rows.count
                    let trueDocHeight = totalRows > 0 ? tableView.rect(ofRow: totalRows - 1).maxY : 0
                    if abs(tableView.frame.height - trueDocHeight) > 0.5 {
                        tableView.setFrameSize(NSSize(width: tableView.frame.width, height: trueDocHeight))
                    }
                    if let sv = self.scrollView {
                        let clip = sv.contentView
                        let insets = sv.contentInsets
                        let curY = clip.bounds.origin.y
                        let maxOriginY = max(-insets.top, trueDocHeight - clip.bounds.height + insets.bottom)
                        var targetScrollY: CGFloat?
                        if nowExpanded {
                            let rowRect = tableView.rect(ofRow: idx)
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
                            }, completionHandler: {
                                sv.reflectScrolledClipView(clip)
                            })
                        } else {
                            sv.reflectScrolledClipView(clip)
                        }
                    }
                }
            }
            cell.onDetailModeChanged = { [weak self, weak tableView] inSingle in
                guard let self, let tableView else { return }
                if inSingle { self.groupInSingleStepIds.insert(gid) }
                else { self.groupInSingleStepIds.remove(gid) }
                if let idx = self.rows.firstIndex(where: { $0.id == gid }) {
                    tableView.noteHeightOfRows(withIndexesChanged: IndexSet(integer: idx))
                }
            }
            cell.onRequestPopover = { [weak self, weak cell] stepItems, _, _ in
                guard let self, let cell else { return }
                self.onRequestPopover?(cell, stepItems)
            }
            return cell
        }
    }
}
