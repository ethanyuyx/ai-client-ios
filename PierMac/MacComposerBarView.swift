import AppKit
import QuartzCore

/// 1:1 macOS AppKit port of iOS `Pier/Features/Chat/ComposerBarView.swift`:
/// - Unified floating rounded dock card (`cornerRadius: 22`, `cardElevatedFill`, `0.5pt` hairline border)
/// - Top collapsible Steps Tray (`StepsProgressRingView` + `"done/total steps"` + animated rotating chevron + scrollable step rows)
/// - Horizontal `@Mention` & `图片` removable attachment capsules
/// - Auto-growing spacious `NSTextView` (`40pt` -> `116pt`, IME-safe `Enter` sends, `Shift+Enter` newline)
/// - Clean bottom action row: `[＋]` menu (`@引用会话` / `发送图片附件`) + `[ModelLogo] ModelName · 推理` capsule pill + `34×34` circular `imessageBlue` Send / `dangerRed` Stop orb
final class MacComposerBarView: MacThemedView {
    var onSend: ((String) -> Void)?
    var onInterrupt: (() -> Void)?
    var onTapMention: (() -> Void)?
    var onTapImage: (() -> Void)?
    var onPreviewAttachedImage: ((NSImage) -> Void)?
    var onHeightDidChange: ((CGFloat, Bool) -> Void)?

    var useCenteredColumn: Bool = true

    private let dockCard = MacThemedView()

    // 1) Collapsible Steps Tray (exact port of ComposerBarView.stepsSection)
    private let stepsHeaderBtn = NSButton()
    private let progressRing = MacStepsProgressRingView()
    private let stepsTitleLabel = NSTextField.makeLabel("", font: .systemFont(ofSize: 13, weight: .medium), color: MacTheme.textPrimary)
    private let stepsChevron = NSImageView()
    private let stepsScroll = MacNestedScrollView()
    private let stepsDoc = MacThemedView()
    private let stepsDivider = MacThemedView()
    private var currentSteps: [PierPlanStep] = []
    private var isStepsExpanded = true
    private var lastStepsRunning = false
    /// Tracks whether the user witnessed an active/incomplete plan in this composer dock;
    /// matches Antigravity App 1:1: already-completed historical plans are NOT shown in the composer dock,
    /// and a live plan that finishes `N/N` briefly flashes completion (`1.0s`) and then dismisses completely!
    private var hasShownIncompleteStepsInCurrentPlan = false
    private var autoCollapseStepsWork: DispatchWorkItem?

    // 2) Quote Bar & Attachment Thumbnails (@mentions & real rounded image thumbnails)
    private let quoteBar = MacThemedView()
    private let quoteAccentRail = MacThemedView()
    private let quoteTextLabel = NSTextField.makeLabel("", font: .systemFont(ofSize: 12.5), color: MacTheme.textSecondary, lines: 2)
    private let quoteCloseBtn = NSButton()
    private(set) var selectedQuote: String?

    private let attachmentsScroll = MacNestedScrollView()
    private let attachmentsDoc = MacThemedView()
    private(set) var selectedMentions: [PierMentionPayload] = []
    private(set) var selectedImages: [(id: String, image: NSImage, payload: PierImageAttachmentPayload)] = []

    // 3) Auto-growing input text view
    private let inputScroll = NSScrollView()
    private let textView = MacSubmitTextView()

    // 4) Bottom toolbar (`+` menu + `[ModelLogo] ModelName` capsule + circular `34×34` Send/Stop orb)
    private let plusButton = NSButton()
    private let modelCapsule = MacThemedView()
    private let modelIconView = NSImageView()
    private let modelTitleLabel = NSTextField.makeLabel("模型", font: .systemFont(ofSize: 13, weight: .medium), color: MacTheme.textPrimary)
    private let modelHitBtn = NSButton()
    private let actionOrb = MacActionOrbButton()

    private var currentTextHeight: CGFloat = 40
    private var isInterruptMode = false
    private var isBusy = false
    private var isEnabled = true

