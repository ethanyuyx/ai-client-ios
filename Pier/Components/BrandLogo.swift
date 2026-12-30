import UIKit

/// Crisp official brand logos for agent harnesses (Claude Code, Codex, Antigravity, Workflow)
/// and model families (OpenAI/GPT, Claude, DeepSeek, GLM/Z.ai, Volcengine Ark, Doubao, Kimi, Gemini, MiniMax, Qwen).
enum PierBrandLogo {
    static func image(forAgent agent: String?, size: CGFloat = 18) -> UIImage {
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
    ) -> UIImage {
        if let asset = matchModelAsset(modelId) {
            return rendered(named: asset, size: size)
        }
        if let asset = matchModelAsset(displayName) {
            return rendered(named: asset, size: size)
        }
        return image(forAgent: fallbackAgent, size: size)
    }

    static func image(forProvider providerId: String?, fallbackAgent: String? = nil, size: CGFloat = 16) -> UIImage {
        let lower = (providerId ?? "").lowercased()
        if lower.contains("coding-plan") || lower.contains("ark") || lower.contains("volc") {
            return rendered(named: "brand_ark", size: size)
        }
        if lower.contains("deepseek") {
            return rendered(named: "brand_deepseek", size: size)
        }
        if lower.contains("kimi") || lower.contains("moonshot") {
            return rendered(named: "brand_kimi", size: size)
        }
        if lower.contains("zhipu") || lower.contains("glm") {
            return rendered(named: "brand_glm", size: size)
        }
        if lower.contains("doubao") {
            return rendered(named: "brand_doubao", size: size)
        }
        if lower.contains("claude") {
            return rendered(named: "brand_claude", size: size)
        }
        if lower.contains("codex") || lower.contains("openai") {
            return rendered(named: "brand_codex", size: size)
        }
        return image(forAgent: fallbackAgent, size: size)
    }

    private static func matchModelAsset(_ raw: String?) -> String? {
        let lower = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty else { return nil }

        if lower.contains("deepseek") || lower.contains("dpsk") {
            return "brand_deepseek"
        }
        if lower.contains("kimi") || lower.contains("moonshot") {
            return "brand_kimi"
        }
        if lower.contains("glm") || lower.contains("chatglm") || lower.contains("zhipu") || lower.contains("z.ai") {
            return "brand_glm"
        }
        if lower.contains("doubao") {
            return "brand_doubao"
        }
        if lower.contains("ark") || lower.contains("volc") {
            return "brand_ark"
        }
        if lower.contains("minimax") {
            return "brand_minimax"
        }
        if lower.contains("qwen") {
            return "brand_qwen"
        }
        if lower.contains("gemini") {
            return "brand_gemini"
        }
        if lower.contains("agy") || lower.contains("antigravity") {
            return "brand_antigravity"
        }
        if lower.contains("gpt") || lower.contains("o1") || lower.contains("o3") || lower.contains("o4") {
            return "brand_openai"
        }
        if lower.contains("claude") || lower.contains("opus") || lower.contains("sonnet") || lower.contains("haiku") {
            return "brand_claude"
        }
        if lower.contains("codex") {
            return "brand_codex"
        }
        return nil
    }

    private static var assetCache: [String: UIImageAsset] = [:]

    /// Resizes into a dynamic Light/Dark UIImageAsset so monochrome brands (OpenAI, Kimi, Z.ai GLM)
    /// always remain crisp on both pure OLED black and light backgrounds.
    private static func rendered(named name: String, size: CGFloat) -> UIImage {
        let scale = UITraitCollection.current.displayScale > 0 ? UITraitCollection.current.displayScale : 3.0
        let key = "\(name)@\(Int(size * 2))@\(Int(scale))x"
        if let cachedAsset = assetCache[key] {
            let currentTraits = UITraitCollection(traitsFrom: [
                UITraitCollection(userInterfaceStyle: UITraitCollection.current.userInterfaceStyle),
                UITraitCollection(displayScale: scale)
            ])
            return cachedAsset.image(with: currentTraits).withRenderingMode(.alwaysOriginal)
        }
        guard let raw = UIImage(named: name) else {
            let cfg = UIImage.SymbolConfiguration(pointSize: size * 0.85, weight: .semibold)
            return UIImage(systemName: "sparkles", withConfiguration: cfg) ?? UIImage()
        }

        let target = CGSize(width: size, height: size)
        let dynamicAsset = UIImageAsset()
        for style in [UIUserInterfaceStyle.light, UIUserInterfaceStyle.dark] {
            let traits = UITraitCollection(traitsFrom: [
                UITraitCollection(userInterfaceStyle: style),
                UITraitCollection(displayScale: scale)
            ])
            let resolved = raw.imageAsset?.image(with: traits) ?? raw
            let format = UIGraphicsImageRendererFormat(for: traits)
            format.scale = scale
            format.opaque = false
            let renderer = UIGraphicsImageRenderer(size: target, format: format)
            let img = renderer.image { _ in
                resolved.draw(in: CGRect(origin: .zero, size: target))
            }.withRenderingMode(.alwaysOriginal)
            dynamicAsset.register(img, with: traits)
        }
        assetCache[key] = dynamicAsset
        let currentTraits = UITraitCollection(traitsFrom: [
            UITraitCollection(userInterfaceStyle: UITraitCollection.current.userInterfaceStyle),
            UITraitCollection(displayScale: scale)
        ])
        return dynamicAsset.image(with: currentTraits).withRenderingMode(.alwaysOriginal)
    }
}
