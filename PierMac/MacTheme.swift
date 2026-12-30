import AppKit

enum MacChatWidthPreset: String, CaseIterable {
    case standard = "standard"
    case wide = "wide"
    case full = "full"

    var displayName: String {
        switch self {
        case .standard: return "标准宽度"
        case .wide: return "宽屏宽度"
        case .full: return "自适应全宽"
        }
    }

    var shortLabel: String {
        switch self {
        case .standard: return "标准"
        case .wide: return "宽屏"
        case .full: return "全宽"
        }
    }

    var maxPoints: CGFloat {
        switch self {
        case .standard: return 780
        case .wide: return 1060
        case .full: return 100_000
        }
    }
}

/// 1:1 AppKit port of `Pier/Theme/PierTheme.swift` + `Pier/Components/BrandLogo.swift`.
enum MacTheme {
    private static let widthPresetKey = "pier.mac.chatWidthPreset.v1"

    static var widthPreset: MacChatWidthPreset {
        get {
            let raw = UserDefaults.standard.string(forKey: widthPresetKey) ?? ""
            return MacChatWidthPreset(rawValue: raw) ?? .standard
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: widthPresetKey)
            MacMarkdownRenderer.clearHeightCache()
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .pierChatWidthDidChange, object: nil)
            }
        }
    }

    static var maxChatColumnWidth: CGFloat { widthPreset.maxPoints }
    static let headerBarHeight: CGFloat = 44

    private static func dynamic(name: String, light: NSColor, dark: NSColor) -> NSColor {
        NSColor(name: NSColor.Name(name)) { appearance in
            let match = appearance.bestMatch(from: [.darkAqua, .vibrantDark, .aqua, .vibrantLight])
            let isDark = (match == .darkAqua || match == .vibrantDark)
            return isDark ? dark : light
        }
    }

    // MARK: - Exact `PierTheme.swift` Color Values

    static let canvasBase = dynamic(
        name: "pier.ios.canvasBase",
        light: NSColor.windowBackgroundColor,
        dark: NSColor(calibratedWhite: 0.04, alpha: 1.0)
    )
    static let sidebarFill = dynamic(
        name: "pier.ios.sidebarFill",
        light: NSColor(calibratedRed: 0.965, green: 0.968, blue: 0.975, alpha: 1.0),
        dark: NSColor(calibratedWhite: 0.07, alpha: 1.0)
    )
    static let panelFill = dynamic(
        name: "pier.ios.panelFill",
        light: NSColor(calibratedRed: 0.975, green: 0.977, blue: 0.982, alpha: 1.0),
        dark: NSColor(calibratedWhite: 0.06, alpha: 1.0)
    )
    static let imessageBlue = NSColor.systemBlue

    static let hairlineSeparator = dynamic(
        name: "pier.ios.hairlineSeparator",
        light: NSColor(calibratedWhite: 0.0, alpha: 0.10),
        dark: NSColor(calibratedWhite: 1.0, alpha: 0.12)
    )
    static let cardElevatedFill = dynamic(
        name: "pier.ios.cardElevatedFill",
        light: NSColor(calibratedWhite: 0.955, alpha: 1.0),
        dark: NSColor(calibratedWhite: 0.11, alpha: 1.0)
    )
    static let chipFill = dynamic(
        name: "pier.ios.chipFill",
        light: NSColor(calibratedWhite: 0.0, alpha: 0.06),
        dark: NSColor(calibratedWhite: 1.0, alpha: 0.10)
    )
    static let selectedRowFill = dynamic(
        name: "pier.ios.selectedRowFill",
        light: NSColor(calibratedRed: 0.22, green: 0.45, blue: 0.82, alpha: 0.12),
        dark: NSColor(calibratedWhite: 1.0, alpha: 0.10)
    )
    static let codeBlockFill = dynamic(
        name: "pier.ios.codeBlockFill",
        light: NSColor(calibratedWhite: 0.95, alpha: 1.0),
        dark: NSColor(calibratedWhite: 0.09, alpha: 1.0)
    )
    static let inlineCodeFill = dynamic(
        name: "pier.ios.inlineCodeFill",
        light: NSColor(calibratedRed: 0.14, green: 0.45, blue: 0.92, alpha: 0.09),
        dark: NSColor(calibratedRed: 0.30, green: 0.62, blue: 1.0, alpha: 0.15)
    )
    static let inlineCodeBorder = dynamic(
        name: "pier.ios.inlineCodeBorder",
        light: NSColor(calibratedRed: 0.14, green: 0.45, blue: 0.92, alpha: 0.16),
        dark: NSColor(calibratedRed: 0.45, green: 0.74, blue: 1.0, alpha: 0.22)
    )
    static let inlineCodeText = dynamic(
        name: "pier.ios.inlineCodeText",
        light: NSColor(calibratedRed: 0.05, green: 0.35, blue: 0.78, alpha: 1.0),
        dark: NSColor(calibratedRed: 0.48, green: 0.76, blue: 1.0, alpha: 1.0)
    )

    static let textPrimary = dynamic(
        name: "pier.ios.textPrimary",
        light: NSColor(calibratedRed: 0.06, green: 0.08, blue: 0.12, alpha: 1.0),
        dark: NSColor(calibratedWhite: 1.0, alpha: 0.96)
    )
    static let textSecondary = dynamic(
        name: "pier.ios.textSecondary",
        light: NSColor(calibratedRed: 0.34, green: 0.38, blue: 0.45, alpha: 1.0),
        dark: NSColor(calibratedWhite: 1.0, alpha: 0.64)
    )
    static let textTertiary = dynamic(
        name: "pier.ios.textTertiary",
        light: NSColor(calibratedRed: 0.52, green: 0.56, blue: 0.63, alpha: 1.0),
        dark: NSColor(calibratedWhite: 1.0, alpha: 0.44)
    )

    static let accent = dynamic(
        name: "pier.ios.accent",
        light: NSColor(calibratedRed: 0.22, green: 0.45, blue: 0.82, alpha: 1.0),
        dark: NSColor(calibratedRed: 0.42, green: 0.66, blue: 0.98, alpha: 1.0)
    )
    static let linkBlue = accent
    static let accentSoft = dynamic(
        name: "pier.ios.accentSoft",
        light: NSColor(calibratedRed: 0.22, green: 0.45, blue: 0.82, alpha: 0.14),
        dark: NSColor(calibratedRed: 0.38, green: 0.64, blue: 0.98, alpha: 0.22)
    )
    static let glassBlueTint = dynamic(
        name: "pier.ios.glassBlueTint",
        light: NSColor(calibratedRed: 0.22, green: 0.48, blue: 0.88, alpha: 0.12),
        dark: NSColor(calibratedRed: 0.24, green: 0.50, blue: 0.94, alpha: 0.20)
    )
    static let glassAmberTint = dynamic(
        name: "pier.ios.glassAmberTint",
        light: NSColor(calibratedRed: 0.85, green: 0.48, blue: 0.04, alpha: 0.13),
        dark: NSColor(calibratedRed: 0.92, green: 0.56, blue: 0.08, alpha: 0.20)
    )
    static let glassRedTint = dynamic(
        name: "pier.ios.glassRedTint",
        light: NSColor(calibratedRed: 0.86, green: 0.22, blue: 0.22, alpha: 0.12),
        dark: NSColor(calibratedRed: 0.94, green: 0.30, blue: 0.30, alpha: 0.20)
    )

    static let claudeOrange = dynamic(
        name: "pier.ios.claudeOrange",
        light: NSColor(calibratedRed: 0.82, green: 0.41, blue: 0.27, alpha: 1.0),
        dark: NSColor(calibratedRed: 0.95, green: 0.57, blue: 0.42, alpha: 1.0)
    )
    static let codexGreen = dynamic(
        name: "pier.ios.codexGreen",
        light: NSColor(calibratedRed: 0.07, green: 0.55, blue: 0.42, alpha: 1.0),
        dark: NSColor(calibratedRed: 0.25, green: 0.84, blue: 0.66, alpha: 1.0)
    )
    static let geminiBlue = dynamic(
        name: "pier.ios.geminiBlue",
        light: NSColor(calibratedRed: 0.18, green: 0.45, blue: 0.90, alpha: 1.0),
        dark: NSColor(calibratedRed: 0.46, green: 0.70, blue: 1.0, alpha: 1.0)
    )
    static let approvalAmber = dynamic(
        name: "pier.ios.approvalAmber",
        light: NSColor(calibratedRed: 0.78, green: 0.39, blue: 0.04, alpha: 1.0),
        dark: NSColor(calibratedRed: 0.99, green: 0.72, blue: 0.28, alpha: 1.0)
    )
    static let dangerRed = dynamic(
        name: "pier.ios.dangerRed",
        light: NSColor(calibratedRed: 0.84, green: 0.22, blue: 0.22, alpha: 1.0),
        dark: NSColor(calibratedRed: 0.98, green: 0.46, blue: 0.46, alpha: 1.0)
    )

    static func brandColor(for agent: String?) -> NSColor {
        let lower = (agent ?? "").lowercased()
        if lower.contains("claude") { return claudeOrange }
        if lower.contains("codex") || lower.contains("openai") { return codexGreen }
        if lower.contains("agy") || lower.contains("gemini") || lower.contains("antigravity") { return geminiBlue }
        return accent
    }

    static func chatColumnFrame(in totalWidth: CGFloat, minSidePadding: CGFloat = 22) -> (x: CGFloat, width: CGFloat) {
        let avail = max(200, totalWidth - minSidePadding * 2)
        let colW = min(avail, maxChatColumnWidth)
        let colX = floor((totalWidth - colW) * 0.5)
        return (max(minSidePadding, colX), colW)
    }

    static func applyAppearance(_ mode: PierAppearanceMode) {
        switch mode {
        case .system:
            NSApp.appearance = nil
        case .light:
            NSApp.appearance = NSAppearance(named: .aqua)
        case .dark:
            NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }
}

