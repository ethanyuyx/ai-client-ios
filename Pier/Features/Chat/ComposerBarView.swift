import UIKit

/// Unified Antigravity-style floating Liquid Glass dock:
/// - Top collapsible Steps Tray (shown automatically when session exposes `latestPlan` / `plan` steps)
/// - Full-width spacious input row (`UITextView`)
/// - Clean bottom action row (`+` menu + `[ModelLogo] ModelName` native Liquid Glass menu + circular Send/Stop orb)
final class ComposerBarView: UIView, UITextViewDelegate {
    var onSend: ((String) -> Void)?
    var onInterrupt: (() -> Void)?
    var onTapMention: (() -> Void)?
    var onTapImage: (() -> Void)?
    var onTapModel: (() -> Void)?
    var onHeightDidChange: (() -> Void)?

    private let dockCard = GlassCardView(style: .standard, cornerRadius: 24, interactive: false)

    // Collapsible Steps Tray (top half of unified card)
    private let stepsSection = UIStackView()
    private let stepsHeaderControl = UIControl()
    private let progressRing = StepsProgressRingView()
    private let stepsTitleLabel = UILabel()
    private let stepsChevron = UIImageView()
    private let stepsScroll = UIScrollView()
    private let stepsListStack = UIStackView()
    private let stepsDivider = UIView()
    private var stepsScrollHeightConstraint: NSLayoutConstraint!
    private var currentSteps: [PierPlanStep] = []
    private var isStepsExpanded = true
    private var lastStepsRunning = false
    private var hasShownIncompleteStepsInCurrentPlan = false
    private var autoCollapseWork: DispatchWorkItem?

    // Removable quote preview bar & attachment chips
    private let quoteWrap = UIView()
    private let quoteCard = UIView()
    private let quoteRail = UIView()
    private let quoteLabel = UILabel()
    private let quoteClearButton = UIButton(type: .system)
    private(set) var selectedQuote: String?

    private let attachmentsScroll = UIScrollView()
    private let attachmentsStack = UIStackView()

    // Composer area (bottom half of unified card)
    private let textView = UITextView()
    private let placeholderLabel = UILabel()
    private let plusButton = UIButton(type: .system)
    private let modelButton = UIButton(type: .system)
    private let actionButton = UIButton(type: .system)

    private var textHeightConstraint: NSLayoutConstraint!
    private var isInterruptMode = false
    private var isBusy = false