    private var availableModels: [PierModelOption] = []
    private var currentModelId: String?
    private var sessionNativeModelLabel: String?
    private var isUsingExplicitModelOverride: Bool = false
    private var currentEffort: String?
    private var currentAgent: String?
    private var onSelectModelHandler: ((PierModelOption) -> Void)?
    private var onResetToSessionModelHandler: (() -> Void)?
    private var onSelectEffortHandler: ((String) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
        registerForDraggedTypes([.png, .tiff, .fileURL])
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleTypographyChanged),
            name: .pierTypographyDidChange,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleWidthPresetChanged),
            name: .pierChatWidthDidChange,
            object: nil
        )
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        guard isEnabled, MacSubmitTextView.pasteboardContainsImage(sender.draggingPasteboard) else {
            return []
        }
        return .copy
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        guard isEnabled else { return false }
        let extracted = MacSubmitTextView.extractImages(from: sender.draggingPasteboard)
        guard !extracted.isEmpty else { return false }
        for (img, jpeg) in extracted.prefix(4) {
            addImage(img, jpegData: jpeg)
        }
        return true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func setupUI() {
        backgroundFillColor = .clear

        dockCard.backgroundFillColor = MacTheme.cardElevatedFill
        dockCard.borderStrokeColor = MacTheme.hairlineSeparator
        dockCard.borderWidthValue = 0.5
        dockCard.cornerRadiusValue = 22
        dockCard.wantsLayer = true
        dockCard.layer?.masksToBounds = true
        addSubview(dockCard)

        // 1) Steps Tray
        stepsChevron.image = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: nil)
        stepsChevron.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        stepsChevron.contentTintColor = MacTheme.textTertiary
        stepsChevron.wantsLayer = true

        stepsHeaderBtn.title = ""
        stepsHeaderBtn.isBordered = false
        stepsHeaderBtn.isTransparent = true
        stepsHeaderBtn.target = self
        stepsHeaderBtn.action = #selector(didTapStepsHeader)

        stepsScroll.drawsBackground = false
        stepsScroll.hasVerticalScroller = true
        stepsScroll.autohidesScrollers = true
        stepsScroll.allowVerticalScroll = true
        stepsScroll.wantsLayer = true
        stepsScroll.layer?.masksToBounds = true
        stepsScroll.documentView = stepsDoc

        stepsDivider.backgroundFillColor = MacTheme.hairlineSeparator

        [progressRing, stepsTitleLabel, stepsChevron, stepsHeaderBtn, stepsScroll, stepsDivider].forEach {
            $0.isHidden = true
            dockCard.addSubview($0)
        }

        // 2) Removable Quote Preview Bar + Image Thumbnail Strip
        quoteBar.backgroundFillColor = MacTheme.chipFill
        quoteBar.cornerRadiusValue = 10
        quoteBar.isHidden = true

        quoteAccentRail.backgroundFillColor = MacTheme.accent
        quoteAccentRail.cornerRadiusValue = 1.5

        quoteCloseBtn.bezelStyle = .inline
        quoteCloseBtn.isBordered = false
        quoteCloseBtn.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "取消引用")
        quoteCloseBtn.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .medium)
        quoteCloseBtn.contentTintColor = MacTheme.textTertiary
        quoteCloseBtn.target = self
        quoteCloseBtn.action = #selector(didTapClearQuote)

        [quoteAccentRail, quoteTextLabel, quoteCloseBtn].forEach { quoteBar.addSubview($0) }
        dockCard.addSubview(quoteBar)

        attachmentsScroll.drawsBackground = false
        attachmentsScroll.hasHorizontalScroller = false
        attachmentsScroll.hasVerticalScroller = false
        attachmentsScroll.documentView = attachmentsDoc
        attachmentsScroll.isHidden = true
        dockCard.addSubview(attachmentsScroll)

        // 3) Spacious Input Row
        textView.drawsBackground = false
        textView.isEditable = true
        textView.isSelectable = true
        textView.isRichText = false
        textView.allowsUndo = true
        textView.font = MacTypography.font(size: MacTypography.bodyFontSize)
        textView.textColor = MacTheme.textPrimary
        textView.placeholderString = "发消息…"
        textView.textContainerInset = NSSize(width: 12, height: 10)
        textView.onSubmit = { [weak self] in self?.didTapAction() }
        textView.onPasteImage = { [weak self] img, jpeg in
            self?.addImage(img, jpegData: jpeg)
        }
        textView.onTextChanged = { [weak self] in
            self?.recalculateInputHeight()
            self?.updateActionButtonAppearance()
        }

        inputScroll.drawsBackground = false
        inputScroll.hasVerticalScroller = true
        inputScroll.autohidesScrollers = true
        inputScroll.documentView = textView
        dockCard.addSubview(inputScroll)

        // 4) Bottom Toolbar
        plusButton.bezelStyle = .inline
        plusButton.isBordered = false
        plusButton.image = NSImage(systemSymbolName: "plus", accessibilityDescription: "添加引用或图片")
        plusButton.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 16, weight: .medium)
        plusButton.contentTintColor = MacTheme.textSecondary
        plusButton.toolTip = "引用其他会话 (@) 或发送图片附件"
        plusButton.target = self
        plusButton.action = #selector(didTapPlus)
        dockCard.addSubview(plusButton)

        modelCapsule.backgroundFillColor = MacTheme.chipFill
        modelCapsule.cornerRadiusValue = 16
        modelHitBtn.title = ""
        modelHitBtn.isBordered = false
        modelHitBtn.isTransparent = true
        modelHitBtn.target = self
        modelHitBtn.action = #selector(didTapModelPill)
        [modelIconView, modelTitleLabel, modelHitBtn].forEach { modelCapsule.addSubview($0) }
        dockCard.addSubview(modelCapsule)

        actionOrb.onClick = { [weak self] in self?.didTapAction() }
        dockCard.addSubview(actionOrb)

        updateActionButtonAppearance()
    }

    // MARK: - Public API (1:1 Parity with iOS ComposerBarView)

    func setControlsEnabled(_ enabled: Bool) {
        self.isEnabled = enabled
        textView.isEditable = enabled
        plusButton.isEnabled = enabled
        modelHitBtn.isEnabled = enabled
        updateActionButtonAppearance()
    }

    func setPlaceholder(_ text: String) {
        textView.placeholderString = text
    }

    func setInterruptMode(_ canInterrupt: Bool) {
        isInterruptMode = canInterrupt
        updateActionButtonAppearance()
    }

    func setBusy(_ busy: Bool) {
        isBusy = busy
        updateActionButtonAppearance()
    }

    func setDraftText(_ text: String) {
        textView.string = text
        recalculateInputHeight()
        updateActionButtonAppearance()
    }

    var draftText: String {
        textView.string
    }

    @objc private func handleWidthPresetChanged() {
        needsLayout = true
    }

    @objc private func handleTypographyChanged() {
        textView.font = MacTypography.font(size: MacTypography.bodyFontSize)
        quoteTextLabel.font = MacTypography.font(size: max(12.0, MacTypography.secondaryFontSize - 0.5))
        if !currentSteps.isEmpty {
            rebuildStepsRows()
        }
        recalculateInputHeight()
        needsLayout = true
    }

    @objc private func didTapClearQuote() {
        setQuote(nil)
    }

    func setQuote(_ quote: String?) {
        let cleaned = quote?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let cleaned, !cleaned.isEmpty {
            selectedQuote = cleaned
            let oneLine = cleaned
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
                .prefix(2)
                .joined(separator: " ")
            quoteTextLabel.font = MacTypography.font(size: max(12.0, MacTypography.secondaryFontSize - 0.5))
            quoteTextLabel.stringValue = oneLine
            quoteBar.isHidden = false
            window?.makeFirstResponder(textView)
        } else {
            selectedQuote = nil
            quoteTextLabel.stringValue = ""
            quoteBar.isHidden = true
        }
        updateActionButtonAppearance()
        notifyHeightChange()
    }

    func clearDraft() {
        textView.string = ""
        selectedQuote = nil
        quoteTextLabel.stringValue = ""
        quoteBar.isHidden = true
        selectedMentions.removeAll()
        selectedImages.removeAll()
        if !currentSteps.isEmpty && autoCollapseStepsWork != nil {
            dismissStepsTray(animated: false)
        }
        rebuildAttachmentChips()
        recalculateInputHeight()
        updateActionButtonAppearance()
        notifyHeightChange()
    }

    func addMention(_ mention: PierMentionPayload) {
        guard !selectedMentions.contains(where: { $0.sessionId == mention.sessionId }) else { return }
        selectedMentions.append(mention)
        rebuildAttachmentChips()
        updateActionButtonAppearance()
        notifyHeightChange()
    }

    func addImage(_ image: NSImage, jpegData: Data) {
        let payload = PierImageAttachmentPayload(mediaType: "image/jpeg", data: jpegData.base64EncodedString())
        selectedImages.append((UUID().uuidString, image, payload))
        rebuildAttachmentChips()
        updateActionButtonAppearance()
        notifyHeightChange()
    }

    var canAcceptPaste: Bool {
        guard isEnabled else { return false }
        if MacSubmitTextView.pasteboardContainsImage(.general) { return true }
        return !(NSPasteboard.general.string(forType: .string) ?? "").isEmpty
    }

    func focusAndPasteFromGeneralPasteboard() {
        guard isEnabled else { return }
        window?.makeFirstResponder(textView)
        textView.paste(nil)
    }

    private func dismissStepsTray(animated: Bool) {
        autoCollapseStepsWork?.cancel()
        autoCollapseStepsWork = nil
        hasShownIncompleteStepsInCurrentPlan = false
        guard !currentSteps.isEmpty || !stepsHeaderBtn.isHidden else { return }
        currentSteps = []
        let stepViews: [NSView] = [progressRing, stepsTitleLabel, stepsChevron, stepsHeaderBtn, stepsScroll, stepsDivider]
        if animated, window != nil {
            notifyHeightChange(animated: true)
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.22
                ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                stepViews.forEach { $0.animator().alphaValue = 0.0 }
            }, completionHandler: { [weak self] in
                guard let self, self.currentSteps.isEmpty else { return }
                stepViews.forEach {
                    $0.isHidden = true
                    $0.alphaValue = 1.0
                }
                self.needsLayout = true
            })
        } else {
            stepViews.forEach {
                $0.isHidden = true
                $0.alphaValue = 1.0
            }
            notifyHeightChange(animated: false)
        }
    }

    func setSteps(_ steps: [PierPlanStep], isRunning: Bool) {
        if steps.isEmpty {
            lastStepsRunning = isRunning
            dismissStepsTray(animated: false)
            return
        }

        let done = steps.filter { $0.normalizedStatus == "completed" }.count
        let total = steps.count
        let hasActive = steps.contains { $0.normalizedStatus == "in_progress" }
        let hasFailed = steps.contains { $0.normalizedStatus == "failed" }
        let allFinished = !hasFailed && total > 0 && steps.allSatisfy {
            let s = $0.normalizedStatus
            return s == "completed" || s == "skipped" || s == "cancelled"
        }
        let ratio = total > 0 ? CGFloat(done) / CGFloat(total) : 0

        if allFinished {
            // Antigravity App 1:1 behavior:
            // - If we were NOT actively displaying an incomplete version of this plan (e.g. opening/reloading a session whose plan is already 100% done),
            //   do NOT display the stale `N/N steps` bar in the composer dock at all!
            // - If we WERE actively displaying an incomplete plan that just finished (`3/4 -> 4/4`),
            //   briefly display the `4/4` checkmark for 1.0s, then smoothly dismiss the entire Steps tray!
            guard hasShownIncompleteStepsInCurrentPlan else {
                lastStepsRunning = isRunning
                dismissStepsTray(animated: false)
                return
            }
            if steps == currentSteps && autoCollapseStepsWork != nil {
                lastStepsRunning = isRunning
                return
            }
            currentSteps = steps
            lastStepsRunning = isRunning
            progressRing.configure(progress: 1.0, allDone: true, hasFailed: false, isActive: false)
            stepsTitleLabel.stringValue = "\(done)/\(total) steps"
            rebuildStepsRows()
            notifyHeightChange(animated: false)

            autoCollapseStepsWork?.cancel()
            let work = DispatchWorkItem { [weak self] in
                self?.dismissStepsTray(animated: true)
            }
            autoCollapseStepsWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: work)
            return
        }

        // Active / incomplete or failed plan -> show in composer dock!
        let wasHidden = currentSteps.isEmpty || stepsHeaderBtn.isHidden
        if steps == currentSteps && isRunning == lastStepsRunning && !wasHidden { return }

        autoCollapseStepsWork?.cancel()
        autoCollapseStepsWork = nil
        if wasHidden || !hasShownIncompleteStepsInCurrentPlan {
            isStepsExpanded = true
        }
        hasShownIncompleteStepsInCurrentPlan = true
        currentSteps = steps
        lastStepsRunning = isRunning

        progressRing.configure(
            progress: ratio,
            allDone: false,
            hasFailed: hasFailed,
            isActive: hasActive || isRunning
        )
        stepsTitleLabel.stringValue = "\(done)/\(total) steps"

        [progressRing, stepsTitleLabel, stepsChevron, stepsHeaderBtn, stepsDivider].forEach {
            $0.alphaValue = 1.0
            $0.isHidden = false
        }
        stepsScroll.alphaValue = 1.0
        stepsScroll.isHidden = !isStepsExpanded
        syncStepsChevron(animated: false)
        rebuildStepsRows()
        notifyHeightChange(animated: false)
    }

    private func syncStepsChevron(animated: Bool) {
        stepsChevron.image = NSImage(
            systemSymbolName: isStepsExpanded ? "chevron.down" : "chevron.right",
            accessibilityDescription: nil
        )
        stepsChevron.layer?.transform = CATransform3DIdentity
        guard animated, let layer = stepsChevron.layer else { return }
        let anim = CASpringAnimation(keyPath: "transform.rotation.z")
        anim.damping = 16
        anim.stiffness = 230
        anim.duration = 0.24
        anim.fromValue = isStepsExpanded ? (-CGFloat.pi / 2) : (CGFloat.pi / 2)
        anim.toValue = 0
        layer.add(anim, forKey: "stepsChevronSpring")
    }

    private func applyStepsExpandedState(_ expanded: Bool, animated: Bool) {
        guard isStepsExpanded != expanded else { return }
        isStepsExpanded = expanded
        syncStepsChevron(animated: animated)

        guard animated, window != nil else {
            stepsScroll.alphaValue = 1.0
            stepsScroll.isHidden = !expanded
            notifyHeightChange(animated: false)
            return
        }

        if expanded {
            rebuildStepsRows()
            stepsScroll.isHidden = false
            stepsScroll.alphaValue = 0.0
            notifyHeightChange(animated: true)
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.22
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                stepsScroll.animator().alphaValue = 1.0
            }, completionHandler: { [weak self] in
                guard let self, self.isStepsExpanded else { return }
                self.stepsScroll.alphaValue = 1.0
                self.needsLayout = true
                self.layoutSubtreeIfNeeded()
            })
        } else {
            stepsScroll.isHidden = false
            notifyHeightChange(animated: true)
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.20
                ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                stepsScroll.animator().alphaValue = 0.0
            }, completionHandler: { [weak self] in
                guard let self, !self.isStepsExpanded else { return }
                self.stepsScroll.isHidden = true
                self.stepsScroll.alphaValue = 1.0
                self.needsLayout = true
                self.layoutSubtreeIfNeeded()
            })
        }
    }

    func setModelPresentation(
        title: String,
        modelId: String?,
        sessionNativeModel: String? = nil,
        isExplicitOverride: Bool = false,
        agent: String?,
        models: [PierModelOption],
        selectedEffort: String?,
        onSelectModel: @escaping (PierModelOption) -> Void,
        onResetToSessionModel: (() -> Void)? = nil,
        onSelectEffort: @escaping (String) -> Void
    ) {
        self.availableModels = models
        self.currentModelId = modelId
        self.sessionNativeModelLabel = sessionNativeModel
        self.isUsingExplicitModelOverride = isExplicitOverride
        self.currentEffort = selectedEffort
        self.currentAgent = agent
        self.onSelectModelHandler = onSelectModel
        self.onResetToSessionModelHandler = onResetToSessionModel
        self.onSelectEffortHandler = onSelectEffort

        modelTitleLabel.stringValue = title
        let matched = models.first(where: { $0.id == modelId })
        modelIconView.image = MacBrandLogo.image(
            forModel: modelId,
            displayName: matched?.displayName,
            fallbackAgent: agent,
            size: 15
        )
        needsLayout = true
    }

    func setPlusButtonVisible(_ visible: Bool) {
        plusButton.isHidden = !visible
        needsLayout = true
    }

    func setModelPillVisible(_ visible: Bool) {
        modelCapsule.isHidden = !visible
        needsLayout = true
    }

    // MARK: - Height Computation & Animated Layout

    private var attachmentStripHeight: CGFloat {
        if !selectedImages.isEmpty {
            return 76
        }
        if !selectedMentions.isEmpty {
            return 36
        }
        return 0
    }

    var desiredTotalHeight: CGFloat {
        var h: CGFloat = 0
        if !currentSteps.isEmpty {
            h += 40 // header
            if isStepsExpanded {
                let rowsH = CGFloat(currentSteps.count) * 25 + 10
                h += min(rowsH, 146)
            }
            h += 1 // divider
        }
        if selectedQuote != nil {
            h += 40
        }
        h += attachmentStripHeight
        h += currentTextHeight
        h += 44 // bottom toolbar (34pt buttons + 10pt bottom pad)
        return h + 14 // outer top/bottom margin
    }

    private func recalculateInputHeight() {
        guard let tc = textView.textContainer, let lm = textView.layoutManager else { return }
        lm.ensureLayout(for: tc)
        let used = lm.usedRect(for: tc).height + 20
        let clamped = min(max(ceil(used), 40), 116)
        if abs(clamped - currentTextHeight) > 0.5 {
            currentTextHeight = clamped
            notifyHeightChange()
        }
    }

    private func notifyHeightChange(animated: Bool = false) {
        needsLayout = true
        onHeightDidChange?(desiredTotalHeight, animated)
    }

    private var hasDraftContent: Bool {
        !textView.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || selectedQuote != nil
            || !selectedMentions.isEmpty
            || !selectedImages.isEmpty
    }

    private func updateActionButtonAppearance() {
        if !isEnabled {
            actionOrb.configure(style: .disabled)
            return
        }
        if isInterruptMode && !hasDraftContent {
            actionOrb.configure(style: .stop(enabled: !isBusy))
        } else if !isBusy && hasDraftContent {
            actionOrb.configure(style: .sendEnabled)
        } else {
            actionOrb.configure(style: .disabled)
        }
    }

    private func rebuildStepsRows() {
        stepsDoc.subviews.forEach { $0.removeFromSuperview() }
        let docW = max(200, dockCard.bounds.width)
        var y: CGFloat = 2
        for step in currentSteps {
            let row = MacThemedView(frame: NSRect(x: 15, y: y, width: max(120, docW - 30), height: 24))
            let lbl = NSTextField.makeLabel(step.text, font: .systemFont(ofSize: 13, weight: .regular))
            if step.normalizedStatus == "in_progress" {
                let dots = MacRunningFourDotsView(frame: NSRect(x: 0, y: 5, width: 14, height: 14))
                dots.configure(isRunning: true, needsAttention: false)
                row.addSubview(dots)
                lbl.textColor = MacTheme.textPrimary
                lbl.font = .systemFont(ofSize: 13, weight: .medium)
            } else {
                let icon = NSImageView(frame: NSRect(x: 0, y: 5, width: 14, height: 14))
                icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
                switch step.normalizedStatus {
                case "completed":
                    icon.image = NSImage(systemSymbolName: "checkmark.circle", accessibilityDescription: nil)
                    icon.contentTintColor = MacTheme.textSecondary
                    lbl.textColor = MacTheme.textSecondary
                case "failed":
                    icon.image = NSImage(systemSymbolName: "exclamationmark.circle", accessibilityDescription: nil)
                    icon.contentTintColor = MacTheme.dangerRed
                    lbl.textColor = MacTheme.dangerRed
                case "skipped", "cancelled":
                    icon.image = NSImage(systemSymbolName: "minus.circle", accessibilityDescription: nil)
                    icon.contentTintColor = MacTheme.textTertiary
                    lbl.textColor = MacTheme.textTertiary
                default:
                    icon.image = NSImage(systemSymbolName: "circle", accessibilityDescription: nil)
                    icon.contentTintColor = MacTheme.textTertiary
                    lbl.textColor = MacTheme.textPrimary
                }
                row.addSubview(icon)
            }
            lbl.frame = NSRect(x: 23, y: 3, width: max(80, row.bounds.width - 25), height: 18)
            row.addSubview(lbl)
            stepsDoc.addSubview(row)
            y += 25
        }
        stepsDoc.frame = NSRect(x: 0, y: 0, width: docW, height: y + 6)
    }

    private func rebuildAttachmentChips() {
        attachmentsDoc.subviews.forEach { $0.removeFromSuperview() }
        let stripH = attachmentStripHeight
        guard stripH > 0 else {
            attachmentsScroll.isHidden = true
            return
        }

        var x: CGFloat = 14

        for item in selectedImages {
            let itemId = item.id
            let img = item.image
            let thumbCard = MacComposerImageThumbView(
                image: img,
                onPreview: { [weak self] in
                    self?.onPreviewAttachedImage?(img)
                },
                onRemove: { [weak self] in
                    guard let self else { return }
                    self.selectedImages.removeAll(where: { $0.id == itemId })
                    self.rebuildAttachmentChips()
                    self.updateActionButtonAppearance()
                    self.notifyHeightChange()
                }
            )
            thumbCard.frame.origin = NSPoint(x: x, y: 4)
            attachmentsDoc.addSubview(thumbCard)
            x += thumbCard.frame.width + 8
        }

        for mention in selectedMentions {
            let sid = mention.sessionId
            let chip = MacComposerMentionChipView(title: "@\(mention.title)") { [weak self] in
                guard let self else { return }
                self.selectedMentions.removeAll(where: { $0.sessionId == sid })
                self.rebuildAttachmentChips()
                self.updateActionButtonAppearance()
                self.notifyHeightChange()
            }
            let chipY = !selectedImages.isEmpty ? floor((stripH - chip.frame.height) * 0.5) : 5
            chip.frame.origin = NSPoint(x: x, y: chipY)
            attachmentsDoc.addSubview(chip)
            x += chip.frame.width + 6
        }

        attachmentsDoc.frame = NSRect(x: 0, y: 0, width: x + 14, height: stripH)
        attachmentsScroll.isHidden = false
    }

    // MARK: - Actions & Menus

    @objc private func didTapStepsHeader() {
        guard !currentSteps.isEmpty else { return }
        applyStepsExpandedState(!isStepsExpanded, animated: true)
    }

    @objc private func didTapPlus() {
        let menu = NSMenu()
        let mentionItem = NSMenuItem(title: "引用其他会话 (@)", action: #selector(menuPickMention), keyEquivalent: "")
        mentionItem.target = self
        mentionItem.image = NSImage(systemSymbolName: "at", accessibilityDescription: nil)
        menu.addItem(mentionItem)

        let imageItem = NSMenuItem(title: "发送图片附件", action: #selector(menuPickImage), keyEquivalent: "")
        imageItem.target = self
        imageItem.image = NSImage(systemSymbolName: "photo", accessibilityDescription: nil)
        menu.addItem(imageItem)

        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -4), in: plusButton)
    }

    @objc private func menuPickMention() { onTapMention?() }
    @objc private func menuPickImage() { onTapImage?() }

    @objc private func didTapModelPill() {
        guard !availableModels.isEmpty else { return }
        let menu = NSMenu()
        let lowerAgent = (currentAgent ?? "").lowercased()
        let isAgy = lowerAgent.contains("agy") || lowerAgent.contains("antigravity")

        if isAgy, let native = sessionNativeModelLabel, !native.isEmpty,
           !availableModels.contains(where: { $0.id == native }) {
            menu.addItem(NSMenuItem.sectionHeader(title: "Antigravity 会话当前模型"))
            let keepItem = NSMenuItem(title: "保持当前模型 (\(native))", action: #selector(menuResetToSessionModel), keyEquivalent: "")
            keepItem.target = self
            keepItem.state = !isUsingExplicitModelOverride ? .on : .off
            keepItem.image = MacBrandLogo.image(forModel: native, displayName: native, fallbackAgent: currentAgent, size: 16)
            menu.addItem(keepItem)
            menu.addItem(.separator())
            menu.addItem(NSMenuItem.sectionHeader(title: "agentapi 桥接档位覆盖"))
        } else {
            menu.addItem(NSMenuItem.sectionHeader(title: "切换模型"))
        }

        for m in availableModels {
            let item = NSMenuItem(title: m.displayName, action: #selector(menuSelectModel(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = m
            let isChecked = isAgy ? (isUsingExplicitModelOverride && m.id == currentModelId) : (m.id == currentModelId)
            item.state = isChecked ? .on : .off
            item.image = MacBrandLogo.image(
                forModel: m.id,
                displayName: m.displayName,
                fallbackAgent: currentAgent,
                size: 16
            )
            menu.addItem(item)
        }

        if let cur = availableModels.first(where: { $0.id == currentModelId }),
           let efforts = cur.efforts, !efforts.isEmpty {
            menu.addItem(.separator())
            menu.addItem(NSMenuItem.sectionHeader(title: "思考强度"))
            let activeEff = cur.resolveEffort(preferred: currentEffort)
            for eff in efforts {
                let ei = NSMenuItem(title: eff.displayName, action: #selector(menuSelectEffort(_:)), keyEquivalent: "")
                ei.target = self
                ei.representedObject = eff.id
                ei.state = (eff.id == activeEff) ? .on : .off
                menu.addItem(ei)
            }
        }

        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -4), in: modelCapsule)
    }

    @objc private func menuResetToSessionModel() {
        onResetToSessionModelHandler?()
    }

    @objc private func menuSelectModel(_ sender: NSMenuItem) {
        guard let m = sender.representedObject as? PierModelOption else { return }
        onSelectModelHandler?(m)
    }

    @objc private func menuSelectEffort(_ sender: NSMenuItem) {
        guard let eff = sender.representedObject as? String else { return }
        onSelectEffortHandler?(eff)
    }

    @objc private func didTapAction() {
        guard isEnabled else { return }
        if isInterruptMode && !hasDraftContent {
            onInterrupt?()
        } else {
            let rawText = textView.string.trimmingCharacters(in: .whitespacesAndNewlines)
            let composed = PierUserQuoteParser.composeMessage(quote: selectedQuote, body: rawText)
            guard !composed.isEmpty || !selectedMentions.isEmpty || !selectedImages.isEmpty else { return }
            onSend?(composed)
        }
    }

    // MARK: - Deterministic Frame Layout

    override func layout() {
        super.layout()
        let col: (x: CGFloat, width: CGFloat) = useCenteredColumn
            ? MacTheme.chatColumnFrame(in: bounds.width)
            : (12, max(180, bounds.width - 24))
        let cardH = max(84, bounds.height - 12)
        dockCard.frame = NSRect(x: col.x, y: 4, width: col.width, height: cardH)

        let cw = col.width
        let toolbarH: CGFloat = 44
        var y: CGFloat = 0

        if !currentSteps.isEmpty {
            progressRing.frame = NSRect(x: 15, y: 12, width: 16, height: 16)
            stepsTitleLabel.frame = NSRect(x: 40, y: 11, width: max(80, cw - 80), height: 18)
            stepsChevron.frame = NSRect(x: cw - 27, y: 14, width: 12, height: 12)
            stepsHeaderBtn.frame = NSRect(x: 0, y: 0, width: cw, height: 40)
            y += 40

            let fullRowsH = min(CGFloat(currentSteps.count) * 25 + 10, 146)
            let bottomFixedH = (quoteBar.isHidden ? 0 : 40)
                + (attachmentsScroll.isHidden ? 0 : attachmentStripHeight)
                + currentTextHeight
                + toolbarH
            // Derive live Steps height from `cardH` so intermediate Core Animation frames curtain-reveal `stepsScroll` smoothly at 120Hz without stretching `inputScroll`!
            let liveRowsH = !stepsScroll.isHidden
                ? min(fullRowsH, max(0, cardH - 41 - bottomFixedH))
                : 0
            if !stepsScroll.isHidden {
                stepsScroll.frame = NSRect(x: 0, y: y, width: cw, height: liveRowsH)
                if abs(stepsDoc.bounds.width - cw) > 1 {
                    rebuildStepsRows()
                }
                y += liveRowsH
            }
            stepsDivider.frame = NSRect(x: 0, y: y, width: cw, height: 0.5)
            y += 1
        }

        if !quoteBar.isHidden {
            quoteBar.frame = NSRect(x: 12, y: y + 6, width: cw - 24, height: 32)
            quoteAccentRail.frame = NSRect(x: 9, y: 6, width: 3, height: 20)
            quoteCloseBtn.frame = NSRect(x: quoteBar.bounds.width - 28, y: 4, width: 24, height: 24)
            quoteTextLabel.frame = NSRect(x: 18, y: 7, width: max(40, quoteBar.bounds.width - 50), height: 18)
            y += 40
        }

        if !attachmentsScroll.isHidden {
            let sh = attachmentStripHeight
            attachmentsScroll.frame = NSRect(x: 0, y: y, width: cw, height: sh)
            y += sh
        }

        let inputH = max(38, cardH - y - toolbarH)
        inputScroll.frame = NSRect(x: 2, y: y, width: cw - 4, height: inputH)

        let barY = cardH - toolbarH + 2
        var leftX: CGFloat = 10
        if !plusButton.isHidden {
            plusButton.frame = NSRect(x: leftX, y: barY + 1, width: 32, height: 32)
            leftX += 36
        }

        if !modelCapsule.isHidden {
            let textW = modelTitleLabel.exactFittingWidth
            let pillW = min(max(70, cw - leftX - 58), 11 + 15 + 6 + textW + 10)
            modelCapsule.frame = NSRect(x: leftX, y: barY + 1, width: pillW, height: 32)
            modelIconView.frame = NSRect(x: 11, y: 8.5, width: 15, height: 15)
            modelTitleLabel.frame = NSRect(x: 32, y: 7, width: max(30, pillW - 40), height: 18)
            modelHitBtn.frame = modelCapsule.bounds
        }

        actionOrb.frame = NSRect(x: cw - 10 - 34, y: barY, width: 34, height: 34)
    }
}