// MARK: - 1:1 Port of `Pier/Components/BrandLogo.swift`

enum MacBrandLogo {
    private static let cache = NSCache<NSString, NSImage>()

    static func image(forAgent agent: String?, size: CGFloat = 18) -> NSImage? {
        let lower = (agent ?? "").lowercased()
        let assetName: String
        if lower.contains("claude") {
            assetName = "brand_claude"
        } else if lower.contains("codex") || lower.contains("openai") {
            assetName = "brand_codex"
        } else if lower.contains("agy") || lower.contains("antigravity") {
            assetName = "brand_antigravity"
        } else if lower.contains("gemini") {
            assetName = "brand_gemini"
        } else if lower.contains("workflow") {
            assetName = "brand_workflow"
        } else {
            assetName = "brand_antigravity"
        }
        return rendered(named: assetName, size: size)
    }

    static func image(
        forModel modelId: String?,
        displayName: String? = nil,
        fallbackAgent: String? = nil,
        size: CGFloat = 16
    ) -> NSImage? {
        if let asset = matchModelAsset(modelId) {
            return rendered(named: asset, size: size)
        }
        if let asset = matchModelAsset(displayName) {
            return rendered(named: asset, size: size)
        }
        return image(forAgent: fallbackAgent, size: size)
    }

