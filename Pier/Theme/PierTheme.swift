import UIKit

extension PierAppearanceMode {
    var interfaceStyle: UIUserInterfaceStyle {
        switch self {
        case .system: return .unspecified
        case .light: return .light
        case .dark: return .dark
        }
    }
}

enum PierTheme {
    private static func dynamic(light: UIColor, dark: UIColor) -> UIColor {
        UIColor { traits in
            traits.userInterfaceStyle == .dark ? dark : light
        }
    }

    // MARK: - Pure OLED Black Canvas (Dark) / Clean White (Light) — Zero Gradients
    static let canvasBase = dynamic(
        light: UIColor.systemBackground,
        dark: UIColor.black
    )
    static let imessageBlue = UIColor.systemBlue

    static let hairlineSeparator = dynamic(
        light: UIColor(white: 0.0, alpha: 0.10),
        dark: UIColor(white: 1.0, alpha: 0.12)
    )
    static let cardElevatedFill = dynamic(
        light: UIColor.secondarySystemBackground,
        dark: UIColor(white: 0.11, alpha: 1.0)
    )
    static let chipFill = dynamic(
        light: UIColor(white: 0.0, alpha: 0.06),
        dark: UIColor(white: 1.0, alpha: 0.10)
    )
    static let codeBlockFill = dynamic(
        light: UIColor(white: 0.95, alpha: 1.0),
        dark: UIColor(white: 0.09, alpha: 1.0)
    )
    static let inlineCodeFill = dynamic(
        light: UIColor(red: 0.14, green: 0.45, blue: 0.92, alpha: 0.09),
        dark: UIColor(red: 0.30, green: 0.62, blue: 1.0, alpha: 0.15)
    )
    static let inlineCodeBorder = dynamic(
        light: UIColor(red: 0.14, green: 0.45, blue: 0.92, alpha: 0.16),
        dark: UIColor(red: 0.45, green: 0.74, blue: 1.0, alpha: 0.22)
    )
    static let inlineCodeText = dynamic(
        light: UIColor(red: 0.05, green: 0.35, blue: 0.78, alpha: 1.0),
        dark: UIColor(red: 0.48, green: 0.76, blue: 1.0, alpha: 1.0)
    )

    // MARK: - Text (High Contrast over Clear Glass)
    static let textPrimary = dynamic(
        light: UIColor(red: 0.06, green: 0.08, blue: 0.12, alpha: 1),
        dark: UIColor(white: 1.0, alpha: 0.96)
    )
    static let textSecondary = dynamic(
        light: UIColor(red: 0.34, green: 0.38, blue: 0.45, alpha: 1),
        dark: UIColor(white: 1.0, alpha: 0.64)
    )
    static let textTertiary = dynamic(
        light: UIColor(red: 0.52, green: 0.56, blue: 0.63, alpha: 1),
        dark: UIColor(white: 1.0, alpha: 0.44)
    )

    // MARK: - Accent & Brand Colors (Restrained)
    static let accent = dynamic(
        light: UIColor(red: 0.22, green: 0.45, blue: 0.82, alpha: 1),
        dark: UIColor(red: 0.42, green: 0.66, blue: 0.98, alpha: 1)
    )
    static let accentSoft = dynamic(
        light: UIColor(red: 0.22, green: 0.45, blue: 0.82, alpha: 0.14),
        dark: UIColor(red: 0.38, green: 0.64, blue: 0.98, alpha: 0.22)
    )
    static let glassBlueTint = dynamic(
        light: UIColor(red: 0.22, green: 0.48, blue: 0.88, alpha: 0.14),
        dark: UIColor(red: 0.24, green: 0.50, blue: 0.94, alpha: 0.24)
    )
    static let glassAmberTint = dynamic(
        light: UIColor(red: 0.85, green: 0.48, blue: 0.04, alpha: 0.14),
        dark: UIColor(red: 0.92, green: 0.56, blue: 0.08, alpha: 0.22)
    )
    static let glassRedTint = dynamic(
        light: UIColor(red: 0.86, green: 0.22, blue: 0.22, alpha: 0.13),
        dark: UIColor(red: 0.94, green: 0.30, blue: 0.30, alpha: 0.22)
    )

    static let claudeOrange = dynamic(
        light: UIColor(red: 0.82, green: 0.41, blue: 0.27, alpha: 1),
        dark: UIColor(red: 0.95, green: 0.57, blue: 0.42, alpha: 1)
    )
    static let codexGreen = dynamic(
        light: UIColor(red: 0.07, green: 0.55, blue: 0.42, alpha: 1),
        dark: UIColor(red: 0.25, green: 0.84, blue: 0.66, alpha: 1)
    )
    static let geminiBlue = dynamic(
        light: UIColor(red: 0.18, green: 0.45, blue: 0.90, alpha: 1),
        dark: UIColor(red: 0.46, green: 0.70, blue: 1.0, alpha: 1)
    )
    static let approvalAmber = dynamic(
        light: UIColor(red: 0.78, green: 0.39, blue: 0.04, alpha: 1),
        dark: UIColor(red: 0.99, green: 0.72, blue: 0.28, alpha: 1)
    )
    static let dangerRed = dynamic(
        light: UIColor(red: 0.84, green: 0.22, blue: 0.22, alpha: 1),
        dark: UIColor(red: 0.98, green: 0.46, blue: 0.46, alpha: 1)
    )

    static func brandColor(for agent: String?) -> UIColor {
        let lower = (agent ?? "").lowercased()
        if lower.contains("claude") { return claudeOrange }
        if lower.contains("codex") || lower.contains("openai") { return codexGreen }
        if lower.contains("agy") || lower.contains("gemini") || lower.contains("antigravity") { return geminiBlue }
        return accent
    }

    static func brandLabel(for agent: String?) -> String {
        PierBrandNames.label(for: agent)
    }

    static func applyNavigationBarAppearance() {
        // Keep iOS 26/27 native Liquid Glass navigation bars intact (no legacy UIBlurEffect override!)
        let bar = UINavigationBar.appearance()
        bar.tintColor = accent
    }
}

/// Pure flat OLED-black (dark) / clean white (light) backdrop — zero gradients.
final class PierBackdropView: UIView {
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = PierTheme.canvasBase
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}