// MARK: - Circular Steps Progress Ring (1:1 Port of iOS `StepsProgressRingView`)

private final class MacStepsProgressRingView: NSView {
    private let trackLayer = CAShapeLayer()
    private let progressLayer = CAShapeLayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        trackLayer.fillColor = NSColor.clear.cgColor
        trackLayer.lineWidth = 2.0
        layer?.addSublayer(trackLayer)

        progressLayer.fillColor = NSColor.clear.cgColor
        progressLayer.lineWidth = 2.0
        progressLayer.lineCap = .round
        layer?.addSublayer(progressLayer)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let radius = min(bounds.width, bounds.height) / 2 - 1.5
        let path = CGMutablePath()
        path.addArc(center: center, radius: radius, startAngle: .pi / 2, endAngle: -1.5 * .pi, clockwise: true)
        trackLayer.path = path
        progressLayer.path = path
    }

    func configure(progress: CGFloat, allDone: Bool, hasFailed: Bool, isActive: Bool) {
        trackLayer.strokeColor = MacTheme.textTertiary.withAlphaComponent(0.35).cgColor
        if hasFailed {
            progressLayer.strokeColor = MacTheme.dangerRed.cgColor
        } else if allDone {
            progressLayer.strokeColor = MacTheme.textPrimary.cgColor
        } else if isActive {
            progressLayer.strokeColor = MacTheme.accent.cgColor
        } else {
            progressLayer.strokeColor = MacTheme.textSecondary.cgColor
        }
        progressLayer.strokeEnd = max(0, min(1, progress))
    }
}

