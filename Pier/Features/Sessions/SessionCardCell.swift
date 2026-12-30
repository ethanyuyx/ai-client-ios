import UIKit
import QuartzCore

/// Floating Liquid Glass highlight cell for active / running / attention sessions in the top Inbox section.
final class InboxLiveSessionCell: UITableViewCell {
    static let reuseId = "InboxLiveSessionCell"

    private let blueGlassCard = GlassCardView(style: .tintedBlue, cornerRadius: 20, interactive: true)
    private let warnGlassCard = GlassCardView(style: .warning, cornerRadius: 20, interactive: true)
    private let container = UIView()

    private let brandLogoView = UIImageView()
    private let titleLabel = UILabel()
    private let statusLabel = UILabel()
    private let pinIconView = UIImageView()
    private let subLabel = UILabel()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        contentView.backgroundColor = .clear
        selectionStyle = .none

        [blueGlassCard, warnGlassCard, container].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            contentView.addSubview($0)
        }
        warnGlassCard.isHidden = true

        brandLogoView.contentMode = .scaleAspectFit
        brandLogoView.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.font = .systemFont(ofSize: 15.5, weight: .semibold)
        titleLabel.textColor = PierTheme.textPrimary
        titleLabel.numberOfLines = 1

        statusLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        statusLabel.setContentHuggingPriority(.required, for: .horizontal)
        statusLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        pinIconView.image = UIImage(systemName: "pin.fill")
        pinIconView.tintColor = PierTheme.accent
        pinIconView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        pinIconView.setContentHuggingPriority(.required, for: .horizontal)
        pinIconView.setContentCompressionResistancePriority(.required, for: .horizontal)
        pinIconView.isHidden = true

        let topRow = UIStackView(arrangedSubviews: [brandLogoView, titleLabel, statusLabel, pinIconView])
        topRow.axis = .horizontal
        topRow.alignment = .center
        topRow.spacing = 8

        subLabel.font = .systemFont(ofSize: 13, weight: .regular)
        subLabel.textColor = PierTheme.textSecondary
        subLabel.numberOfLines = 1

        let stack = UIStackView(arrangedSubviews: [topRow, subLabel])
        stack.axis = .vertical
        stack.spacing = 5
        stack.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(stack)

        let cardEdges = [blueGlassCard, warnGlassCard, container].flatMap { v in
            [
                v.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 4),
                v.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -6),
                v.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
                v.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16)
            ]
        }

        NSLayoutConstraint.activate(cardEdges + [
            brandLogoView.widthAnchor.constraint(equalToConstant: 18),
            brandLogoView.heightAnchor.constraint(equalToConstant: 18),

            stack.topAnchor.constraint(equalTo: container.topAnchor, constant: 13),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -13),
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 15),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -15)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(session: PierSession, isPinned: Bool = false) {
        let isWarn = session.activity?.needsAttention == true
        blueGlassCard.isHidden = isWarn
        warnGlassCard.isHidden = !isWarn
        pinIconView.isHidden = !isPinned

        brandLogoView.image = PierBrandLogo.image(forAgent: session.agent, size: 18)
        titleLabel.text = session.displayTitle

        if session.activity?.isWaitingApproval == true {
            statusLabel.text = "● 等待审批"
            statusLabel.textColor = PierTheme.approvalAmber
        } else if session.activity?.isWaitingInput == true {
            statusLabel.text = "● 等待输入"
            statusLabel.textColor = PierTheme.approvalAmber
        } else {
            let elapsed = PierDateFormatter.elapsedString(since: session.activity?.since)
            statusLabel.text = elapsed.isEmpty ? "● 进行中" : "● \(elapsed)"
            statusLabel.textColor = PierTheme.accent
        }

        let brand = PierTheme.brandLabel(for: session.agent)
        let loc = session.shortPath.isEmpty ? session.deviceDisplayName : session.shortPath
        subLabel.text = "\(brand) · \(loc)"
    }
}

/// Antigravity-style 2×2 pulsing four-dot indicator (`11×11pt`) for running sessions.
final class RunningFourDotsView: UIView {
    private static let animKey = "pierFourDotsWave"
    private static let period: CFTimeInterval = 1.2

    private var dotLayers: [CALayer] = []
    private var isRunningState = false
    private var isAttentionState = false

