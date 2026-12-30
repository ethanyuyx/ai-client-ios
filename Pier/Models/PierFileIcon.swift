import Foundation
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Shared vector SVG file-type icon resolver (Seti UI icon set in `Assets.xcassets/FileIcons`) for macOS (`PierMac`) and iOS (`Pier`).
enum PierFileIcon {
    /// Strips `#L10-L20`, `?query`, and `:line(:col)` suffixes and returns the lowercase basename.
    private static func normalizedBaseName(from raw: String) -> String {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let hash = cleaned.firstIndex(of: "#") {
            cleaned = String(cleaned[..<hash])
        }
        if let q = cleaned.firstIndex(of: "?") {
            cleaned = String(cleaned[..<q])
        }
        // Strip trailing `:line` or `:line:col` (e.g. `MacTheme.swift:42:8`)
        if let regex = lineSuffixRegex {
            let ns = cleaned as NSString
            cleaned = regex.stringByReplacingMatches(
                in: cleaned,
                options: [],
                range: NSRange(location: 0, length: ns.length),
                withTemplate: ""
            )
        }
        let base = (cleaned as NSString).lastPathComponent
        return base.lowercased()
    }

    private static let lineSuffixRegex = try? NSRegularExpression(pattern: #":\d+(?::\d+)?$"#)

    /// Resolves the `Assets.xcassets/FileIcons` SVG asset name for a filename or path.
    static func assetName(forFileName rawName: String) -> String {
        let name = normalizedBaseName(from: rawName)
        guard !name.isEmpty else { return "file_icon_default" }

        // 1. Exact & prefix special filenames
        switch name {
        case "dockerfile", "containerfile", "docker-compose.yml", "docker-compose.yaml", ".dockerignore":
            return "file_icon_docker"
        case "makefile", "gnumakefile", "cmakelists.txt", "justfile":
            return "file_icon_makefile"
        case "package.json", ".npmrc", ".nvmrc":
            return "file_icon_npm"
        case "package-lock.json", "yarn.lock", "pnpm-lock.yaml", "bun.lock", "bun.lockb",
             "cargo.lock", "podfile.lock", "gemfile.lock", "poetry.lock", "uv.lock",
             "composer.lock", "package.resolved":
            return "file_icon_lock"
        case "tsconfig.json", "jsconfig.json":
            return "file_icon_tsconfig"
        case "podfile", "gemfile", "fastfile", "appfile", "rakefile":
            return "file_icon_ruby"
        case "go.mod", "go.sum", "go.work":
            return "file_icon_go"
        case "cargo.toml":
            return "file_icon_rust"
        case ".gitignore", ".gitattributes", ".gitmodules", ".gitkeep":
            return "file_icon_git"
        case "license", "licence", "license.md", "licence.md", "license.txt", "licence.txt":
            return "file_icon_license"
        case "readme", "readme.md", "readme.txt":
            return "file_icon_info"
        case ".env", ".editorconfig", ".clang-format", ".prettierrc", ".eslintrc":
            return "file_icon_config"
        case ".zshrc", ".zshenv", ".zprofile", ".bashrc", ".bash_profile", ".profile":
            return "file_icon_shell"
        default:
            break
        }

        if name.hasPrefix("dockerfile.") { return "file_icon_docker" }
        if name.hasPrefix("tsconfig.") && name.hasSuffix(".json") { return "file_icon_tsconfig" }
        if name.hasPrefix(".env.") { return "file_icon_config" }
        if name.hasPrefix("license.") || name.hasPrefix("licence.") { return "file_icon_license" }

        // 2. Compound extensions
        if name.hasSuffix(".d.ts") || name.hasSuffix(".d.mts") || name.hasSuffix(".d.cts") {
            return "file_icon_ts"
        }
        if name.hasSuffix(".tar.gz") || name.hasSuffix(".tar.bz2") || name.hasSuffix(".tar.xz") || name.hasSuffix(".tar.zst") {
            return "file_icon_archive"
        }

        // 3. Standard extension lookup
        let ext = (name as NSString).pathExtension
        switch ext {
        case "swift":
            return "file_icon_swift"
        case "js", "mjs", "cjs":
            return "file_icon_js"
        case "ts", "mts", "cts":
            return "file_icon_ts"
        case "tsx", "jsx":
            return "file_icon_react"
        case "py", "pyi", "pyw", "pyx":
            return "file_icon_python"
        case "go":
            return "file_icon_go"
        case "rs":
            return "file_icon_rust"
        case "cs", "csx", "csproj", "sln":
            return "file_icon_csharp"
        case "c":
            return "file_icon_c"
        case "h", "pch":
            return "file_icon_header"
        case "m":
            return "file_icon_objc"
        case "mm":
            return "file_icon_objcpp"
        case "cpp", "cc", "cxx", "cu":
            return "file_icon_cpp"
        case "hpp", "hh", "hxx", "cuh":
            return "file_icon_hpp"
        case "java", "jar", "gradle", "class":
            return "file_icon_java"
        case "kt", "kts":
            return "file_icon_kotlin"
        case "rb", "erb", "podspec":
            return "file_icon_ruby"
        case "php":
            return "file_icon_php"
        case "lua":
            return "file_icon_lua"
        case "dart":
            return "file_icon_dart"
        case "scala", "sbt":
            return "file_icon_scala"
        case "r", "rmd":
            return "file_icon_r"
        case "md", "markdown", "mdx":
            return "file_icon_markdown"
        case "json", "jsonl", "ndjson", "jsonc", "har", "geojson":
            return "file_icon_json"
        case "yml", "yaml":
            return "file_icon_yaml"
        case "xml", "plist", "entitlements", "xib", "storyboard", "pbxproj", "xcscheme", "xcworkspacedata":
            return "file_icon_xml"
        case "toml", "ini", "cfg", "conf", "env", "properties":
            return "file_icon_config"
        case "html", "htm", "ejs":
            return "file_icon_html"
        case "css":
            return "file_icon_css"
        case "scss", "sass":
            return "file_icon_sass"
        case "less":
            return "file_icon_less"
        case "vue":
            return "file_icon_vue"
        case "svelte":
            return "file_icon_svelte"
        case "sh", "zsh", "bash", "fish", "command":
            return "file_icon_shell"
        case "mk", "cmake":
            return "file_icon_makefile"
        case "dockerfile":
            return "file_icon_docker"
        case "sql", "db", "sqlite", "sqlite3", "parquet", "duckdb":
            return "file_icon_db"
        case "csv", "tsv":
            return "file_icon_csv"
        case "xls", "xlsx", "xlsm", "ods":
            return "file_icon_xls"
        case "doc", "docx", "rtf":
            return "file_icon_word"
        case "ipynb":
            return "file_icon_notebook"
        case "graphql", "gql", "prisma":
            return "file_icon_graphql"
        case "tf", "tfvars", "hcl":
            return "file_icon_terraform"
        case "png", "jpg", "jpeg", "webp", "gif", "heic", "heif", "bmp", "tiff", "tif", "ico", "icns":
            return "file_icon_image"
        case "svg":
            return "file_icon_svg"
        case "pdf":
            return "file_icon_pdf"
        case "zip", "tar", "gz", "tgz", "bz2", "xz", "7z", "rar", "asar", "dmg", "pkg", "whl":
            return "file_icon_archive"
        case "mp3", "wav", "m4a", "aac", "flac", "ogg", "opus":
            return "file_icon_audio"
        case "mp4", "mov", "webm", "mkv", "avi":
            return "file_icon_video"
        case "lock":
            return "file_icon_lock"
        default:
            return "file_icon_default"
        }
    }

    static let feishuDocAssetName = "file_icon_feishu_doc"

    private static let feishuDocDomainSuffixes: [String] = [
        "feishu.cn",
        "feishu.net",
        "larksuite.com",
        "larkoffice.com"
    ]

    /// Returns true when a URL points to a public Feishu / Lark cloud document or app link.
    static func isFeishuDocURL(_ url: URL) -> Bool {
        let scheme = url.scheme?.lowercased() ?? ""
        if scheme == "feishu" || scheme == "lark" {
            return true
        }
        guard scheme == "https" || scheme == "http",
              let host = url.host?.lowercased(),
              !host.isEmpty else {
            return false
        }
        return feishuDocDomainSuffixes.contains { domain in
            host == domain || host.hasSuffix(".\(domain)")
        }
    }

    /// Resolves the inline icon asset name for a Markdown link (supporting both `file://` links and Feishu / Lark links).
    static func resolvedIconAssetName(forLink url: URL, linkText: String) -> String? {
        if isFeishuDocURL(url) {
            return feishuDocAssetName
        }
        if let fileName = resolvedFileName(forLink: url, linkText: linkText) {
            return assetName(forFileName: fileName)
        }
        return nil
    }

    /// Determines whether a Markdown link URL points to a file (rather than web/conversation/directory) and returns the target filename.
    static func resolvedFileName(forLink url: URL, linkText: String) -> String? {
        let scheme = url.scheme?.lowercased()
        guard scheme == "file" || scheme == nil else { return nil }

        let trimmedLabel = linkText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedLabel.isEmpty, !trimmedLabel.hasSuffix("/") else { return nil }

        let rawPath = url.path
        guard !rawPath.isEmpty, !rawPath.hasSuffix("/") else { return nil }

        #if os(macOS)
        if url.isFileURL {
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: rawPath, isDirectory: &isDir), isDir.boolValue {
                let ext = (rawPath as NSString).pathExtension.lowercased()
                if ext.isEmpty || ext == "app" {
                    return nil
                }
            }
        }
        #endif

        let candidate = (rawPath as NSString).lastPathComponent
        if !candidate.isEmpty && candidate != "/" {
            let ext = (candidate as NSString).pathExtension.lowercased()
            if ext == "app" { return nil }
            return candidate
        }
        return trimmedLabel
    }