    static func image(forProvider providerId: String?, fallbackAgent: String? = nil, size: CGFloat = 16) -> NSImage? {
        let lower = (providerId ?? "").lowercased()
        if lower.contains("coding-plan") || lower.contains("ark") || lower.contains("volc") {
            return rendered(named: "brand_ark", size: size)
        }
        if lower.contains("deepseek") { return rendered(named: "brand_deepseek", size: size) }
        if lower.contains("kimi") || lower.contains("moonshot") { return rendered(named: "brand_kimi", size: size) }
        if lower.contains("zhipu") || lower.contains("glm") { return rendered(named: "brand_glm", size: size) }
        if lower.contains("doubao") { return rendered(named: "brand_doubao", size: size) }
        if lower.contains("claude") { return rendered(named: "brand_claude", size: size) }
        if lower.contains("codex") || lower.contains("openai") { return rendered(named: "brand_codex", size: size) }
        return image(forAgent: fallbackAgent, size: size)
    }

    private static func matchModelAsset(_ raw: String?) -> String? {
        let lower = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty else { return nil }
        if lower.contains("deepseek") || lower.contains("dpsk") { return "brand_deepseek" }
        if lower.contains("kimi") || lower.contains("moonshot") { return "brand_kimi" }
        if lower.contains("glm") || lower.contains("chatglm") || lower.contains("zhipu") || lower.contains("z.ai") { return "brand_glm" }
        if lower.contains("doubao") { return "brand_doubao" }
        if lower.contains("ark") || lower.contains("volc") { return "brand_ark" }
        if lower.contains("minimax") { return "brand_minimax" }
        if lower.contains("qwen") { return "brand_qwen" }
        if lower.contains("gemini") { return "brand_gemini" }
        if lower.contains("agy") || lower.contains("antigravity") { return "brand_antigravity" }
        if lower.contains("gpt") || lower.contains("o1") || lower.contains("o3") || lower.contains("o4") {
            return "brand_openai"
        }
        if lower.contains("claude") || lower.contains("opus") || lower.contains("sonnet") || lower.contains("haiku") { return "brand_claude" }
        if lower.contains("codex") { return "brand_codex" }
        return nil
    }