    override var intrinsicContentSize: CGSize { CGSize(width: 11, height: 11) }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isUserInteractionEnabled = false
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
        dotLayers = (0..<4).map { _ in
            let dl = CALayer()
            dl.cornerRadius = 2.0
            layer.addSublayer(dl)
            return dl
        }
        updateDotColors()
        layoutDotFrames()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func layoutDotFrames() {
        let ox = max(0, (bounds.width - 11.0) * 0.5)
        let oy = max(0, (bounds.height - 11.0) * 0.5)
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
        let uiColor = (isAttentionState ? PierTheme.approvalAmber : PierTheme.textPrimary).resolvedColor(with: traitCollection)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for dl in dotLayers {
            dl.backgroundColor = uiColor.cgColor
        }
        CATransaction.commit()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        updateDotColors()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        syncAnimations()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layoutDotFrames()
        syncAnimations()
    }

    func configure(isRunning: Bool, needsAttention: Bool) {
        let changed = (isAttentionState != needsAttention)
        isRunningState = isRunning
        isAttentionState = needsAttention
        isHidden = !isRunning
        if changed { updateDotColors() }
        syncAnimations()
    }

    private func syncAnimations() {
        if !isRunningState || isHidden || window == nil {
            for dl in dotLayers { dl.removeAnimation(forKey: Self.animKey) }
            return
        }
        if dotLayers.first?.animation(forKey: Self.animKey) != nil { return }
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

/// Crystal-clean content row (unified for idle & live sessions: no emphasized box, 2×2 four-dot pulse left of pin).
final class SessionCardCell: UITableViewCell {
    static let reuseId = "SessionCardCell"

    private let brandLogoView = UIImageView()
    private let unreadDot = UIView()
    private let runningDotsView = RunningFourDotsView()
    private let pinIconView = UIImageView()
    private let titleLabel = UILabel()
    private let timeLabel = UILabel()
    private let previewLabel = UILabel()
    private let agentLabel = UILabel()
    private let pathLabel = UILabel()
    private let separator = UIView()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        setupUI()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func setupUI() {
        backgroundColor = .clear
        contentView.backgroundColor = .clear
        selectionStyle = .none

        brandLogoView.contentMode = .scaleAspectFit
        brandLogoView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(brandLogoView)

        unreadDot.backgroundColor = PierTheme.accent
        unreadDot.layer.cornerRadius = 3.5
        unreadDot.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.font = .systemFont(ofSize: 15.5, weight: .semibold)
        titleLabel.textColor = PierTheme.textPrimary
        titleLabel.numberOfLines = 1
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        timeLabel.font = .systemFont(ofSize: 12, weight: .regular)
        timeLabel.textColor = PierTheme.textTertiary
        timeLabel.setContentHuggingPriority(.required, for: .horizontal)
        timeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        pinIconView.image = UIImage(systemName: "pin.fill")
        pinIconView.tintColor = PierTheme.accent
        pinIconView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        pinIconView.setContentHuggingPriority(.required, for: .horizontal)
        pinIconView.setContentCompressionResistancePriority(.required, for: .horizontal)
        pinIconView.isHidden = true

        runningDotsView.translatesAutoresizingMaskIntoConstraints = false
        runningDotsView.isHidden = true

        // Running 2×2 four-dot animation sits directly to the LEFT of pinIconView!
        let topRow = UIStackView(arrangedSubviews: [titleLabel, unreadDot, runningDotsView, timeLabel, pinIconView])
        topRow.axis = .horizontal
        topRow.alignment = .center
        topRow.spacing = 7

        previewLabel.font = .systemFont(ofSize: 13.5, weight: .regular)
        previewLabel.textColor = PierTheme.textSecondary
        previewLabel.numberOfLines = 1

        agentLabel.font = .systemFont(ofSize: 12, weight: .medium)
        agentLabel.setContentHuggingPriority(.required, for: .horizontal)

        pathLabel.font = .monospacedSystemFont(ofSize: 11.5, weight: .regular)
        pathLabel.textColor = PierTheme.textTertiary
        pathLabel.lineBreakMode = .byTruncatingMiddle

        let metaRow = UIStackView(arrangedSubviews: [agentLabel, pathLabel, UIView()])
        metaRow.axis = .horizontal
        metaRow.alignment = .center
        metaRow.spacing = 8

        let stack = UIStackView(arrangedSubviews: [topRow, previewLabel, metaRow])
        stack.axis = .vertical
        stack.spacing = 3.5
        stack.setCustomSpacing(4.5, after: previewLabel)
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)

        separator.backgroundColor = PierTheme.hairlineSeparator
        separator.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(separator)

        NSLayoutConstraint.activate([
            brandLogoView.widthAnchor.constraint(equalToConstant: 19),
            brandLogoView.heightAnchor.constraint(equalToConstant: 19),
            brandLogoView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            brandLogoView.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),

            unreadDot.widthAnchor.constraint(equalToConstant: 7),
            unreadDot.heightAnchor.constraint(equalToConstant: 7),
            runningDotsView.widthAnchor.constraint(equalToConstant: 11),
            runningDotsView.heightAnchor.constraint(equalToConstant: 11),

            stack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 10),
            stack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -10),
            stack.leadingAnchor.constraint(equalTo: brandLogoView.trailingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),

            separator.heightAnchor.constraint(equalToConstant: 0.5),
            separator.leadingAnchor.constraint(equalTo: stack.leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
            separator.bottomAnchor.constraint(equalTo: contentView.bottomAnchor)
        ])
    }

    override func setHighlighted(_ highlighted: Bool, animated: Bool) {
        super.setHighlighted(highlighted, animated: animated)
        contentView.backgroundColor = highlighted ? PierTheme.chipFill : .clear
    }

    func configure(session: PierSession, isLive: Bool = false, isUnread: Bool, isPinned: Bool = false, hideSeparator: Bool = false) {
        let brandColor = PierTheme.brandColor(for: session.agent)
        brandLogoView.image = PierBrandLogo.image(forAgent: session.agent, size: 19)
        unreadDot.isHidden = !isUnread || isLive
        runningDotsView.configure(isRunning: isLive, needsAttention: session.activity?.needsAttention == true)
        timeLabel.isHidden = isLive
        pinIconView.isHidden = !isPinned

        titleLabel.text = session.displayTitle
        timeLabel.text = isLive ? nil : PierDateFormatter.relativeString(from: session.displayTimestamp)

        if let preview = session.realPreview {
            previewLabel.text = preview
            previewLabel.textColor = PierTheme.textSecondary
            previewLabel.isHidden = false
        } else {
            previewLabel.text = nil
            previewLabel.isHidden = true
        }

        agentLabel.text = PierTheme.brandLabel(for: session.agent)
        agentLabel.textColor = brandColor

        if session.activity?.isWaitingApproval == true {
            pathLabel.font = .systemFont(ofSize: 12, weight: .medium)
            pathLabel.textColor = PierTheme.approvalAmber
            pathLabel.lineBreakMode = .byTruncatingTail
            pathLabel.text = "等待审批"
        } else if session.activity?.isWaitingInput == true {
            pathLabel.font = .systemFont(ofSize: 12, weight: .medium)
            pathLabel.textColor = PierTheme.approvalAmber
            pathLabel.lineBreakMode = .byTruncatingTail
            pathLabel.text = "等待输入"
        } else if isLive,
                  let focusText = session.activity?.focus?.text?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !focusText.isEmpty {
            pathLabel.font = .systemFont(ofSize: 12, weight: .regular)
            pathLabel.textColor = PierTheme.textSecondary
            pathLabel.lineBreakMode = .byTruncatingTail
            pathLabel.text = focusText
        } else if isLive,
                  let waitSummary = session.activity?.waitingSummary,
                  !waitSummary.isEmpty {
            pathLabel.font = .systemFont(ofSize: 12, weight: .regular)
            pathLabel.textColor = PierTheme.textSecondary
            pathLabel.lineBreakMode = .byTruncatingTail
            pathLabel.text = waitSummary
        } else {
            pathLabel.font = .monospacedSystemFont(ofSize: 11.5, weight: .regular)
            pathLabel.textColor = PierTheme.textTertiary
            pathLabel.lineBreakMode = .byTruncatingMiddle
            pathLabel.text = session.shortPath.isEmpty ? session.deviceDisplayName : session.shortPath
        }
        separator.isHidden = hideSeparator
    }
}