// MARK: - 34×34 Circular Send (`imessageBlue`) / Stop (`dangerRed`) Orb (1:1 Port of iOS `actionButton`)

private final class MacActionOrbButton: NSView {
    enum Style {
        case sendEnabled
        case stop(enabled: Bool)
        case disabled
    }

    var onClick: (() -> Void)?
    private let bg = MacThemedView()
    private let icon = NSImageView()
    private let btn = NSButton()

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        bg.cornerRadiusValue = 17
        btn.title = ""
        btn.isBordered = false
        btn.isTransparent = true
        btn.target = self
        btn.action = #selector(didTap)
        [bg, icon, btn].forEach { addSubview($0) }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(style: Style) {
        switch style {
        case .sendEnabled:
            bg.backgroundFillColor = MacTheme.imessageBlue
            icon.image = NSImage(systemSymbolName: "arrow.up", accessibilityDescription: "发送")
            icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .bold)
            icon.contentTintColor = .white
            btn.isEnabled = true
        case .stop(let enabled):
            bg.backgroundFillColor = MacTheme.dangerRed
            icon.image = NSImage(systemSymbolName: "stop.fill", accessibilityDescription: "中断")
            icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 11.5, weight: .bold)
            icon.contentTintColor = .white
            btn.isEnabled = enabled
        case .disabled:
            bg.backgroundFillColor = MacTheme.chipFill
            icon.image = NSImage(systemSymbolName: "arrow.up", accessibilityDescription: "发送")
            icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .bold)
            icon.contentTintColor = MacTheme.textTertiary
            btn.isEnabled = false
        }
    }

    @objc private func didTap() { onClick?() }

    override func layout() {
        super.layout()
        bg.frame = bounds
        icon.frame = NSRect(x: (bounds.width - 15) * 0.5, y: (bounds.height - 15) * 0.5, width: 15, height: 15)
        btn.frame = bounds
    }
}