    private static func rendered(named assetName: String, size: CGFloat) -> NSImage? {
        let key = "\(assetName)|\(Int(size * 2))" as NSString
        if let hit = cache.object(forKey: key) {
            return hit
        }
        if let raw = NSImage(named: NSImage.Name(assetName)) {
            let copied = (raw.copy() as? NSImage) ?? raw
            copied.size = NSSize(width: size, height: size)
            cache.setObject(copied, forKey: key)
            return copied
        }
        return NSImage(systemSymbolName: "sparkles", accessibilityDescription: nil)
    }
}

// MARK: - Common Pure AppKit Utility Views

class MacThemedView: NSView {
    var backgroundFillColor: NSColor? {
        didSet { needsDisplay = true }
    }
    var borderStrokeColor: NSColor? {
        didSet { needsDisplay = true }
    }
    var cornerRadiusValue: CGFloat = 0 {
        didSet { needsDisplay = true }
    }
    var borderWidthValue: CGFloat = 0 {
        didSet { needsDisplay = true }
    }

    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func updateLayer() {
        guard let layer else { return }
        layer.cornerRadius = cornerRadiusValue
        if #available(macOS 14.0, *) {
            layer.cornerCurve = .continuous
        }
        layer.backgroundColor = backgroundFillColor?.cgColor
        layer.borderWidth = borderWidthValue
        layer.borderColor = borderStrokeColor?.cgColor
    }
}