    private(set) var selectedMentions: [PierMentionPayload] = []
    private(set) var selectedImages: [(id: String, image: UIImage, payload: PierImageAttachmentPayload)] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        setupUI()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func setupUI() {
        backgroundColor = .clear

        dockCard.translatesAutoresizingMaskIntoConstraints = false
        addSubview(dockCard)

        // 1) Collapsible Steps Tray
        stepsSection.axis = .vertical
        stepsSection.spacing = 0
        stepsSection.isHidden = true

        stepsHeaderControl.addTarget(self, action: #selector(didTapStepsHeader), for: .touchUpInside)
        stepsHeaderControl.translatesAutoresizingMaskIntoConstraints = false

        progressRing.translatesAutoresizingMaskIntoConstraints = false
        stepsTitleLabel.font = .systemFont(ofSize: 13.5, weight: .medium)
        stepsTitleLabel.textColor = PierTheme.textPrimary
        stepsTitleLabel.numberOfLines = 1
        stepsTitleLabel.lineBreakMode = .byTruncatingTail
        stepsTitleLabel.translatesAutoresizingMaskIntoConstraints = false

        stepsChevron.image = UIImage(systemName: "chevron.down")
        stepsChevron.tintColor = PierTheme.textTertiary
        stepsChevron.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 11.5, weight: .semibold)
        stepsChevron.setContentHuggingPriority(.required, for: .horizontal)
        stepsChevron.translatesAutoresizingMaskIntoConstraints = false

        [progressRing, stepsTitleLabel, stepsChevron].forEach { stepsHeaderControl.addSubview($0) }

        stepsScroll.showsVerticalScrollIndicator = true
        stepsScroll.alwaysBounceVertical = false
        stepsScroll.translatesAutoresizingMaskIntoConstraints = false
        stepsListStack.axis = .vertical
        stepsListStack.spacing = 7
        stepsListStack.translatesAutoresizingMaskIntoConstraints = false
        stepsScroll.addSubview(stepsListStack)

        stepsDivider.backgroundColor = PierTheme.hairlineSeparator
        stepsDivider.translatesAutoresizingMaskIntoConstraints = false

        stepsSection.addArrangedSubview(stepsHeaderControl)
        stepsSection.addArrangedSubview(stepsScroll)
        stepsSection.addArrangedSubview(stepsDivider)

        // 2a) Removable Quote Preview Bar
        quoteWrap.isHidden = true
        quoteWrap.translatesAutoresizingMaskIntoConstraints = false

        quoteCard.backgroundColor = PierTheme.chipFill
        quoteCard.layer.cornerRadius = 11
        quoteCard.layer.cornerCurve = .continuous
        quoteCard.translatesAutoresizingMaskIntoConstraints = false
        quoteWrap.addSubview(quoteCard)

        quoteRail.backgroundColor = PierTheme.accent
        quoteRail.layer.cornerRadius = 1.5
        quoteRail.translatesAutoresizingMaskIntoConstraints = false
        quoteCard.addSubview(quoteRail)

        quoteLabel.font = .systemFont(ofSize: 12.5)
        quoteLabel.textColor = PierTheme.textSecondary
        quoteLabel.numberOfLines = 2
        quoteLabel.lineBreakMode = .byTruncatingTail
        quoteLabel.translatesAutoresizingMaskIntoConstraints = false
        quoteCard.addSubview(quoteLabel)

        var clearCfg = UIButton.Configuration.plain()
        clearCfg.image = UIImage(systemName: "xmark.circle.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .medium))
        clearCfg.baseForegroundColor = PierTheme.textTertiary
        clearCfg.contentInsets = .zero
        quoteClearButton.configuration = clearCfg
        quoteClearButton.addTarget(self, action: #selector(didTapClearQuote), for: .touchUpInside)
        quoteClearButton.translatesAutoresizingMaskIntoConstraints = false
        quoteCard.addSubview(quoteClearButton)

        // 2b) Selected @mentions & image chips
        attachmentsScroll.showsHorizontalScrollIndicator = false
        attachmentsScroll.isHidden = true
        attachmentsScroll.contentInset = UIEdgeInsets(top: 0, left: 14, bottom: 0, right: 14)
        attachmentsScroll.translatesAutoresizingMaskIntoConstraints = false
        attachmentsStack.axis = .horizontal
        attachmentsStack.spacing = 6
        attachmentsStack.alignment = .center
        attachmentsStack.translatesAutoresizingMaskIntoConstraints = false
        attachmentsScroll.addSubview(attachmentsStack)

        // 3) Spacious full-width input row
        let inputWrap = UIView()
        textView.backgroundColor = .clear
        textView.font = .systemFont(ofSize: 15.5)
        textView.textColor = PierTheme.textPrimary
        textView.isScrollEnabled = false
        textView.delegate = self
        textView.textContainerInset = UIEdgeInsets(top: 12, left: 14, bottom: 6, right: 14)
        textView.textContainer.lineFragmentPadding = 2
        textView.translatesAutoresizingMaskIntoConstraints = false
        inputWrap.addSubview(textView)

        placeholderLabel.text = "发消息…"
        placeholderLabel.font = .systemFont(ofSize: 15.5)
        placeholderLabel.textColor = PierTheme.textTertiary
        placeholderLabel.translatesAutoresizingMaskIntoConstraints = false
        textView.addSubview(placeholderLabel)

        // 4) Clean action toolbar row underneath text input
        var plusCfg = UIButton.Configuration.plain()
        plusCfg.image = UIImage(systemName: "plus", withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .medium))
        plusCfg.baseForegroundColor = PierTheme.textSecondary
        plusCfg.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 6, bottom: 6, trailing: 6)
        plusButton.configuration = plusCfg
        plusButton.showsMenuAsPrimaryAction = true
        plusButton.menu = UIMenu(children: [
            UIAction(title: "引用其他会话 (@)", image: UIImage(systemName: "at")) { [weak self] _ in
                self?.onTapMention?()
            },
            UIAction(title: "发送图片附件", image: UIImage(systemName: "photo")) { [weak self] _ in
                self?.onTapImage?()
            }
        ])
        plusButton.setContentHuggingPriority(.required, for: .horizontal)

        var modCfg = UIButton.Configuration.filled()
        modCfg.title = "模型"
        modCfg.image = PierBrandLogo.image(forAgent: nil, size: 15)
        modCfg.imagePadding = 6
        modCfg.baseForegroundColor = PierTheme.textPrimary
        modCfg.baseBackgroundColor = PierTheme.chipFill
        modCfg.cornerStyle = .capsule
        modCfg.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 11, bottom: 6, trailing: 12)
        modCfg.titleLineBreakMode = .byTruncatingTail
        modCfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { inc in
            var out = inc
            out.font = .systemFont(ofSize: 13.5, weight: .medium)
            return out
        }
        modelButton.configuration = modCfg
        modelButton.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        modelButton.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        modelButton.addTarget(self, action: #selector(didTapModel), for: .touchUpInside)

        actionButton.translatesAutoresizingMaskIntoConstraints = false
        actionButton.addTarget(self, action: #selector(didTapAction), for: .touchUpInside)
        updateActionButtonAppearance()

        let toolbarRow = UIStackView(arrangedSubviews: [plusButton, modelButton, UIView(), actionButton])
        toolbarRow.axis = .horizontal
        toolbarRow.alignment = .center
        toolbarRow.spacing = 6
        toolbarRow.translatesAutoresizingMaskIntoConstraints = false

        let toolbarWrap = UIView()
        toolbarWrap.addSubview(toolbarRow)

        let cardStack = UIStackView(arrangedSubviews: [stepsSection, quoteWrap, attachmentsScroll, inputWrap, toolbarWrap])
        cardStack.axis = .vertical
        cardStack.spacing = 0
        cardStack.translatesAutoresizingMaskIntoConstraints = false
        dockCard.addSubview(cardStack)

        stepsScrollHeightConstraint = stepsScroll.heightAnchor.constraint(equalToConstant: 0)
        textHeightConstraint = textView.heightAnchor.constraint(equalToConstant: 40)

        NSLayoutConstraint.activate([
            dockCard.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            dockCard.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
            dockCard.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            dockCard.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),

            cardStack.topAnchor.constraint(equalTo: dockCard.glassContentView.topAnchor),
            cardStack.bottomAnchor.constraint(equalTo: dockCard.glassContentView.bottomAnchor),
            cardStack.leadingAnchor.constraint(equalTo: dockCard.glassContentView.leadingAnchor),
            cardStack.trailingAnchor.constraint(equalTo: dockCard.glassContentView.trailingAnchor),

            // Steps header
            stepsHeaderControl.heightAnchor.constraint(equalToConstant: 42),
            progressRing.leadingAnchor.constraint(equalTo: stepsHeaderControl.leadingAnchor, constant: 15),
            progressRing.centerYAnchor.constraint(equalTo: stepsHeaderControl.centerYAnchor),
            progressRing.widthAnchor.constraint(equalToConstant: 16),
            progressRing.heightAnchor.constraint(equalToConstant: 16),

            stepsTitleLabel.leadingAnchor.constraint(equalTo: progressRing.trailingAnchor, constant: 9),
            stepsTitleLabel.centerYAnchor.constraint(equalTo: stepsHeaderControl.centerYAnchor),
            stepsTitleLabel.trailingAnchor.constraint(lessThanOrEqualTo: stepsChevron.leadingAnchor, constant: -10),

            stepsChevron.trailingAnchor.constraint(equalTo: stepsHeaderControl.trailingAnchor, constant: -15),
            stepsChevron.centerYAnchor.constraint(equalTo: stepsHeaderControl.centerYAnchor),

            // Steps body scroll
            stepsScrollHeightConstraint,
            stepsListStack.topAnchor.constraint(equalTo: stepsScroll.contentLayoutGuide.topAnchor, constant: 2),
            stepsListStack.bottomAnchor.constraint(equalTo: stepsScroll.contentLayoutGuide.bottomAnchor, constant: -12),
            stepsListStack.leadingAnchor.constraint(equalTo: stepsScroll.contentLayoutGuide.leadingAnchor, constant: 15),
            stepsListStack.trailingAnchor.constraint(equalTo: stepsScroll.contentLayoutGuide.trailingAnchor, constant: -15),
            stepsListStack.widthAnchor.constraint(equalTo: stepsScroll.frameLayoutGuide.widthAnchor, constant: -30),

            stepsDivider.heightAnchor.constraint(equalToConstant: 0.5),

            // Quote bar
            quoteCard.topAnchor.constraint(equalTo: quoteWrap.topAnchor, constant: 8),
            quoteCard.bottomAnchor.constraint(equalTo: quoteWrap.bottomAnchor, constant: -2),
            quoteCard.leadingAnchor.constraint(equalTo: quoteWrap.leadingAnchor, constant: 12),
            quoteCard.trailingAnchor.constraint(equalTo: quoteWrap.trailingAnchor, constant: -12),

            quoteRail.leadingAnchor.constraint(equalTo: quoteCard.leadingAnchor, constant: 9),
            quoteRail.topAnchor.constraint(equalTo: quoteCard.topAnchor, constant: 7),
            quoteRail.bottomAnchor.constraint(equalTo: quoteCard.bottomAnchor, constant: -7),
            quoteRail.widthAnchor.constraint(equalToConstant: 3),

            quoteLabel.leadingAnchor.constraint(equalTo: quoteRail.trailingAnchor, constant: 8),
            quoteLabel.trailingAnchor.constraint(equalTo: quoteClearButton.leadingAnchor, constant: -6),
            quoteLabel.topAnchor.constraint(equalTo: quoteCard.topAnchor, constant: 6),
            quoteLabel.bottomAnchor.constraint(equalTo: quoteCard.bottomAnchor, constant: -6),

            quoteClearButton.trailingAnchor.constraint(equalTo: quoteCard.trailingAnchor, constant: -6),
            quoteClearButton.centerYAnchor.constraint(equalTo: quoteCard.centerYAnchor),
            quoteClearButton.widthAnchor.constraint(equalToConstant: 26),
            quoteClearButton.heightAnchor.constraint(equalToConstant: 26),

            // Attachments
            attachmentsScroll.heightAnchor.constraint(equalToConstant: 36),
            attachmentsStack.topAnchor.constraint(equalTo: attachmentsScroll.contentLayoutGuide.topAnchor, constant: 4),
            attachmentsStack.bottomAnchor.constraint(equalTo: attachmentsScroll.contentLayoutGuide.bottomAnchor),
            attachmentsStack.leadingAnchor.constraint(equalTo: attachmentsScroll.contentLayoutGuide.leadingAnchor),
            attachmentsStack.trailingAnchor.constraint(equalTo: attachmentsScroll.contentLayoutGuide.trailingAnchor),
            attachmentsStack.heightAnchor.constraint(equalTo: attachmentsScroll.frameLayoutGuide.heightAnchor, constant: -4),

            // TextView
            textView.topAnchor.constraint(equalTo: inputWrap.topAnchor),
            textView.bottomAnchor.constraint(equalTo: inputWrap.bottomAnchor),
            textView.leadingAnchor.constraint(equalTo: inputWrap.leadingAnchor),
            textView.trailingAnchor.constraint(equalTo: inputWrap.trailingAnchor),
            textHeightConstraint,

            placeholderLabel.topAnchor.constraint(equalTo: textView.topAnchor, constant: 12),
            placeholderLabel.leadingAnchor.constraint(equalTo: textView.leadingAnchor, constant: 16),

            // Toolbar row
            toolbarRow.topAnchor.constraint(equalTo: toolbarWrap.topAnchor, constant: 2),
            toolbarRow.bottomAnchor.constraint(equalTo: toolbarWrap.bottomAnchor, constant: -10),
            toolbarRow.leadingAnchor.constraint(equalTo: toolbarWrap.leadingAnchor, constant: 10),
            toolbarRow.trailingAnchor.constraint(equalTo: toolbarWrap.trailingAnchor, constant: -10),

            plusButton.widthAnchor.constraint(equalToConstant: 32),
            plusButton.heightAnchor.constraint(equalToConstant: 32),
            modelButton.heightAnchor.constraint(equalToConstant: 32),
            actionButton.widthAnchor.constraint(equalToConstant: 34),
            actionButton.heightAnchor.constraint(equalToConstant: 34)
        ])
    }