    #if os(macOS)
    static func image(namedAsset assetName: String, size: CGFloat = 16) -> NSImage? {
        guard let base = NSImage(named: assetName) ?? NSImage(named: "file_icon_default") else {
            return nil
        }
        let copy = (base.copy() as? NSImage) ?? base
        copy.isTemplate = false
        copy.size = NSSize(width: size, height: size)
        return copy
    }

    static func image(forFileName fileName: String, size: CGFloat = 16) -> NSImage? {
        image(namedAsset: assetName(forFileName: fileName), size: size)
    }

    /// Builds a baseline-aligned inline `NSTextAttachment` + non-breaking narrow spacer (`\u{2060}\u{202F}`) matching Antigravity App.
    static func inlineAttachmentString(
        forAssetName assetName: String,
        font: NSFont,
        link: Any? = nil,
        paragraphStyle: NSParagraphStyle? = nil
    ) -> NSAttributedString? {
        let iconSize = max(13, round(font.pointSize * 1.12))
        guard let img = image(namedAsset: assetName, size: iconSize) else { return nil }

        let attachment = NSTextAttachment()
        attachment.image = img
        // Align the center of the `iconSize × iconSize` square with the visual cap-height midpoint (`font.capHeight * 0.5`)
        let yOffset = round((font.capHeight - iconSize) * 0.5 * 2.0) * 0.5
        attachment.bounds = NSRect(x: 0, y: yOffset, width: iconSize, height: iconSize)

        let out = NSMutableAttributedString(attachment: attachment)
        var attrs: [NSAttributedString.Key: Any] = [.font: font]
        if let paragraphStyle {
            attrs[.paragraphStyle] = paragraphStyle
        }
        if let link {
            attrs[.link] = link
        }
        out.addAttributes(attrs, range: NSRange(location: 0, length: out.length))
        // Word joiner + narrow no-break space keeps icon glued to filename across line wraps
        out.append(NSAttributedString(string: "\u{2060}\u{202F}", attributes: attrs))
        return out
    }