final class MacHairlineView: MacThemedView {
    init(vertical: Bool = false) {
        super.init(frame: .zero)
        backgroundFillColor = MacTheme.hairlineSeparator
        translatesAutoresizingMaskIntoConstraints = false
        if vertical {
            widthAnchor.constraint(equalToConstant: 0.5).isActive = true
        } else {
            heightAnchor.constraint(equalToConstant: 0.5).isActive = true
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

final class MacNestedScrollView: NSScrollView {
    var allowVerticalScroll: Bool = false

    override func scrollWheel(with event: NSEvent) {
        let absX = abs(event.scrollingDeltaX)
        let absY = abs(event.scrollingDeltaY)

        if !allowVerticalScroll {
            if absX > absY && hasHorizontalScroller {
                super.scrollWheel(with: event)
            } else {
                nextResponder?.scrollWheel(with: event)
            }
            return
        }

        guard let docView = documentView else {
            nextResponder?.scrollWheel(with: event)
            return
        }

        let docHeight = docView.bounds.height
        let visibleHeight = contentView.bounds.height
        if docHeight <= visibleHeight + 1 {
            nextResponder?.scrollWheel(with: event)
            return
        }

        let currentY = contentView.bounds.origin.y
        let maxY = max(0, docHeight - visibleHeight)
        let deltaY = event.scrollingDeltaY

        if (deltaY > 0 && currentY <= 0.5) || (deltaY < 0 && currentY >= maxY - 0.5) {
            nextResponder?.scrollWheel(with: event)
            return
        }

        super.scrollWheel(with: event)
    }
}

extension NSTextField {
    static func makeLabel(
        _ text: String = "",
        font: NSFont = .systemFont(ofSize: 13),
        color: NSColor = MacTheme.textPrimary,
        lines: Int = 1,
        selectable: Bool = false
    ) -> NSTextField {
        let lbl = NSTextField(labelWithString: text)
        lbl.font = font
        lbl.textColor = color
        lbl.maximumNumberOfLines = lines
        lbl.usesSingleLineMode = (lines == 1)
        lbl.lineBreakMode = (lines == 1) ? .byTruncatingTail : .byWordWrapping
        lbl.isSelectable = selectable
        lbl.allowsEditingTextAttributes = false
        lbl.backgroundColor = .clear
        lbl.isBezeled = false
        lbl.drawsBackground = false
        // Never allow label intrinsic width to block NSWindow / NSSplitView horizontal shrinking!
        lbl.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return lbl
    }

    var exactFittingWidth: CGFloat {
        let f = font ?? .systemFont(ofSize: 13)
        let rawW = (stringValue as NSString).size(withAttributes: [.font: f]).width
        return ceil(rawW) + 8
    }
}

// MARK: - Global Customizable Typography Engine (System Default + Custom Font Family e.g. Maple Mono NF CN + Live Font Scaling)

enum MacTypography {
    static let defaultBaseFontSize: CGFloat = 15.5
    static let minBaseFontSize: CGFloat = 12.0
    static let maxBaseFontSize: CGFloat = 22.0

    private static let familyKey = "pier.mac.fontFamily.v1"
    private static let sizeKey = "pier.mac.baseFontSize.v1"

    private(set) static var revision: Int = 1

    /// Empty string `""` means macOS System Default (`SF Pro` / `PingFang SC`).
    static var customFontFamily: String {
        get {
            let raw = UserDefaults.standard.string(forKey: familyKey) ?? ""
            return resolveInstalledFamily(raw) ?? ""
        }
        set {
            let resolved = resolveInstalledFamily(newValue) ?? ""
            UserDefaults.standard.set(resolved, forKey: familyKey)
            bumpRevisionAndNotify()
        }
    }

    static var baseFontSize: CGFloat {
        get {
            let saved = UserDefaults.standard.double(forKey: sizeKey)
            guard saved >= Double(minBaseFontSize) && saved <= Double(maxBaseFontSize) else {
                return defaultBaseFontSize
            }
            return CGFloat(saved)
        }
        set {
            let clamped = min(maxBaseFontSize, max(minBaseFontSize, (newValue * 2).rounded() / 2))
            UserDefaults.standard.set(Double(clamped), forKey: sizeKey)
            bumpRevisionAndNotify()
        }
    }

    static var bodyFontSize: CGFloat { baseFontSize }
    static var userMessageFontSize: CGFloat { baseFontSize + 0.5 }
    static var secondaryFontSize: CGFloat { max(12.0, baseFontSize - 1.5) }
    static var codeFontSize: CGFloat { max(11.5, baseFontSize - 2.0) }
    static var artifactFontSize: CGFloat { max(12.5, baseFontSize - 1.0) }

    static func stepZoom(delta: CGFloat) {
        baseFontSize = baseFontSize + delta
    }

    static func resetTypography(keepFamily: Bool = true) {
        if !keepFamily {
            UserDefaults.standard.set("", forKey: familyKey)
        }
        UserDefaults.standard.set(Double(defaultBaseFontSize), forKey: sizeKey)
        bumpRevisionAndNotify()
    }

    private static func bumpRevisionAndNotify() {
        revision &+= 1
        MacMarkdownRenderer.clearAllCaches()
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .pierTypographyDidChange, object: nil)
        }
    }

    /// Fuzzy-matches installed font family names (including aliasing "Maple Mono FN CN" <-> "Maple Mono NF CN").
    static func resolveInstalledFamily(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.lowercased() != "system" else { return nil }
        let families = NSFontManager.shared.availableFontFamilies
        if let exact = families.first(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            return exact
        }
        func normalize(_ s: String) -> String {
            s.lowercased()
                .replacingOccurrences(of: "fncn", with: "nfcn")
                .replacingOccurrences(of: "fn cn", with: "nf cn")
                .replacingOccurrences(of: " ", with: "")
                .replacingOccurrences(of: "-", with: "")
        }
        let targetNorm = normalize(trimmed)
        if let fuzzy = families.first(where: { normalize($0) == targetNorm }) {
            return fuzzy
        }
        if let partial = families.first(where: { normalize($0).contains(targetNorm) }) {
            return partial
        }
        return nil
    }

    static func curatedAndAllFontFamilies() -> (recommended: [String], others: [String]) {
        let all = NSFontManager.shared.availableFontFamilies.sorted()
        let preferredKeywords = [
            "maple mono", "jetbrains mono", "sf mono", "fira code", "cascadia",
            "menlo", "sarasa", "lxgw", "pingfang", "harmonyos", "source code"
        ]
        var rec: [String] = []
        var rest: [String] = []
        for fam in all {
            if fam.hasPrefix(".") { continue }
            let lower = fam.lowercased()
            if preferredKeywords.contains(where: { lower.contains($0) }) {
                rec.append(fam)
            } else {
                rest.append(fam)
            }
        }
        // Sort Maple Mono first among recommended
        rec.sort { a, b in
            let am = a.lowercased().contains("maple")
            let bm = b.lowercased().contains("maple")
            if am != bm { return am }
            return a < b
        }
        return (rec, rest)
    }

    static func font(size: CGFloat, weight: NSFont.Weight = .regular, italic: Bool = false) -> NSFont {
        let fam = customFontFamily
        guard !fam.isEmpty else {
            let sys = NSFont.systemFont(ofSize: size, weight: weight)
            return italic ? NSFontManager.shared.convert(sys, toHaveTrait: .italicFontMask) : sys
        }
        let appKitWeight: Int
        switch weight {
        case .ultraLight, .thin: appKitWeight = 2
        case .light: appKitWeight = 3
        case .regular: appKitWeight = 5
        case .medium: appKitWeight = 6
        case .semibold: appKitWeight = 8
        case .bold: appKitWeight = 9
        case .heavy, .black: appKitWeight = 11
        default: appKitWeight = 5
        }
        var traits: NSFontTraitMask = italic ? .italicFontMask : []
        if weight >= .bold { traits.insert(.boldFontMask) }
        if let resolved = NSFontManager.shared.font(withFamily: fam, traits: traits, weight: appKitWeight, size: size) {
            return resolved
        }
        let sys = NSFont.systemFont(ofSize: size, weight: weight)
        return italic ? NSFontManager.shared.convert(sys, toHaveTrait: .italicFontMask) : sys
    }

    static func monospacedDigitsFont(size: CGFloat, weight: NSFont.Weight = .regular) -> NSFont {
        let fam = customFontFamily
        if !fam.isEmpty {
            return font(size: size, weight: weight)
        }
        return NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
    }

    static func codeFont(size: CGFloat? = nil, weight: NSFont.Weight = .regular) -> NSFont {
        let pt = size ?? codeFontSize
        let fam = customFontFamily
        if !fam.isEmpty {
            return font(size: pt, weight: weight)
        }
        if weight >= .semibold {
            return NSFont(name: "Menlo-Bold", size: pt) ?? .monospacedSystemFont(ofSize: pt, weight: weight)
        }
        return NSFont(name: "Menlo-Regular", size: pt) ?? .monospacedSystemFont(ofSize: pt, weight: weight)
    }
}

// MARK: - 1:1 Antigravity App Immediate Text-Selection Floating Capsule (`Quote ⌘L | Side Question ⌘E`)

final class MacSelectionActionBar: NSObject {
    static let shared = MacSelectionActionBar()
    var canStartSideChatProvider: (() -> Bool)?