// MARK: - Rounded Aspect-Fill Thumbnail Card + Guaranteed Topmost `✕` Delete Button

private final class MacAspectFillThumbSurface: NSView {
    private let image: NSImage

    init(image: NSImage, frame: NSRect) {
        self.image = image
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 11
        if #available(macOS 14.0, *) {
            layer?.cornerCurve = .continuous
        }
        layer?.masksToBounds = true
        layer?.borderWidth = 0.5
        layer?.borderColor = MacTheme.hairlineSeparator.cgColor
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        MacTheme.codeBlockFill.setFill()
        dirtyRect.fill()
        let imgSize = image.size
        guard imgSize.width > 1, imgSize.height > 1 else { return }
        let scale = max(bounds.width / imgSize.width, bounds.height / imgSize.height)
        let drawW = imgSize.width * scale
        let drawH = imgSize.height * scale
        let drawRect = NSRect(
            x: (bounds.width - drawW) * 0.5,
            y: (bounds.height - drawH) * 0.5,
            width: drawW,
            height: drawH
        )
        NSGraphicsContext.current?.imageInterpolation = .high
        image.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1.0, respectFlipped: true, hints: nil)
    }
}

private final class MacComposerImageThumbView: NSView {
    private let onPreview: () -> Void
    private let onRemove: () -> Void
    private let thumbSurface: MacAspectFillThumbSurface
    private let previewBtn = NSButton()
    private let closeBadge = MacThemedView()
    private let closeIcon = NSImageView()
    private let removeBtn = NSButton()
    private var hoverArea: NSTrackingArea?