    // MARK: - Steps Tray API

    private func dismissStepsTray(animated: Bool) {
        autoCollapseWork?.cancel()
        autoCollapseWork = nil
        hasShownIncompleteStepsInCurrentPlan = false
        guard !currentSteps.isEmpty || !stepsSection.isHidden else { return }
        currentSteps = []
        if animated, window != nil {
            UIView.animate(withDuration: 0.24, delay: 0, options: [.curveEaseInOut]) {
                self.stepsScrollHeightConstraint.constant = 0
                self.stepsSection.alpha = 0
                self.stepsSection.isHidden = true
                self.superview?.layoutIfNeeded()
            } completion: { _ in
                self.stepsSection.alpha = 1
                self.onHeightDidChange?()
            }
        } else {
            stepsSection.isHidden = true
            stepsSection.alpha = 1
            stepsScrollHeightConstraint.constant = 0
            onHeightDidChange?()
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
            guard hasShownIncompleteStepsInCurrentPlan else {
                lastStepsRunning = isRunning
                dismissStepsTray(animated: false)
                return
            }
            if steps == currentSteps && autoCollapseWork != nil {
                lastStepsRunning = isRunning
                return
            }
            currentSteps = steps
            lastStepsRunning = isRunning
            progressRing.configure(progress: 1.0, allDone: true, hasFailed: false, isActive: false)
            stepsTitleLabel.text = "\(done)/\(total) steps"
            stepsListStack.arrangedSubviews.forEach {
                stepsListStack.removeArrangedSubview($0)
                $0.removeFromSuperview()
            }
            for step in steps {
                stepsListStack.addArrangedSubview(makeStepRow(step))
            }
            autoCollapseWork?.cancel()
            let work = DispatchWorkItem { [weak self] in
                self?.dismissStepsTray(animated: true)
            }
            autoCollapseWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: work)
            return
        }