    private var panel: NSPanel?
    private weak var parentWindowRef: NSWindow?
    private weak var activeTextView: NSTextView?
    private var currentSelectedText: String = ""
    private var globalMouseMonitor: Any?

    var hasActiveSelection: Bool {
        if let tv = activeTextView, tv.window != nil, tv.selectedRange().length > 0 {
            return !currentSelectedText.isEmpty
        }
        return false
    }

    func showIfSelected(in textView: NSTextView) {
        guard let hostWin = textView.window else {
            dismiss()
            return
        }
        let range = textView.selectedRange()
        let ns = textView.string as NSString
        guard range.length > 0, range.location + range.length <= ns.length else {
            if activeTextView === textView { dismiss() }
            return
        }
        let selected = ns.substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !selected.isEmpty else {
            if activeTextView === textView { dismiss() }
            return
        }

        activeTextView = textView
        currentSelectedText = selected

        guard let lm = textView.layoutManager,
              let tc = textView.textContainer else { return }
        let glyphRange = lm.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        var lastLineRect = lm.boundingRect(forGlyphRange: glyphRange, in: tc)
        lm.enumerateLineFragments(forGlyphRange: glyphRange) { _, _, container, lineRange, _ in
            guard container === tc else { return }
            let sub = NSIntersectionRange(glyphRange, lineRange)
            if sub.length > 0 {
                lastLineRect = lm.boundingRect(forGlyphRange: sub, in: tc)
            }
        }
        lastLineRect.origin.x += textView.textContainerOrigin.x
        lastLineRect.origin.y += textView.textContainerOrigin.y

        let visibleRect = textView.visibleRect
        guard lastLineRect.intersects(visibleRect) || lm.boundingRect(forGlyphRange: glyphRange, in: tc).intersects(visibleRect) else {
            dismiss()
            return
        }

        let allowSideChat = canStartSideChatProvider?() ?? false
        let pillH: CGFloat = 32
        let pillW: CGFloat = allowSideChat ? 222 : 100

        let pill = buildCapsuleView(width: pillW, height: pillH, allowSideChat: allowSideChat)

        let p: NSPanel
        if let existing = panel {
            p = existing
        } else {
            let created = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: pillW, height: pillH),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            created.isOpaque = false
            created.backgroundColor = .clear
            created.hasShadow = true
            created.level = .floating
            created.hidesOnDeactivate = true
            created.becomesKeyOnlyIfNeeded = true
            panel = created
            p = created
        }

