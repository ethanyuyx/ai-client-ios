import UIKit

/// True iOS 26/27 Liquid Glass surface powered by `UIGlassEffect` (zero legacy fog blur).
final class GlassCardView: UIView {
    enum Style {
        case standard
        case clear
        case elevated
        case tintedBlue
        case warning
        case danger
        case subtle
    }

    private var style: Style
    private let interactive: Bool
    private let effectView: UIVisualEffectView

    var glassContentView: UIView { effectView.contentView }

    init(style: Style = .standard, cornerRadius: CGFloat = 18, interactive: Bool = false) {
        self.style = style
        self.interactive = interactive
        self.effectView = UIVisualEffectView(effect: nil)
        super.init(frame: .zero)
        backgroundColor = .clear
        effectView.layer.cornerRadius = cornerRadius
        effectView.layer.cornerCurve = .continuous
        effectView.clipsToBounds = true
        effectView.translatesAutoresizingMaskIntoConstraints = false
        super.addSubview(effectView)
        NSLayoutConstraint.activate([
            effectView.topAnchor.constraint(equalTo: topAnchor),
            effectView.bottomAnchor.constraint(equalTo: bottomAnchor),
            effectView.leadingAnchor.constraint(equalTo: leadingAnchor),
            effectView.trailingAnchor.constraint(equalTo: trailingAnchor)
        ])
        applyGlass()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setStyle(_ newStyle: Style) {
        guard style != newStyle else { return }
        style = newStyle
        applyGlass()
    }

    /// Redirect subviews safely into `effectView.contentView` so Liquid Glass never clips or breaks.
    override func addSubview(_ view: UIView) {
        if view === effectView {
            super.addSubview(view)
        } else {
            effectView.contentView.addSubview(view)
        }
    }

    func setCornerRadius(_ radius: CGFloat) {
        effectView.layer.cornerRadius = radius
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        applyGlass()
    }

    private func applyGlass() {
        let glassStyle: UIGlassEffect.Style
        let tint: UIColor?

        switch style {
        case .clear:
            glassStyle = .clear
            tint = nil
        case .standard, .subtle:
            glassStyle = .regular
            tint = nil
        case .elevated:
            glassStyle = .regular
            tint = nil
        case .tintedBlue:
            glassStyle = .regular
            tint = PierTheme.glassBlueTint
        case .warning:
            glassStyle = .regular
            tint = PierTheme.glassAmberTint
        case .danger:
            glassStyle = .regular
            tint = PierTheme.glassRedTint
        }

        let effect = UIGlassEffect(style: glassStyle)
        effect.isInteractive = interactive
        effect.tintColor = tint
        effectView.effect = effect
    }
}

final class PierChipLabel: UILabel {
    var contentInsets = UIEdgeInsets(top: 3, left: 8, bottom: 3, right: 8)

    override init(frame: CGRect) {
        super.init(frame: frame)
        font = .systemFont(ofSize: 11.5, weight: .semibold)
        layer.cornerRadius = 8
        layer.cornerCurve = .continuous
        clipsToBounds = true
        textAlignment = .center
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func drawText(in rect: CGRect) {
        super.drawText(in: rect.inset(by: contentInsets))
    }

    override var intrinsicContentSize: CGSize {
        let s = super.intrinsicContentSize
        return CGSize(
            width: s.width + contentInsets.left + contentInsets.right,
            height: s.height + contentInsets.top + contentInsets.bottom
        )
    }

    func configure(text: String, textColor: UIColor, backgroundColor: UIColor) {
        self.text = text
        self.textColor = textColor
        self.backgroundColor = backgroundColor
    }
}

final class PierEmptyStateView: UIView {
    private let card = GlassCardView(style: .standard, cornerRadius: 24)
    private let iconView = UIImageView()
    private let titleLabel = UILabel()
    private let messageLabel = UILabel()
    private let actionButton = UIButton(type: .system)
    private var actionHandler: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        setupUI()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func setupUI() {
        addSubview(card)
        card.translatesAutoresizingMaskIntoConstraints = false

        iconView.contentMode = .scaleAspectFit
        iconView.tintColor = PierTheme.accent
        iconView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 30, weight: .medium)

        titleLabel.font = .systemFont(ofSize: 17, weight: .semibold)
        titleLabel.textColor = PierTheme.textPrimary
        titleLabel.textAlignment = .center
        titleLabel.numberOfLines = 0

        messageLabel.font = .systemFont(ofSize: 13.5, weight: .regular)
        messageLabel.textColor = PierTheme.textSecondary
        messageLabel.textAlignment = .center
        messageLabel.numberOfLines = 0

        var cfg = UIButton.Configuration.prominentGlass()
        cfg.baseBackgroundColor = PierTheme.accent
        cfg.baseForegroundColor = .white
        cfg.cornerStyle = .capsule
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 20, bottom: 10, trailing: 20)
        actionButton.configuration = cfg
        actionButton.addTarget(self, action: #selector(didTapAction), for: .touchUpInside)

        let stack = UIStackView(arrangedSubviews: [iconView, titleLabel, messageLabel, actionButton])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 10
        stack.setCustomSpacing(16, after: messageLabel)
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)

        NSLayoutConstraint.activate([
            card.centerYAnchor.constraint(equalTo: centerYAnchor, constant: -24),
            card.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 28),
            card.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -28),

            stack.topAnchor.constraint(equalTo: card.glassContentView.topAnchor, constant: 26),
            stack.bottomAnchor.constraint(equalTo: card.glassContentView.bottomAnchor, constant: -24),
            stack.leadingAnchor.constraint(equalTo: card.glassContentView.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: card.glassContentView.trailingAnchor, constant: -20)
        ])
    }

    func configure(
        symbol: String,
        title: String,
        message: String,
        buttonTitle: String? = nil,
        onAction: (() -> Void)? = nil
    ) {
        iconView.image = UIImage(systemName: symbol)
        titleLabel.text = title
        messageLabel.text = message
        actionHandler = onAction
        if let bt = buttonTitle {
            var cfg = actionButton.configuration
            cfg?.title = bt
            actionButton.configuration = cfg
            actionButton.isHidden = false
        } else {
            actionButton.isHidden = true
        }
    }

    @objc private func didTapAction() {
        actionHandler?()
    }
}