    override var isFlipped: Bool { true }

    init(image: NSImage, onPreview: @escaping () -> Void, onRemove: @escaping () -> Void) {
        self.onPreview = onPreview
        self.onRemove = onRemove
        self.thumbSurface = MacAspectFillThumbSurface(image: image, frame: NSRect(x: 0, y: 6, width: 62, height: 62))
        super.init(frame: NSRect(x: 0, y: 0, width: 68, height: 68))

        previewBtn.frame = NSRect(x: 0, y: 6, width: 62, height: 62)
        previewBtn.title = ""
        previewBtn.isBordered = false
        previewBtn.isTransparent = true
        previewBtn.toolTip = "点击预览大图"
        previewBtn.target = self
        previewBtn.action = #selector(didClickPreview)

        closeBadge.frame = NSRect(x: 47, y: 1, width: 20, height: 20)
        closeBadge.backgroundFillColor = NSColor(calibratedWhite: 0.12, alpha: 0.92)
        closeBadge.borderStrokeColor = NSColor(calibratedWhite: 1.0, alpha: 0.25)
        closeBadge.borderWidthValue = 0.75
        closeBadge.cornerRadiusValue = 10

        closeIcon.frame = NSRect(x: 5, y: 5, width: 10, height: 10)
        closeIcon.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "移除图片")
        closeIcon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 9.0, weight: .bold)
        closeIcon.contentTintColor = .white
        closeBadge.addSubview(closeIcon)

        // Topmost 24×24 hit target so clicking `✕` ALWAYS fires `didClickRemove` reliably!
        removeBtn.frame = NSRect(x: 44, y: 0, width: 24, height: 24)
        removeBtn.title = ""
        removeBtn.isBordered = false
        removeBtn.isTransparent = true
        removeBtn.toolTip = "移除此图片"
        removeBtn.target = self
        removeBtn.action = #selector(didClickRemove)

        addSubview(thumbSurface)
        addSubview(previewBtn)
        addSubview(closeBadge)
        addSubview(removeBtn)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let old = hoverArea { removeTrackingArea(old) }
        let area = NSTrackingArea(rect: removeBtn.frame, options: [.mouseEnteredAndExited, .activeInKeyWindow], owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        closeBadge.backgroundFillColor = MacTheme.dangerRed
    }

    override func mouseExited(with event: NSEvent) {
        closeBadge.backgroundFillColor = NSColor(calibratedWhite: 0.12, alpha: 0.92)
    }

    @objc private func didClickPreview() { onPreview() }
    @objc private func didClickRemove() { onRemove() }
}