        p.contentView = pill

        // Convert `lastLineRect` (in flipped NSTextView coords) to screen coordinates:
        // Place cleanly at the bottom-right of the selection (matching Antigravity App screenshot 1:1!)
        let anchorInView = NSPoint(
            x: min(max(12, lastLineRect.maxX - 24), max(12, textView.bounds.width - pillW)),
            y: lastLineRect.maxY + 6
        )
        let anchorInWin = textView.convert(anchorInView, to: nil)
        let anchorOnScreen = hostWin.convertPoint(toScreen: anchorInWin)
        let winScreenFrame = hostWin.frame

        var screenX = min(max(winScreenFrame.minX + 12, anchorOnScreen.x), winScreenFrame.maxX - pillW - 12)
        var screenY = anchorOnScreen.y - pillH
        if screenY < winScreenFrame.minY + 72 {
            // Near bottom composer: place directly above the first selected line
            let topInView = NSPoint(x: anchorInView.x, y: max(0, lastLineRect.minY - 6))
            let topOnScreen = hostWin.convertPoint(toScreen: textView.convert(topInView, to: nil))
            screenY = min(winScreenFrame.maxY - pillH - 44, topOnScreen.y)
        }
        screenX = floor(screenX)
        screenY = floor(screenY)

        p.setFrame(NSRect(x: screenX, y: screenY, width: pillW, height: pillH), display: true)
        if parentWindowRef !== hostWin {
            parentWindowRef?.removeChildWindow(p)
            hostWin.addChildWindow(p, ordered: .above)
            parentWindowRef = hostWin
        }
        p.orderFront(nil)
        installOutsideClickMonitorIfNeeded()
    }

    private func buildCapsuleView(width: CGFloat, height: CGFloat, allowSideChat: Bool) -> NSView {
        let root = MacThemedView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        root.backgroundFillColor = NSColor(calibratedRed: 0.145, green: 0.15, blue: 0.16, alpha: 0.98)
        root.borderStrokeColor = NSColor(calibratedWhite: 1.0, alpha: 0.18)
        root.borderWidthValue = 1.0
        root.cornerRadiusValue = height * 0.5
        root.layer?.masksToBounds = true

        let quoteSegment = makeActionSegment(
            title: "Quote",
            shortcut: "⌘L",
            frame: NSRect(x: 0, y: 0, width: allowSideChat ? 94 : width, height: height),
            action: #selector(didTapQuote)
        )
        root.addSubview(quoteSegment)

        if allowSideChat {
            let sep = MacThemedView(frame: NSRect(x: 94, y: 6, width: 1, height: height - 12))
            sep.backgroundFillColor = NSColor(calibratedWhite: 1.0, alpha: 0.15)
            root.addSubview(sep)

            let sideSegment = makeActionSegment(
                title: "Side Question",
                shortcut: "⌘E",
                frame: NSRect(x: 95, y: 0, width: width - 95, height: height),
                action: #selector(didTapSideChat)
            )
            root.addSubview(sideSegment)
        }
        return root
    }