        let wasHidden = currentSteps.isEmpty || stepsSection.isHidden
        if steps == currentSteps && isRunning == lastStepsRunning && !wasHidden {
            return
        }
        autoCollapseWork?.cancel()
        autoCollapseWork = nil
        if wasHidden || !hasShownIncompleteStepsInCurrentPlan {
            isStepsExpanded = true
        }
        hasShownIncompleteStepsInCurrentPlan = true
        currentSteps = steps
        lastStepsRunning = isRunning
        stepsSection.alpha = 1
        stepsSection.isHidden = false

        progressRing.configure(
            progress: ratio,
            allDone: false,
            hasFailed: hasFailed,
            isActive: hasActive || isRunning
        )
        stepsTitleLabel.text = "\(done)/\(total) steps"

        stepsListStack.arrangedSubviews.forEach {
            stepsListStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        for step in steps {
            stepsListStack.addArrangedSubview(makeStepRow(step))
        }

        updateStepsExpandedLayout(animated: !wasHidden)
    }

    private func makeStepRow(_ step: PierPlanStep) -> UIView {
        let lbl = UILabel()
        lbl.text = step.text
        lbl.font = .systemFont(ofSize: 13.5, weight: .regular)
        lbl.numberOfLines = 2
        lbl.lineBreakMode = .byTruncatingTail

        let leadingView: UIView
        if step.normalizedStatus == "in_progress" {
            let dots = RunningFourDotsView()
            dots.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                dots.widthAnchor.constraint(equalToConstant: 15),
                dots.heightAnchor.constraint(equalToConstant: 15)
            ])
            dots.configure(isRunning: true, needsAttention: false)
            lbl.textColor = PierTheme.textPrimary
            lbl.font = .systemFont(ofSize: 13.5, weight: .medium)
            leadingView = dots
        } else {
            let icon = UIImageView()
            icon.contentMode = .scaleAspectFit
            icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 13.5, weight: .medium)
            icon.setContentHuggingPriority(.required, for: .horizontal)
            icon.setContentCompressionResistancePriority(.required, for: .horizontal)
            switch step.normalizedStatus {
            case "completed":
                icon.image = UIImage(systemName: "checkmark.circle")
                icon.tintColor = PierTheme.textSecondary
                lbl.textColor = PierTheme.textSecondary
            case "failed":
                icon.image = UIImage(systemName: "exclamationmark.circle")
                icon.tintColor = PierTheme.dangerRed
                lbl.textColor = PierTheme.dangerRed
            case "skipped", "cancelled":
                icon.image = UIImage(systemName: "minus.circle")
                icon.tintColor = PierTheme.textTertiary
                lbl.textColor = PierTheme.textTertiary
            default:
                icon.image = UIImage(systemName: "circle")
                icon.tintColor = PierTheme.textTertiary
                lbl.textColor = PierTheme.textPrimary
            }
            leadingView = icon
        }

        let row = UIStackView(arrangedSubviews: [leadingView, lbl])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 9
        return row
    }

    @objc private func didTapStepsHeader() {
        guard !currentSteps.isEmpty else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        isStepsExpanded.toggle()
        updateStepsExpandedLayout(animated: true)
    }

    private func updateStepsExpandedLayout(animated: Bool) {
        let estimatedRowHeight: CGFloat = 25
        let targetContentHeight = CGFloat(currentSteps.count) * estimatedRowHeight + 14
        let clampedHeight: CGFloat = isStepsExpanded ? min(targetContentHeight, 146) : 0
        stepsScrollHeightConstraint.constant = clampedHeight
        stepsScroll.isHidden = !isStepsExpanded

        let targetTransform: CGAffineTransform = isStepsExpanded ? .identity : CGAffineTransform(rotationAngle: -.pi / 2)
        if animated {
            UIView.animate(withDuration: 0.26, delay: 0, usingSpringWithDamping: 0.86, initialSpringVelocity: 0.4) {
                self.stepsChevron.transform = targetTransform
                self.superview?.layoutIfNeeded()
            } completion: { _ in
                self.onHeightDidChange?()
            }
        } else {
            stepsChevron.transform = targetTransform
            onHeightDidChange?()
        }
    }

    // MARK: - Model Pill & Native Liquid Glass Menu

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
        var cfg = modelButton.configuration
        cfg?.title = title
        let matchedModel = models.first(where: { $0.id == modelId })
        cfg?.image = PierBrandLogo.image(
            forModel: modelId,
            displayName: matchedModel?.displayName,
            fallbackAgent: agent,
            size: 15
        )
        modelButton.configuration = cfg

        let lowerAgent = (agent ?? "").lowercased()
        let isAgy = lowerAgent.contains("agy") || lowerAgent.contains("antigravity")

        if !models.isEmpty {
            var children: [UIMenuElement] = []
            if isAgy, let native = sessionNativeModel, !native.isEmpty,
               !models.contains(where: { $0.id == native }) {
                let keepAction = UIAction(
                    title: "保持当前模型 (\(native))",
                    image: PierBrandLogo.image(forModel: native, displayName: native, fallbackAgent: agent, size: 18),
                    state: !isExplicitOverride ? .on : .off
                ) { _ in
                    onResetToSessionModel?()
                }
                children.append(UIMenu(title: "Antigravity 会话当前模型", options: .displayInline, children: [keepAction]))
            }
            let modelActions: [UIAction] = models.map { m in
                let isChecked = isAgy ? (isExplicitOverride && m.id == modelId) : (m.id == modelId)
                return UIAction(
                    title: m.displayName,
                    image: PierBrandLogo.image(
                        forModel: m.id,
                        displayName: m.displayName,
                        fallbackAgent: agent,
                        size: 18
                    ),
                    state: isChecked ? .on : .off
                ) { _ in
                    onSelectModel(m)
                }
            }
            children.append(UIMenu(title: isAgy ? "桥接档位覆盖" : "切换模型", options: .displayInline, children: modelActions))
            if let current = models.first(where: { $0.id == modelId }),
               let efforts = current.efforts, !efforts.isEmpty {
                let activeEff = current.resolveEffort(preferred: selectedEffort)
                let effortActions: [UIAction] = efforts.map { e in
                    UIAction(
                        title: e.displayName,
                        state: e.id == activeEff ? .on : .off
                    ) { _ in
                        onSelectEffort(e.id)
                    }
                }
                children.append(UIMenu(title: "思考强度", options: .displayInline, children: effortActions))
            }
            modelButton.showsMenuAsPrimaryAction = true
            modelButton.menu = UIMenu(children: children)
        } else {
            modelButton.showsMenuAsPrimaryAction = false
            modelButton.menu = nil
        }
    }

    func setPlaceholder(_ text: String) {
        placeholderLabel.text = text
    }

    func setInterruptMode(_ canInterrupt: Bool) {
        isInterruptMode = canInterrupt
        updateActionButtonAppearance()
    }

    func setBusy(_ busy: Bool) {
        isBusy = busy
        updateActionButtonAppearance()
    }

    func addMention(_ mention: PierMentionPayload) {
        guard !selectedMentions.contains(where: { $0.sessionId == mention.sessionId }) else { return }
        selectedMentions.append(mention)
        rebuildAttachmentBar()
        updateActionButtonAppearance()
    }

    func addImage(_ image: UIImage, jpegData: Data) {
        let payload = PierImageAttachmentPayload(mediaType: "image/jpeg", data: jpegData.base64EncodedString())
        selectedImages.append((UUID().uuidString, image, payload))
        rebuildAttachmentBar()
        updateActionButtonAppearance()
    }

    func setQuote(_ rawQuote: String?, focusInput: Bool = true) {
        let cleaned = rawQuote?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !cleaned.isEmpty else {
            clearQuote()
            return
        }
        selectedQuote = cleaned
        let singleLinePreview = cleaned
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .prefix(2)
            .joined(separator: " ")
        quoteLabel.text = singleLinePreview
        if quoteWrap.isHidden {
            quoteWrap.isHidden = false
        }
        updateActionButtonAppearance()
        onHeightDidChange?()
        if focusInput {
            textView.becomeFirstResponder()
        }
    }

    func clearQuote() {
        guard selectedQuote != nil || !quoteWrap.isHidden else { return }
        selectedQuote = nil
        quoteLabel.text = nil
        quoteWrap.isHidden = true
        updateActionButtonAppearance()
        onHeightDidChange?()
    }

    @objc private func didTapClearQuote() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        clearQuote()
    }

    func clearDraft() {
        textView.text = ""
        placeholderLabel.isHidden = false
        selectedQuote = nil
        quoteLabel.text = nil
        quoteWrap.isHidden = true
        selectedMentions.removeAll()
        selectedImages.removeAll()
        rebuildAttachmentBar()
        updateTextHeight()
        updateActionButtonAppearance()
    }

    private func rebuildAttachmentBar() {
        attachmentsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }

        for mention in selectedMentions {
            let btn = UIButton(type: .system)
            var cfg = UIButton.Configuration.tinted()
            cfg.title = "@\(mention.title) ×"
            cfg.baseForegroundColor = PierTheme.accent
            cfg.baseBackgroundColor = PierTheme.accentSoft
            cfg.cornerStyle = .capsule
            cfg.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 10, bottom: 4, trailing: 10)
            cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { inc in
                var out = inc
                out.font = .systemFont(ofSize: 12, weight: .semibold)
                return out
            }
            btn.configuration = cfg
            let sid = mention.sessionId
            btn.addAction(UIAction { [weak self] _ in
                self?.selectedMentions.removeAll(where: { $0.sessionId == sid })
                self?.rebuildAttachmentBar()
                self?.updateActionButtonAppearance()
            }, for: .touchUpInside)
            attachmentsStack.addArrangedSubview(btn)
        }

        for item in selectedImages {
            let btn = UIButton(type: .system)
            var cfg = UIButton.Configuration.tinted()
            cfg.title = "图片 ×"
            cfg.image = UIImage(systemName: "photo.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 11))
            cfg.imagePadding = 4
            cfg.baseForegroundColor = PierTheme.codexGreen
            cfg.baseBackgroundColor = PierTheme.codexGreen.withAlphaComponent(0.16)
            cfg.cornerStyle = .capsule
            cfg.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 10, bottom: 4, trailing: 10)
            btn.configuration = cfg
            let iid = item.id
            btn.addAction(UIAction { [weak self] _ in
                self?.selectedImages.removeAll(where: { $0.id == iid })
                self?.rebuildAttachmentBar()
                self?.updateActionButtonAppearance()
            }, for: .touchUpInside)
            attachmentsStack.addArrangedSubview(btn)
        }

        attachmentsScroll.isHidden = selectedMentions.isEmpty && selectedImages.isEmpty
        onHeightDidChange?()
    }

    private var hasDraftContent: Bool {
        !(textView.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || selectedQuote != nil
            || !selectedMentions.isEmpty
            || !selectedImages.isEmpty
    }

    private func updateActionButtonAppearance() {
        let shouldShowStop = isInterruptMode && !hasDraftContent
        if shouldShowStop {
            var cfg = UIButton.Configuration.filled()
            cfg.image = UIImage(systemName: "stop.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .bold))
            cfg.baseBackgroundColor = PierTheme.dangerRed
            cfg.baseForegroundColor = .white
            cfg.cornerStyle = .capsule
            actionButton.configuration = cfg
            actionButton.isEnabled = !isBusy
        } else {
            let enabled = !isBusy && hasDraftContent
            var cfg = UIButton.Configuration.filled()
            cfg.image = UIImage(systemName: "arrow.up", withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .bold))
            cfg.baseBackgroundColor = enabled ? PierTheme.imessageBlue : PierTheme.chipFill
            cfg.baseForegroundColor = enabled ? .white : PierTheme.textTertiary
            cfg.cornerStyle = .capsule
            actionButton.configuration = cfg
            actionButton.isEnabled = enabled
        }
    }

    func textViewDidChange(_ textView: UITextView) {
        placeholderLabel.isHidden = !textView.text.isEmpty
        updateTextHeight()
        updateActionButtonAppearance()
    }

    private func updateTextHeight() {
        let width = max(textView.bounds.width, 220)
        let fitting = textView.sizeThatFits(CGSize(width: width, height: 120))
        let clamped = min(max(fitting.height, 40), 116)
        textView.isScrollEnabled = fitting.height > 116
        if abs(textHeightConstraint.constant - clamped) > 0.5 {
            textHeightConstraint.constant = clamped
            invalidateIntrinsicContentSize()
            onHeightDidChange?()
        }
    }

    @objc private func didTapModel() { onTapModel?() }

    @objc private func didTapAction() {
        if isInterruptMode && !hasDraftContent {
            onInterrupt?()
        } else {
            let rawText = (textView.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let composed = PierUserQuoteParser.composeMessage(quote: selectedQuote, body: rawText)
            onSend?(composed)
        }
    }
}

// MARK: - Circular Steps Progress Ring

private final class StepsProgressRingView: UIView {
    private let trackLayer = CAShapeLayer()
    private let progressLayer = CAShapeLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        trackLayer.fillColor = UIColor.clear.cgColor
        trackLayer.lineWidth = 2.0
        layer.addSublayer(trackLayer)

        progressLayer.fillColor = UIColor.clear.cgColor
        progressLayer.lineWidth = 2.0
        progressLayer.lineCap = .round
        layer.addSublayer(progressLayer)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let radius = min(bounds.width, bounds.height) / 2 - 1.5
        let path = UIBezierPath(
            arcCenter: center,
            radius: radius,
            startAngle: -.pi / 2,
            endAngle: 1.5 * .pi,
            clockwise: true
        )
        trackLayer.path = path.cgPath
        progressLayer.path = path.cgPath
    }

    func configure(progress: CGFloat, allDone: Bool, hasFailed: Bool, isActive: Bool) {
        trackLayer.strokeColor = PierTheme.textTertiary.withAlphaComponent(0.35).cgColor
        if hasFailed {
            progressLayer.strokeColor = PierTheme.dangerRed.cgColor
        } else if allDone {
            progressLayer.strokeColor = PierTheme.textPrimary.cgColor
        } else if isActive {
            progressLayer.strokeColor = PierTheme.accent.cgColor
        } else {
            progressLayer.strokeColor = PierTheme.textSecondary.cgColor
        }
        progressLayer.strokeEnd = max(0, min(1, progress))
    }
}