private final class MacComposerMentionChipView: MacThemedView {
    private let onRemove: () -> Void
    private let label: NSTextField
    private let xIcon = NSImageView()
    private let hitBtn = NSButton()

    init(title: String, onRemove: @escaping () -> Void) {
        self.onRemove = onRemove
        self.label = NSTextField.makeLabel(title, font: .systemFont(ofSize: 12, weight: .semibold), color: MacTheme.accent)
        let w = label.exactFittingWidth + 24
        super.init(frame: NSRect(x: 0, y: 0, width: w, height: 26))
        backgroundFillColor = MacTheme.accentSoft
        cornerRadiusValue = 13

        label.frame = NSRect(x: 10, y: 4.5, width: w - 26, height: 17)
        xIcon.frame = NSRect(x: w - 18, y: 7.5, width: 11, height: 11)
        xIcon.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "移除引用会话")
        xIcon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 9.0, weight: .bold)
        xIcon.contentTintColor = MacTheme.accent

        hitBtn.frame = bounds
        hitBtn.title = ""
        hitBtn.isBordered = false
        hitBtn.isTransparent = true
        hitBtn.target = self
        hitBtn.action = #selector(didClick)

        addSubview(label)
        addSubview(xIcon)
        addSubview(hitBtn) // Added LAST so hitBtn is guaranteed topmost!
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func didClick() { onRemove() }
}