    private func makeActionSegment(title: String, shortcut: String, frame: NSRect, action: Selector) -> NSView {
        let seg = MacHoverSegmentView(frame: frame)
        let attr = NSMutableAttributedString(
            string: title,
            attributes: [
                .font: NSFont.systemFont(ofSize: 12.5, weight: .medium),
                .foregroundColor: NSColor(calibratedWhite: 0.97, alpha: 1.0)
            ]
        )
        attr.append(NSAttributedString(
            string: "  \(shortcut)",
            attributes: [
                .font: NSFont.systemFont(ofSize: 11.5, weight: .regular),
                .foregroundColor: NSColor(calibratedWhite: 0.62, alpha: 1.0)
            ]
        ))
        let lbl = NSTextField.makeLabel("", font: .systemFont(ofSize: 12.5))
        lbl.attributedStringValue = attr
        lbl.alignment = .center
        let textW = ceil(attr.size().width) + 6
        lbl.frame = NSRect(x: floor((frame.width - textW) * 0.5), y: 7, width: textW, height: 18)
        seg.addSubview(lbl)

        let btn = NSButton(frame: seg.bounds)
        btn.title = ""
        btn.isBordered = false
        btn.isTransparent = true
        btn.target = self
        btn.action = action
        seg.addSubview(btn)
        return seg
    }

    private func installOutsideClickMonitorIfNeeded() {
        guard globalMouseMonitor == nil else { return }
        globalMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .scrollWheel]) { [weak self] ev in
            guard let self, let p = self.panel, p.isVisible else { return ev }
            if ev.type == .scrollWheel {
                self.dismiss()
                return ev
            }
            if ev.window === p {
                return ev
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if let tv = self.activeTextView, tv.selectedRange().length > 0, ev.window === tv.window {
                    // Let mouseDown tracking update or dismiss properly
                } else {
                    self.dismiss()
                }
            }
            return ev
        }
    }

    func dismiss() {
        if let p = panel {
            parentWindowRef?.removeChildWindow(p)
            p.orderOut(nil)
        }
        parentWindowRef = nil
        if let mon = globalMouseMonitor {
            NSEvent.removeMonitor(mon)
            globalMouseMonitor = nil
        }
    }

    func triggerQuoteFromShortcut() -> Bool {
        guard hasActiveSelection else { return false }
        didTapQuote()
        return true
    }

    func triggerSideQuestionFromShortcut() -> Bool {
        guard hasActiveSelection, canStartSideChatProvider?() == true else { return false }
        didTapSideChat()
        return true
    }

    func decorateContextMenu(_ baseMenu: NSMenu?, for textView: NSTextView) -> NSMenu? {
        let range = textView.selectedRange()
        let ns = textView.string as NSString
        guard range.length > 0, range.location + range.length <= ns.length else {
            return baseMenu
        }
        let selected = ns.substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !selected.isEmpty else { return baseMenu }
        currentSelectedText = selected
        activeTextView = textView

        let menu = (baseMenu?.copy() as? NSMenu) ?? NSMenu()
        var insertIdx = 0

        let quoteItem = NSMenuItem(title: "Quote", action: #selector(didTapQuote), keyEquivalent: "l")
        quoteItem.keyEquivalentModifierMask = [.command]
        quoteItem.target = self
        menu.insertItem(quoteItem, at: insertIdx)
        insertIdx += 1

        if canStartSideChatProvider?() == true {
            let sideItem = NSMenuItem(title: "Side Question", action: #selector(didTapSideChat), keyEquivalent: "e")
            sideItem.keyEquivalentModifierMask = [.command]
            sideItem.target = self
            menu.insertItem(sideItem, at: insertIdx)
            insertIdx += 1
        }

        menu.insertItem(.separator(), at: insertIdx)
        return menu
    }

    @objc private func didTapQuote() {
        let txt = currentSelectedText
        activeTextView?.setSelectedRange(NSRange(location: 0, length: 0))
        dismiss()
        guard !txt.isEmpty else { return }
        NotificationCenter.default.post(name: .pierQuoteSelectionRequested, object: nil, userInfo: ["text": txt])
    }

    @objc private func didTapSideChat() {
        let txt = currentSelectedText
        activeTextView?.setSelectedRange(NSRange(location: 0, length: 0))
        dismiss()
        guard !txt.isEmpty else { return }
        NotificationCenter.default.post(name: .pierStartSideChatRequested, object: nil, userInfo: ["text": txt])
    }
}

private final class MacHoverSegmentView: MacThemedView {
    private var hoverArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let old = hoverArea { removeTrackingArea(old) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways], owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        backgroundFillColor = NSColor(calibratedWhite: 1.0, alpha: 0.10)
    }

    override func mouseExited(with event: NSEvent) {
        backgroundFillColor = .clear
    }
}