    static func inlineAttachmentString(
        forFileName fileName: String,
        font: NSFont,
        link: Any? = nil,
        paragraphStyle: NSParagraphStyle? = nil
    ) -> NSAttributedString? {
        inlineAttachmentString(
            forAssetName: assetName(forFileName: fileName),
            font: font,
            link: link,
            paragraphStyle: paragraphStyle
        )
    }
    #else
    static func image(namedAsset assetName: String) -> UIImage? {
        (UIImage(named: assetName) ?? UIImage(named: "file_icon_default"))?.withRenderingMode(.alwaysOriginal)
    }

    static func image(forFileName fileName: String) -> UIImage? {
        image(namedAsset: assetName(forFileName: fileName))
    }

    static func inlineAttachmentString(
        forAssetName assetName: String,
        font: UIFont,
        link: Any? = nil,
        paragraphStyle: NSParagraphStyle? = nil
    ) -> NSAttributedString? {
        guard let img = image(namedAsset: assetName) else { return nil }
        let iconSize = max(13, round(font.pointSize * 1.10))
        let attachment = NSTextAttachment()
        attachment.image = img
        let yOffset = round((font.capHeight - iconSize) * 0.5 * 2.0) * 0.5
        attachment.bounds = CGRect(x: 0, y: yOffset, width: iconSize, height: iconSize)

        let out = NSMutableAttributedString(attachment: attachment)
        var attrs: [NSAttributedString.Key: Any] = [.font: font]
        if let paragraphStyle {
            attrs[.paragraphStyle] = paragraphStyle
        }
        if let link {
            attrs[.link] = link
        }
        out.addAttributes(attrs, range: NSRange(location: 0, length: out.length))
        out.append(NSAttributedString(string: "\u{2060}\u{202F}", attributes: attrs))
        return out
    }

    static func inlineAttachmentString(
        forFileName fileName: String,
        font: UIFont,
        link: Any? = nil,
        paragraphStyle: NSParagraphStyle? = nil
    ) -> NSAttributedString? {
        inlineAttachmentString(
            forAssetName: assetName(forFileName: fileName),
            font: font,
            link: link,
            paragraphStyle: paragraphStyle
        )
    }
    #endif
}
