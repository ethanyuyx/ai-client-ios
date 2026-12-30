import Foundation
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Shared zero-dependency single-pass lexical syntax highlighter for macOS (`PierMac`) and iOS (`Pier`).
/// Supports Swift, JS/TS/JSX/TSX, Python, Go, Rust, C/C++/ObjC/C#/Java/Kotlin, Shell, JSON, YAML/TOML,
/// HTML/XML/SVG, CSS/SCSS, SQL, Markdown, and Unified Diff — emitting both line-split HTML and `NSAttributedString`.
enum PierSyntaxHighlighter {

    enum Language: Equatable {
        case swift
        case javascript // JS, TS, JSX, TSX
        case python
        case go
        case rust
        case cFamily    // C, C++, ObjC, C#, Java, Kotlin, Dart, PHP
        case shell      // sh, bash, zsh, dockerfile, makefile
        case json
        case yaml       // yaml, yml, toml, ini
        case markup     // html, xml, svg, plist
        case css        // css, scss, less
        case sql
        case markdown
        case diff
        case plain
    }

    enum TokenKind: Equatable {
        case plain
        case keyword      // func, let, var, class, struct, true, false, nil...
        case control      // import, return, if, else, guard, async, await, try...
        case type         // String, CGFloat, NSView, UpperCamelCase...
        case function     // foo(...)
        case property     // .bar, json key, yaml key, html/xml attr, $ENV
        case attribute    // @MainActor, @objc, #if, #endif
        case string       // "...", '...', `...`
        case escape       // \n, \(, ${
        case number       // 42, 0xFF, 3.14
        case comment      // //..., /*...*/, #..., <!--...-->
        case tag          // <div, </svg>
        case punctuation  // <, >, </, />
        case diffAdd
        case diffDel
        case diffMeta

        var cssClass: String? {
            switch self {
            case .plain: return nil
            case .keyword: return "tk-k"
            case .control: return "tk-c"
            case .type: return "tk-t"
            case .function: return "tk-f"
            case .property: return "tk-p"
            case .attribute: return "tk-a"
            case .string: return "tk-s"
            case .escape: return "tk-e"
            case .number: return "tk-n"
            case .comment: return "tk-m"
            case .tag: return "tk-g"
            case .punctuation: return "tk-u"
            case .diffAdd: return "tk-da"
            case .diffDel: return "tk-dd"
            case .diffMeta: return "tk-dm"
            }
        }
    }

    struct TokenSpan {
        let location: Int
        let length: Int
        let kind: TokenKind
    }

    /// CSS rules matching VS Code Dark Modern / Antigravity App (dark) and VS Code Light Modern (light).
    static func syntaxCSS(isDark: Bool) -> String {
        if isDark {
            return """
              .tk-k { color: #569cd6; }
              .tk-c { color: #c586c0; }
              .tk-t { color: #4ec9b0; }
              .tk-f { color: #dcdcaa; }
              .tk-p { color: #9cdcfe; }
              .tk-a { color: #dcdcaa; }
              .tk-s { color: #ce9178; }
              .tk-e { color: #d7ba7d; }
              .tk-n { color: #b5cea8; }
              .tk-m { color: #6a9955; font-style: italic; }
              .tk-g { color: #569cd6; }
              .tk-u { color: #808080; }
              .tk-da { color: #3fb950; }
              .tk-dd { color: #f85149; }
              .tk-dm { color: #58a6ff; }
            """
        } else {
            return """
              .tk-k { color: #0000ff; }
              .tk-c { color: #af00db; }
              .tk-t { color: #267f99; }
              .tk-f { color: #795e26; }
              .tk-p { color: #001080; }
              .tk-a { color: #795e26; }
              .tk-s { color: #a31515; }
              .tk-e { color: #ee0000; }
              .tk-n { color: #098658; }
              .tk-m { color: #008000; font-style: italic; }
              .tk-g { color: #800000; }
              .tk-u { color: #6e7781; }
              .tk-da { color: #1a7f37; }
              .tk-dd { color: #cf222e; }
              .tk-dm { color: #0969da; }
            """
        }
    }

    // MARK: - Language Detection

    static func detectLanguage(from rawHint: String?) -> Language {
        guard var hint = rawHint?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !hint.isEmpty else {
            return .plain
        }
        if let space = hint.firstIndex(where: { $0.isWhitespace || $0 == "{" }) {
            hint = String(hint[..<space])
        }
        if let hash = hint.firstIndex(of: "#") {
            hint = String(hint[..<hash])
        }
        if let q = hint.firstIndex(of: "?") {
            hint = String(hint[..<q])
        }
        let base = (hint as NSString).lastPathComponent

        switch base {
        case "dockerfile", "containerfile":
            return .shell
        case "makefile", "gnumakefile", "justfile", "cmakelists.txt":
            return .shell
        case "podfile", "gemfile", "fastfile":
            return .python
        case ".zshrc", ".zshenv", ".zprofile", ".bashrc", ".bash_profile", ".profile":
            return .shell
        case ".gitignore", ".dockerignore", ".env":
            return .yaml
        default:
            break
        }

        let token = (base as NSString).pathExtension.isEmpty ? base : (base as NSString).pathExtension
        switch token {
        case "swift":
            return .swift
        case "js", "mjs", "cjs", "jsx", "ts", "mts", "cts", "tsx", "javascript", "typescript", "vue", "svelte":
            return .javascript
        case "py", "pyi", "pyw", "python", "rb", "ruby", "star", "bzl":
            return .python
        case "go", "golang":
            return .go
        case "rs", "rust":
            return .rust
        case "c", "h", "cpp", "cc", "cxx", "hpp", "hh", "m", "mm", "objc", "objective-c", "c++",
             "cs", "csharp", "c#", "java", "kt", "kts", "kotlin", "scala", "dart", "php", "proto", "groovy", "gradle":
            return .cFamily
        case "sh", "bash", "zsh", "fish", "shell", "console", "dockerfile", "makefile", "mk", "cmake":
            return .shell
        case "json", "jsonc", "jsonl", "ndjson", "har", "geojson":
            return .json
        case "yml", "yaml", "toml", "ini", "cfg", "conf", "properties", "env", "tf", "hcl":
            return .yaml
        case "html", "htm", "xml", "svg", "plist", "xib", "storyboard", "xcscheme", "entitlements", "xhtml":
            return .markup
        case "css", "scss", "sass", "less":
            return .css
        case "sql", "pgsql", "mysql", "sqlite":
            return .sql
        case "md", "markdown", "mdx":
            return .markdown
        case "diff", "patch":
            return .diff
        default:
            return .plain
        }
    }

    // MARK: - Public Renderers (Line-Split HTML & Native NSAttributedString)

    private static let maxHighlightUTF16Length = 450_000

    /// Tokenizes `code` once (preserving multi-line comments & strings) and returns 1-to-1 HTML per line.
    static func highlightLinesHTML(code: String, languageHint: String?) -> [String] {
        let normalized = code.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let ns = normalized as NSString
        let totalLen = ns.length
        if totalLen == 0 {
            return [""]
        }

        let lang = detectLanguage(from: languageHint)
        if lang == .plain || totalLen > maxHighlightUTF16Length {
            return normalized.components(separatedBy: "\n").map { escapeHTML($0) }
        }

        let spans = tokenize(ns: ns, language: lang)
        var lines: [String] = []
        var currentLine = ""
        currentLine.reserveCapacity(96)

        for span in spans {
            guard span.length > 0 else { continue }
            let rawSlice = ns.substring(with: NSRange(location: span.location, length: span.length))
            let parts = rawSlice.components(separatedBy: "\n")
            let cls = span.kind.cssClass

            for (idx, part) in parts.enumerated() {
                if idx > 0 {
                    lines.append(currentLine)
                    currentLine = ""
                    currentLine.reserveCapacity(96)
                }
                if !part.isEmpty {
                    let escaped = escapeHTML(part)
                    if let cls {
                        currentLine += "<span class=\"\(cls)\">\(escaped)</span>"
                    } else {
                        currentLine += escaped
                    }
                }
            }
        }
        lines.append(currentLine)
        return lines
    }

    /// Highlights a multi-line code snippet as a single HTML block (for `<pre><code>...</code></pre>`).
    static func highlightBlockHTML(code: String, languageHint: String?) -> String {
        highlightLinesHTML(code: code, languageHint: languageHint).joined(separator: "\n")
    }

    #if os(macOS)
    static func highlightAttributedString(
        code: String,
        languageHint: String?,
        font: NSFont,
        baseColor: NSColor,
        paragraphStyle: NSParagraphStyle,
        isDark: Bool
    ) -> NSAttributedString {
        let display = code.isEmpty ? " " : code
        let baseAttrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: baseColor,
            .paragraphStyle: paragraphStyle
        ]
        let ns = display as NSString
        let lang = detectLanguage(from: languageHint)
        guard lang != .plain, ns.length <= maxHighlightUTF16Length else {
            return NSAttributedString(string: display, attributes: baseAttrs)
        }

        let mutable = NSMutableAttributedString(string: display, attributes: baseAttrs)
        let spans = tokenize(ns: ns, language: lang)
        mutable.beginEditing()
        for span in spans where span.kind != .plain && span.length > 0 {
            if let col = nativeColor(for: span.kind, isDark: isDark) {
                mutable.addAttribute(.foregroundColor, value: col, range: NSRange(location: span.location, length: span.length))
            }
        }
        mutable.endEditing()
        return mutable
    }

    private static func nativeColor(for kind: TokenKind, isDark: Bool) -> NSColor? {
        switch kind {
        case .plain: return nil
        case .keyword, .tag: return hexColor(isDark ? 0x569CD6 : 0x0000FF)
        case .control: return hexColor(isDark ? 0xC586C0 : 0xAF00DB)
        case .type: return hexColor(isDark ? 0x4EC9B0 : 0x267F99)
        case .function, .attribute: return hexColor(isDark ? 0xDCDCAA : 0x795E26)
        case .property: return hexColor(isDark ? 0x9CDCFE : 0x001080)
        case .string: return hexColor(isDark ? 0xCE9178 : 0xA31515)
        case .escape: return hexColor(isDark ? 0xD7BA7D : 0xEE0000)
        case .number: return hexColor(isDark ? 0xB5CEA8 : 0x098658)
        case .comment: return hexColor(isDark ? 0x6A9955 : 0x008000)
        case .punctuation: return hexColor(isDark ? 0x808080 : 0x6E7781)
        case .diffAdd: return hexColor(isDark ? 0x3FB950 : 0x1A7F37)
        case .diffDel: return hexColor(isDark ? 0xF85149 : 0xCF222E)
        case .diffMeta: return hexColor(isDark ? 0x58A6FF : 0x0969DA)
        }
    }

    private static func hexColor(_ rgb: UInt32) -> NSColor {
        let r = CGFloat((rgb >> 16) & 0xFF) / 255.0
        let g = CGFloat((rgb >> 8) & 0xFF) / 255.0
        let b = CGFloat(rgb & 0xFF) / 255.0
        return NSColor(srgbRed: r, green: g, blue: b, alpha: 1.0)
    }
    #else
    static func highlightAttributedString(
        code: String,
        languageHint: String?,
        font: UIFont,
        baseColor: UIColor,
        paragraphStyle: NSParagraphStyle,
        isDark: Bool
    ) -> NSAttributedString {
        let display = code.isEmpty ? " " : code
        let baseAttrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: baseColor,
            .paragraphStyle: paragraphStyle
        ]
        let ns = display as NSString
        let lang = detectLanguage(from: languageHint)
        guard lang != .plain, ns.length <= maxHighlightUTF16Length else {
            return NSAttributedString(string: display, attributes: baseAttrs)
        }

        let mutable = NSMutableAttributedString(string: display, attributes: baseAttrs)
        let spans = tokenize(ns: ns, language: lang)
        mutable.beginEditing()
        for span in spans where span.kind != .plain && span.length > 0 {
            if let col = nativeColor(for: span.kind, isDark: isDark) {
                mutable.addAttribute(.foregroundColor, value: col, range: NSRange(location: span.location, length: span.length))
            }
        }
        mutable.endEditing()
        return mutable
    }

    private static func nativeColor(for kind: TokenKind, isDark: Bool) -> UIColor? {
        switch kind {
        case .plain: return nil
        case .keyword, .tag: return hexColor(isDark ? 0x569CD6 : 0x0000FF)
        case .control: return hexColor(isDark ? 0xC586C0 : 0xAF00DB)
        case .type: return hexColor(isDark ? 0x4EC9B0 : 0x267F99)
        case .function, .attribute: return hexColor(isDark ? 0xDCDCAA : 0x795E26)
        case .property: return hexColor(isDark ? 0x9CDCFE : 0x001080)
        case .string: return hexColor(isDark ? 0xCE9178 : 0xA31515)
        case .escape: return hexColor(isDark ? 0xD7BA7D : 0xEE0000)
        case .number: return hexColor(isDark ? 0xB5CEA8 : 0x098658)
        case .comment: return hexColor(isDark ? 0x6A9955 : 0x008000)
        case .punctuation: return hexColor(isDark ? 0x808080 : 0x6E7781)
        case .diffAdd: return hexColor(isDark ? 0x3FB950 : 0x1A7F37)
        case .diffDel: return hexColor(isDark ? 0xF85149 : 0xCF222E)
        case .diffMeta: return hexColor(isDark ? 0x58A6FF : 0x0969DA)
        }
    }

    private static func hexColor(_ rgb: UInt32) -> UIColor {
        let r = CGFloat((rgb >> 16) & 0xFF) / 255.0
        let g = CGFloat((rgb >> 8) & 0xFF) / 255.0
        let b = CGFloat(rgb & 0xFF) / 255.0
        return UIColor(red: r, green: g, blue: b, alpha: 1.0)
    }
    #endif

    // MARK: - Core UTF-16 Single-Pass Tokenizer

    private static func tokenize(ns: NSString, language: Language) -> [TokenSpan] {
        let len = ns.length
        guard len > 0 else { return [] }
        var units = [UInt16](repeating: 0, count: len)
        ns.getCharacters(&units, range: NSRange(location: 0, length: len))

        switch language {
        case .markup:
            return tokenizeMarkup(units: units)
        case .diff:
            return tokenizeDiff(units: units)
        case .markdown:
            return tokenizeMarkdown(units: units)
        case .yaml:
            return tokenizeYAML(units: units)
        default:
            return tokenizeCode(units: units, ns: ns, language: language)
        }
    }

    // MARK: - General Code Lexer (Swift, JS/TS, Python, Go, Rust, C-Family, Shell, JSON, CSS, SQL)

    private enum InterpFrame {
        case swiftString(parenDepth: Int, hashCount: Int, isMultiline: Bool)
        case jsTemplate(braceDepth: Int)
    }

    private static func tokenizeCode(units: [UInt16], ns: NSString, language: Language) -> [TokenSpan] {
        let count = units.count
        var out: [TokenSpan] = []
        out.reserveCapacity(max(64, count / 6))

        func emit(_ start: Int, _ end: Int, _ kind: TokenKind) {
            guard end > start else { return }
            if let last = out.last, last.kind == kind, last.location + last.length == start {
                out[out.count - 1] = TokenSpan(location: last.location, length: last.length + (end - start), kind: kind)
            } else {
                out.append(TokenSpan(location: start, length: end - start, kind: kind))
            }
        }

        let supportsSlashComments = (language != .python && language != .shell && language != .sql)
        let supportsHashComments = (language == .python || language == .shell)
        let supportsDashComments = (language == .sql)
        let supportsNestedBlockComments = (language == .swift || language == .rust)
        let supportsBacktickTemplate = (language == .javascript)
        let supportsBacktickRaw = (language == .go || language == .shell || language == .sql)
        let caseInsensitiveKeywords = (language == .sql)

        let kwSet = keywords(for: language)
        let ctrlSet = controlKeywords(for: language)
        let typeSet = builtinTypes(for: language)

        var interpStack: [InterpFrame] = []
        var prevSignificantWord: String = ""
        var prevSignificantChar: UInt16 = 0
        var i = 0

        // Helper to continue scanning a Swift string after `\(...)` closes
        func scanSwiftStringBody(from startIdx: Int, hashCount: Int, isMultiline: Bool) -> Int {
            var p = startIdx
            var segStart = p
            let closeQuoteCount = isMultiline ? 3 : 1

            while p < count {
                // Check closing quote(s) + hashCount `#`
                if units[p] == 0x22 { // `"`
                    var q = 0
                    while p + q < count && q < closeQuoteCount && units[p + q] == 0x22 {
                        q += 1
                    }
                    if q == closeQuoteCount {
                        var h = 0
                        while p + q + h < count && h < hashCount && units[p + q + h] == 0x23 {
                            h += 1
                        }
                        if h == hashCount {
                            let endPos = p + q + h
                            emit(segStart, endPos, .string)
                            return endPos
                        }
                    }
                }
                if !isMultiline && units[p] == 0x0A {
                    emit(segStart, p, .string)
                    return p
                }
                // Check escape `\` + hashCount `#`
                if units[p] == 0x5C { // `\`
                    var h = 0
                    while p + 1 + h < count && h < hashCount && units[p + 1 + h] == 0x23 {
                        h += 1
                    }
                    if h == hashCount && p + 1 + h < count {
                        let escTarget = units[p + 1 + h]
                        if escTarget == 0x28 { // `\(` or `\#(` interpolation!
                            emit(segStart, p, .string)
                            let escEnd = p + 2 + h
                            emit(p, escEnd, .escape)
                            interpStack.append(.swiftString(parenDepth: 1, hashCount: hashCount, isMultiline: isMultiline))
                            return escEnd
                        } else {
                            emit(segStart, p, .string)
                            let escEnd = min(count, p + 2 + h)
                            emit(p, escEnd, .escape)
                            p = escEnd
                            segStart = p
                            continue
                        }
                    }
                }
                p += 1
            }
            emit(segStart, count, .string)
            return count
        }

        // Helper to scan JS template literal `` `...${...}...` ``
        func scanJSTemplateBody(from startIdx: Int) -> Int {
            var p = startIdx
            var segStart = p
            while p < count {
                let ch = units[p]
                if ch == 0x60 { // `` ` ``
                    emit(segStart, p + 1, .string)
                    return p + 1
                }
                if ch == 0x5C && p + 1 < count { // `\`
                    emit(segStart, p, .string)
                    emit(p, p + 2, .escape)
                    p += 2
                    segStart = p
                    continue
                }
                if ch == 0x24 && p + 1 < count && units[p + 1] == 0x7B { // `${`
                    emit(segStart, p, .string)
                    emit(p, p + 2, .escape)
                    interpStack.append(.jsTemplate(braceDepth: 1))
                    return p + 2
                }
                p += 1
            }
            emit(segStart, count, .string)
            return count
        }

        while i < count {
            let c = units[i]

            // 0. Check active string interpolation return (`)` for Swift, `}` for JS)
            if let top = interpStack.last {
                switch top {
                case .swiftString(let depth, let hashCount, let isMulti):
                    if c == 0x28 { // `(`
                        interpStack[interpStack.count - 1] = .swiftString(parenDepth: depth + 1, hashCount: hashCount, isMultiline: isMulti)
                        emit(i, i + 1, .plain)
                        prevSignificantChar = c
                        i += 1
                        continue
                    } else if c == 0x29 { // `)`
                        if depth <= 1 {
                            interpStack.removeLast()
                            emit(i, i + 1, .escape)
                            i = scanSwiftStringBody(from: i + 1, hashCount: hashCount, isMultiline: isMulti)
                            prevSignificantChar = 0x22
                            continue
                        } else {
                            interpStack[interpStack.count - 1] = .swiftString(parenDepth: depth - 1, hashCount: hashCount, isMultiline: isMulti)
                            emit(i, i + 1, .plain)
                            prevSignificantChar = c
                            i += 1
                            continue
                        }
                    }
                case .jsTemplate(let depth):
                    if c == 0x7B { // `{`
                        interpStack[interpStack.count - 1] = .jsTemplate(braceDepth: depth + 1)
                        emit(i, i + 1, .plain)
                        prevSignificantChar = c
                        i += 1
                        continue
                    } else if c == 0x7D { // `}`
                        if depth <= 1 {
                            interpStack.removeLast()
                            emit(i, i + 1, .escape)
                            i = scanJSTemplateBody(from: i + 1)
                            prevSignificantChar = 0x60
                            continue
                        } else {
                            interpStack[interpStack.count - 1] = .jsTemplate(braceDepth: depth - 1)
                            emit(i, i + 1, .plain)
                            prevSignificantChar = c
                            i += 1
                            continue
                        }
                    }
                }
            }

            // 1. Whitespace
            if isWhitespace(c) {
                let start = i
                while i < count && isWhitespace(units[i]) {
                    i += 1
                }
                emit(start, i, .plain)
                continue
            }

            // 2. Line & Block Comments (`//`, `/* */`, `#`, `--`)
            if supportsSlashComments && c == 0x2F && i + 1 < count {
                let next = units[i + 1]
                if next == 0x2F { // `//`
                    let start = i
                    i += 2
                    while i < count && units[i] != 0x0A {
                        i += 1
                    }
                    emit(start, i, .comment)
                    continue
                }
                if next == 0x2A { // `/*`
                    let start = i
                    i += 2
                    var depth = 1
                    while i < count && depth > 0 {
                        if supportsNestedBlockComments && units[i] == 0x2F && i + 1 < count && units[i + 1] == 0x2A {
                            depth += 1
                            i += 2
                        } else if units[i] == 0x2A && i + 1 < count && units[i + 1] == 0x2F {
                            depth -= 1
                            i += 2
                        } else {
                            i += 1
                        }
                    }
                    emit(start, i, .comment)
                    continue
                }
            }

            if supportsHashComments && c == 0x23 { // `#` comment in Python / Shell
                let start = i
                i += 1
                while i < count && units[i] != 0x0A {
                    i += 1
                }
                emit(start, i, .comment)
                continue
            }

            if supportsDashComments && c == 0x2D && i + 1 < count && units[i + 1] == 0x2D { // `--` in SQL
                let start = i
                i += 2
                while i < count && units[i] != 0x0A {
                    i += 1
                }
                emit(start, i, .comment)
                continue
            }

            // 3. Swift Raw String `#"..."#` or Compiler Directives (`#if`, `#include`, `#pragma`) or CSS `#hex`
            if c == 0x23 { // `#`
                if language == .swift {
                    var hashes = 0
                    while i + hashes < count && units[i + hashes] == 0x23 {
                        hashes += 1
                    }
                    if i + hashes < count && units[i + hashes] == 0x22 { // `#"..."#`
                        let isMulti = (i + hashes + 2 < count && units[i + hashes + 1] == 0x22 && units[i + hashes + 2] == 0x22)
                        let openLen = hashes + (isMulti ? 3 : 1)
                        emit(i, i + openLen, .string)
                        i = scanSwiftStringBody(from: i + openLen, hashCount: hashes, isMultiline: isMulti)
                        prevSignificantChar = 0x22
                        continue
                    }
                }
                if language == .css {
                    let start = i
                    i += 1
                    while i < count && isHexDigit(units[i]) {
                        i += 1
                    }
                    if i > start + 1 {
                        emit(start, i, .number)
                        prevSignificantChar = c
                        continue
                    }
                    i = start
                }
                if i + 1 < count && isIdentStart(units[i + 1]) {
                    let start = i
                    i += 1
                    while i < count && isIdentContinue(units[i]) {
                        i += 1
                    }
                    emit(start, i, .control)
                    prevSignificantChar = c
                    continue
                }
            }

            // 4. Decorators / Attributes (`@MainActor`, `@objc`, `@Published`, `@media`)
            if c == 0x40 && i + 1 < count && isIdentStart(units[i + 1]) {
                let start = i
                i += 1
                while i < count && (isIdentContinue(units[i]) || units[i] == 0x2D) {
                    i += 1
                }
                emit(start, i, language == .css ? .control : .attribute)
                prevSignificantChar = c
                continue
            }

            // 5. Shell / PHP Variables (`$VAR`, `${VAR}`, `$1`)
            if (language == .shell || language == .cFamily) && c == 0x24 && i + 1 < count {
                if units[i + 1] == 0x7B { // `${...}`
                    let start = i
                    i += 2
                    while i < count && units[i] != 0x7D && units[i] != 0x0A {
                        i += 1
                    }
                    if i < count && units[i] == 0x7D { i += 1 }
                    emit(start, i, .property)
                    prevSignificantChar = c
                    continue
                } else if isIdentStart(units[i + 1]) || isAsciiDigit(units[i + 1]) {
                    let start = i
                    i += 1
                    while i < count && isIdentContinue(units[i]) {
                        i += 1
                    }
                    emit(start, i, .property)
                    prevSignificantChar = c
                    continue
                }
            }

            // 6. Python String Prefixes (`f"..."`, `r'...'`, `b"..."`)
            if language == .python && (c == 0x66 || c == 0x72 || c == 0x62 || c == 0x75 || c == 0x46 || c == 0x52 || c == 0x42),
               i + 1 < count && (units[i + 1] == 0x22 || units[i + 1] == 0x27) {
                emit(i, i + 1, .keyword)
                i += 1
                continue
            }

            // 7. Strings (`"""..."""`, `"..."`, `'...'`, `` `...` ``)
            if c == 0x22 { // `"`
                if language == .swift {
                    let isMulti = (i + 2 < count && units[i + 1] == 0x22 && units[i + 2] == 0x22)
                    let openLen = isMulti ? 3 : 1
                    emit(i, i + openLen, .string)
                    i = scanSwiftStringBody(from: i + openLen, hashCount: 0, isMultiline: isMulti)
                    prevSignificantChar = 0x22
                    continue
                }
                if (language == .python || language == .cFamily) && i + 2 < count && units[i + 1] == 0x22 && units[i + 2] == 0x22 {
                    let start = i
                    i += 3
                    while i < count {
                        if units[i] == 0x5C && i + 1 < count {
                            i += 2
                            continue
                        }
                        if i + 2 < count && units[i] == 0x22 && units[i + 1] == 0x22 && units[i + 2] == 0x22 {
                            i += 3
                            break
                        }
                        i += 1
                    }
                    emit(start, i, .string)
                    prevSignificantChar = 0x22
                    continue
                }
                // Standard `"..."` (and in JSON, detect `"key":`!)
                let start = i
                i += 1
                var segStart = start
                var hasEscape = false
                while i < count {
                    let ch = units[i]
                    if ch == 0x22 {
                        i += 1
                        break
                    }
                    if ch == 0x0A && language != .json {
                        break
                    }
                    if ch == 0x5C && i + 1 < count {
                        hasEscape = true
                        i += 2
                        continue
                    }
                    i += 1
                }
                // Check if this is a JSON or JS object key followed by `:`
                var look = i
                while look < count && (units[look] == 0x20 || units[look] == 0x09) {
                    look += 1
                }
                let isObjectKey = (language == .json || language == .javascript) && look < count && units[look] == 0x3A
                if isObjectKey {
                    emit(start, i, .property)
                } else if !hasEscape {
                    emit(start, i, .string)
                } else {
                    // Emit escapes distinctly inside `"..."`
                    var p = start
                    segStart = p
                    while p < i {
                        if units[p] == 0x5C && p + 1 < i {
                            emit(segStart, p, .string)
                            let escLen = min(i - p, 2)
                            emit(p, p + escLen, .escape)
                            p += escLen
                            segStart = p
                        } else {
                            p += 1
                        }
                    }
                    emit(segStart, i, .string)
                }
                prevSignificantChar = 0x22
                continue
            }

            if c == 0x27 { // `'`
                if language == .python && i + 2 < count && units[i + 1] == 0x27 && units[i + 2] == 0x27 {
                    let start = i
                    i += 3
                    while i < count {
                        if units[i] == 0x5C && i + 1 < count {
                            i += 2
                            continue
                        }
                        if i + 2 < count && units[i] == 0x27 && units[i + 1] == 0x27 && units[i + 2] == 0x27 {
                            i += 3
                            break
                        }
                        i += 1
                    }
                    emit(start, i, .string)
                    prevSignificantChar = 0x27
                    continue
                }
                if language == .rust {
                    // Rust lifetime `'a` vs char literal `'a'` / `'\n'`
                    if i + 1 < count && isIdentStart(units[i + 1]) {
                        var look = i + 2
                        while look < count && isIdentContinue(units[look]) { look += 1 }
                        if look >= count || units[look] != 0x27 {
                            emit(i, look, .attribute)
                            i = look
                            prevSignificantChar = 0x27
                            continue
                        }
                    }
                }
                let start = i
                i += 1
                while i < count {
                    let ch = units[i]
                    if ch == 0x27 {
                        i += 1
                        break
                    }
                    if ch == 0x0A { break }
                    if ch == 0x5C && i + 1 < count {
                        i += 2
                        continue
                    }
                    i += 1
                }
                emit(start, i, .string)
                prevSignificantChar = 0x27
                continue
            }

            if c == 0x60 { // `` ` ``
                if supportsBacktickTemplate {
                    emit(i, i + 1, .string)
                    i = scanJSTemplateBody(from: i + 1)
                    prevSignificantChar = 0x60
                    continue
                }
                if supportsBacktickRaw || language == .swift {
                    let start = i
                    i += 1
                    while i < count && units[i] != 0x60 {
                        if !supportsBacktickRaw && units[i] == 0x0A { break }
                        i += 1
                    }
                    if i < count && units[i] == 0x60 { i += 1 }
                    emit(start, i, supportsBacktickRaw ? .string : .plain)
                    prevSignificantChar = 0x60
                    continue
                }
            }

            // 8. JS/TS Regex Literal `/pattern/flags`
            if language == .javascript && c == 0x2F && canStartJSRegex(prevChar: prevSignificantChar, prevWord: prevSignificantWord) {
                var p = i + 1
                var inCharClass = false
                var foundEnd = false
                while p < count {
                    let ch = units[p]
                    if ch == 0x0A { break }
                    if ch == 0x5C && p + 1 < count {
                        p += 2
                        continue
                    }
                    if ch == 0x5B { inCharClass = true }
                    else if ch == 0x5D { inCharClass = false }
                    else if ch == 0x2F && !inCharClass && p > i + 1 {
                        p += 1
                        while p < count && isAsciiAlpha(units[p]) {
                            p += 1
                        }
                        foundEnd = true
                        break
                    }
                    p += 1
                }
                if foundEnd {
                    emit(i, p, .string)
                    i = p
                    prevSignificantChar = 0x2F
                    continue
                }
            }

            // 9. Numbers (`42`, `0x1F`, `0b101`, `3.14e-2`, CSS `16px`)
            if isAsciiDigit(c) || (c == 0x2E && i + 1 < count && isAsciiDigit(units[i + 1]) && !isIdentContinue(prevSignificantChar)) {
                let start = i
                if c == 0x30 && i + 1 < count {
                    let x = units[i + 1]
                    if x == 0x78 || x == 0x58 { // 0x
                        i += 2
                        while i < count && (isHexDigit(units[i]) || units[i] == 0x5F) { i += 1 }
                        emit(start, i, .number)
                        prevSignificantChar = 0x30
                        continue
                    } else if x == 0x62 || x == 0x42 || x == 0x6F || x == 0x4F { // 0b / 0o
                        i += 2
                        while i < count && (isAsciiDigit(units[i]) || units[i] == 0x5F) { i += 1 }
                        emit(start, i, .number)
                        prevSignificantChar = 0x30
                        continue
                    }
                }
                while i < count && (isAsciiDigit(units[i]) || units[i] == 0x5F) { i += 1 }
                if i + 1 < count && units[i] == 0x2E && isAsciiDigit(units[i + 1]) {
                    i += 1
                    while i < count && (isAsciiDigit(units[i]) || units[i] == 0x5F) { i += 1 }
                }
                if i < count && (units[i] == 0x65 || units[i] == 0x45) {
                    var e = i + 1
                    if e < count && (units[e] == 0x2B || units[e] == 0x2D) { e += 1 }
                    if e < count && isAsciiDigit(units[e]) {
                        i = e + 1
                        while i < count && (isAsciiDigit(units[i]) || units[i] == 0x5F) { i += 1 }
                    }
                }
                if language == .css {
                    if i < count && units[i] == 0x25 { // `%`
                        i += 1
                    } else {
                        while i < count && isAsciiAlpha(units[i]) { i += 1 }
                    }
                } else {
                    // Numeric suffix like `u64`, `f32`, `LL`, `n`
                    while i < count && isAsciiAlpha(units[i]) { i += 1 }
                }
                emit(start, i, .number)
                prevSignificantChar = 0x30
                continue
            }

            // 10. Identifiers, Keywords, Types, Functions & Properties
            if isIdentStart(c) {
                let start = i
                i += 1
                while i < count && (isIdentContinue(units[i]) || (language == .css && units[i] == 0x2D)) {
                    i += 1
                }
                let word = ns.substring(with: NSRange(location: start, length: i - start))
                let lookupWord = caseInsensitiveKeywords ? word.lowercased() : word

                // Peek ahead past horizontal spaces
                var look = i
                while look < count && (units[look] == 0x20 || units[look] == 0x09) {
                    look += 1
                }
                let nextChar: UInt16 = look < count ? units[look] : 0

                let kind: TokenKind
                if language == .css && nextChar == 0x3A {
                    kind = .property
                } else if ctrlSet.contains(lookupWord) && prevSignificantChar != 0x2E {
                    kind = .control
                } else if kwSet.contains(lookupWord) && prevSignificantChar != 0x2E {
                    kind = .keyword
                } else if typeSet.contains(word) {
                    kind = .type
                } else if prevSignificantWord == "func" || prevSignificantWord == "function" || prevSignificantWord == "def" || prevSignificantWord == "fn" {
                    kind = .function
                } else if prevSignificantWord == "struct" || prevSignificantWord == "class" || prevSignificantWord == "enum" || prevSignificantWord == "protocol" || prevSignificantWord == "extension" || prevSignificantWord == "interface" || prevSignificantWord == "type" || prevSignificantWord == "typealias" || prevSignificantWord == "trait" || prevSignificantWord == "actor" {
                    kind = .type
                } else if nextChar == 0x28 { // `foo(` -> function / method call (unless UpperCamelCase type constructor)
                    if isUpperCamelCaseType(word) {
                        kind = .type
                    } else {
                        kind = .function
                    }
                } else if isUpperCamelCaseType(word) {
                    kind = .type
                } else if prevSignificantChar == 0x2E || ((language == .javascript) && nextChar == 0x3A) {
                    kind = .property
                } else if isAllCapsConstant(word) {
                    kind = .property
                } else {
                    kind = .plain
                }

                emit(start, i, kind)
                prevSignificantWord = lookupWord
                prevSignificantChar = units[i - 1]
                continue
            }

            // 11. JSX / TSX inline tags `<Component` or `</Component>`
            if language == .javascript && c == 0x3C && i + 1 < count {
                let next = units[i + 1]
                if next == 0x2F && i + 2 < count && isAsciiAlpha(units[i + 2]) { // `</Tag`
                    emit(i, i + 2, .punctuation)
                    let tStart = i + 2
                    var p = tStart
                    while p < count && (isIdentContinue(units[p]) || units[p] == 0x2E || units[p] == 0x2D) { p += 1 }
                    let tagName = ns.substring(with: NSRange(location: tStart, length: p - tStart))
                    emit(tStart, p, isUpperCamelCaseType(tagName) ? .type : .tag)
                    i = p
                    prevSignificantChar = 0x3C
                    continue
                }
            }

            // 12. Operators & Punctuation
            emit(i, i + 1, .plain)
            prevSignificantChar = c
            if c != 0x2E {
                prevSignificantWord = ""
            }
            i += 1
        }

        return out
    }

    // MARK: - Markup Lexer (HTML / XML / SVG / Plist)

    private static func tokenizeMarkup(units: [UInt16]) -> [TokenSpan] {
        let count = units.count
        var out: [TokenSpan] = []

        func emit(_ start: Int, _ end: Int, _ kind: TokenKind) {
            guard end > start else { return }
            if let last = out.last, last.kind == kind, last.location + last.length == start {
                out[out.count - 1] = TokenSpan(location: last.location, length: last.length + (end - start), kind: kind)
            } else {
                out.append(TokenSpan(location: start, length: end - start, kind: kind))
            }
        }

        var i = 0
        while i < count {
            // `<!-- ... -->`
            if units[i] == 0x3C && i + 3 < count && units[i + 1] == 0x21 && units[i + 2] == 0x2D && units[i + 3] == 0x2D {
                let start = i
                i += 4
                while i < count {
                    if i + 2 < count && units[i] == 0x2D && units[i + 1] == 0x2D && units[i + 2] == 0x3E {
                        i += 3
                        break
                    }
                    i += 1
                }
                emit(start, i, .comment)
                continue
            }

            // `<!DOCTYPE ...>` or `<?xml ...?>`
            if units[i] == 0x3C && i + 1 < count && (units[i + 1] == 0x21 || units[i + 1] == 0x3F) {
                let start = i
                i += 2
                while i < count && units[i] != 0x3E { i += 1 }
                if i < count { i += 1 }
                emit(start, i, .control)
                continue
            }

            // `<tag ...>` or `</tag>`
            if units[i] == 0x3C && i + 1 < count && (units[i + 1] == 0x2F || isAsciiAlpha(units[i + 1])) {
                if units[i + 1] == 0x2F {
                    emit(i, i + 2, .punctuation)
                    i += 2
                } else {
                    emit(i, i + 1, .punctuation)
                    i += 1
                }
                let tStart = i
                while i < count && (isIdentContinue(units[i]) || units[i] == 0x2D || units[i] == 0x3A) {
                    i += 1
                }
                emit(tStart, i, .tag)

                // Attributes inside tag until `>`
                while i < count && units[i] != 0x3E {
                    if isWhitespace(units[i]) {
                        let s = i
                        while i < count && isWhitespace(units[i]) { i += 1 }
                        emit(s, i, .plain)
                    } else if units[i] == 0x2F && i + 1 < count && units[i + 1] == 0x3E {
                        emit(i, i + 2, .punctuation)
                        i += 2
                        break
                    } else if units[i] == 0x22 || units[i] == 0x27 {
                        let q = units[i]
                        let s = i
                        i += 1
                        while i < count && units[i] != q { i += 1 }
                        if i < count { i += 1 }
                        emit(s, i, .string)
                    } else if units[i] == 0x3D {
                        emit(i, i + 1, .punctuation)
                        i += 1
                    } else if isIdentStart(units[i]) || units[i] == 0x3A {
                        let s = i
                        i += 1
                        while i < count && (isIdentContinue(units[i]) || units[i] == 0x2D || units[i] == 0x3A) { i += 1 }
                        emit(s, i, .property)
                    } else {
                        emit(i, i + 1, .plain)
                        i += 1
                    }
                }
                if i < count && units[i] == 0x3E {
                    emit(i, i + 1, .punctuation)
                    i += 1
                }
                continue
            }

            let start = i
            while i < count && units[i] != 0x3C {
                i += 1
            }
            emit(start, i, .plain)
        }
        return out
    }

    // MARK: - YAML / TOML / INI Lexer

    private static func tokenizeYAML(units: [UInt16]) -> [TokenSpan] {
        let count = units.count
        var out: [TokenSpan] = []

        func emit(_ start: Int, _ end: Int, _ kind: TokenKind) {
            guard end > start else { return }
            out.append(TokenSpan(location: start, length: end - start, kind: kind))
        }

        var lineStart = 0
        while lineStart <= count {
            var lineEnd = lineStart
            while lineEnd < count && units[lineEnd] != 0x0A { lineEnd += 1 }

            var p = lineStart
            while p < lineEnd && (units[p] == 0x20 || units[p] == 0x09) { p += 1 }
            if p > lineStart { emit(lineStart, p, .plain) }

            if p < lineEnd && units[p] == 0x23 { // `# comment`
                emit(p, lineEnd, .comment)
            } else if p < lineEnd && units[p] == 0x5B { // `[section]` in TOML/INI
                emit(p, lineEnd, .type)
            } else if p < lineEnd {
                // Optional `- ` YAML list marker
                if units[p] == 0x2D && p + 1 < lineEnd && units[p + 1] == 0x20 {
                    emit(p, p + 2, .punctuation)
                    p += 2
                }
                // Check for `key:` or `key =`
                var sepIdx: Int?
                var k = p
                while k < lineEnd {
                    let ch = units[k]
                    if ch == 0x23 { break }
                    if ch == 0x3A && (k + 1 == lineEnd || units[k + 1] == 0x20 || units[k + 1] == 0x09) {
                        sepIdx = k
                        break
                    }
                    if ch == 0x3D {
                        sepIdx = k
                        break
                    }
                    k += 1
                }
                if let sep = sepIdx, sep > p {
                    emit(p, sep, .property)
                    emit(sep, sep + 1, .punctuation)
                    p = sep + 1
                }
                // Scan value tokens on rest of line
                while p < lineEnd {
                    let ch = units[p]
                    if ch == 0x20 || ch == 0x09 {
                        let s = p
                        while p < lineEnd && (units[p] == 0x20 || units[p] == 0x09) { p += 1 }
                        emit(s, p, .plain)
                    } else if ch == 0x23 && p > lineStart && (units[p - 1] == 0x20 || units[p - 1] == 0x09) {
                        emit(p, lineEnd, .comment)
                        p = lineEnd
                    } else if ch == 0x22 || ch == 0x27 {
                        let q = ch
                        let s = p
                        p += 1
                        while p < lineEnd {
                            if units[p] == 0x5C && p + 1 < lineEnd { p += 2; continue }
                            if units[p] == q { p += 1; break }
                            p += 1
                        }
                        emit(s, p, .string)
                    } else if isAsciiDigit(ch) || (ch == 0x2D && p + 1 < lineEnd && isAsciiDigit(units[p + 1])) {
                        let s = p
                        p += 1
                        while p < lineEnd && (isAsciiDigit(units[p]) || units[p] == 0x2E || units[p] == 0x5F) { p += 1 }
                        emit(s, p, .number)
                    } else {
                        let s = p
                        while p < lineEnd && units[p] != 0x20 && units[p] != 0x09 && units[p] != 0x23 { p += 1 }
                        let len = p - s
                        if len <= 5 {
                            var str = ""
                            for u in units[s..<p] { str.unicodeScalars.append(UnicodeScalar(u) ?? " ") }
                            let low = str.lowercased()
                            if low == "true" || low == "false" || low == "null" || low == "yes" || low == "no" || low == "~" {
                                emit(s, p, .keyword)
                            } else {
                                emit(s, p, .string)
                            }
                        } else {
                            emit(s, p, .string)
                        }
                    }
                }
            }

            if lineEnd < count {
                emit(lineEnd, lineEnd + 1, .plain)
                lineStart = lineEnd + 1
            } else {
                break
            }
        }
        return out
    }

    // MARK: - Unified Diff & Raw Markdown Lexers

    private static func tokenizeDiff(units: [UInt16]) -> [TokenSpan] {
        let count = units.count
        var out: [TokenSpan] = []
        var lineStart = 0
        while lineStart <= count {
            var lineEnd = lineStart
            while lineEnd < count && units[lineEnd] != 0x0A { lineEnd += 1 }
            if lineEnd > lineStart {
                let first = units[lineStart]
                let kind: TokenKind
                if first == 0x40 && lineStart + 1 < lineEnd && units[lineStart + 1] == 0x40 { // `@@`
                    kind = .diffMeta
                } else if first == 0x2B { // `+`
                    let isHeader = lineStart + 2 < lineEnd && units[lineStart + 1] == 0x2B && units[lineStart + 2] == 0x2B
                    kind = isHeader ? .diffMeta : .diffAdd
                } else if first == 0x2D { // `-`
                    let isHeader = lineStart + 2 < lineEnd && units[lineStart + 1] == 0x2D && units[lineStart + 2] == 0x2D
                    kind = isHeader ? .diffMeta : .diffDel
                } else {
                    kind = .plain
                }
                out.append(TokenSpan(location: lineStart, length: lineEnd - lineStart, kind: kind))
            }
            if lineEnd < count {
                out.append(TokenSpan(location: lineEnd, length: 1, kind: .plain))
                lineStart = lineEnd + 1
            } else {
                break
            }
        }
        return out
    }

    private static func tokenizeMarkdown(units: [UInt16]) -> [TokenSpan] {
        let count = units.count
        var out: [TokenSpan] = []
        var lineStart = 0
        var inFence = false
        while lineStart <= count {
            var lineEnd = lineStart
            while lineEnd < count && units[lineEnd] != 0x0A { lineEnd += 1 }
            var p = lineStart
            while p < lineEnd && units[p] == 0x20 { p += 1 }
            if p + 2 < lineEnd && units[p] == 0x60 && units[p + 1] == 0x60 && units[p + 2] == 0x60 {
                inFence.toggle()
                out.append(TokenSpan(location: lineStart, length: lineEnd - lineStart, kind: .control))
            } else if inFence {
                out.append(TokenSpan(location: lineStart, length: lineEnd - lineStart, kind: .string))
            } else if p < lineEnd && units[p] == 0x23 {
                out.append(TokenSpan(location: lineStart, length: lineEnd - lineStart, kind: .keyword))
            } else if p < lineEnd && units[p] == 0x3E {
                out.append(TokenSpan(location: lineStart, length: lineEnd - lineStart, kind: .comment))
            } else if lineEnd > lineStart {
                out.append(TokenSpan(location: lineStart, length: lineEnd - lineStart, kind: .plain))
            }
            if lineEnd < count {
                out.append(TokenSpan(location: lineEnd, length: 1, kind: .plain))
                lineStart = lineEnd + 1
            } else {
                break
            }
        }
        return out
    }

    // MARK: - Character Classification & Language Keyword Tables

    @inline(__always) private static func isWhitespace(_ u: UInt16) -> Bool {
        u == 0x20 || u == 0x09 || u == 0x0A || u == 0x0D
    }

    @inline(__always) private static func isAsciiDigit(_ u: UInt16) -> Bool {
        u >= 0x30 && u <= 0x39
    }

    @inline(__always) private static func isHexDigit(_ u: UInt16) -> Bool {
        (u >= 0x30 && u <= 0x39) || (u >= 0x41 && u <= 0x46) || (u >= 0x61 && u <= 0x66)
    }

    @inline(__always) private static func isAsciiAlpha(_ u: UInt16) -> Bool {
        (u >= 0x41 && u <= 0x5A) || (u >= 0x61 && u <= 0x7A)
    }

    @inline(__always) private static func isIdentStart(_ u: UInt16) -> Bool {
        isAsciiAlpha(u) || u == 0x5F || u == 0x24
    }

    @inline(__always) private static func isIdentContinue(_ u: UInt16) -> Bool {
        isIdentStart(u) || isAsciiDigit(u)
    }

    private static func isUpperCamelCaseType(_ word: String) -> Bool {
        guard let first = word.unicodeScalars.first,
              first.value >= 0x41 && first.value <= 0x5A else {
            return false
        }
        return word.unicodeScalars.contains { $0.value >= 0x61 && $0.value <= 0x7A }
    }

    private static func isAllCapsConstant(_ word: String) -> Bool {
        guard word.count >= 2 else { return false }
        var hasUpper = false
        for s in word.unicodeScalars {
            if s.value >= 0x41 && s.value <= 0x5A {
                hasUpper = true
            } else if s.value == 0x5F || (s.value >= 0x30 && s.value <= 0x39) {
                continue
            } else {
                return false
            }
        }
        return hasUpper
    }

    private static func canStartJSRegex(prevChar: UInt16, prevWord: String) -> Bool {
        if !prevWord.isEmpty {
            return ["return", "case", "throw", "typeof", "void", "delete", "in", "of", "yield", "await"].contains(prevWord)
        }
        if prevChar == 0 { return true }
        // `(`, `[`, `{`, `=`, `:`, `,`, `;`, `!`, `&`, `|`, `?`, `+`, `-`, `~`, `^`
        return [0x28, 0x5B, 0x7B, 0x3D, 0x3A, 0x2C, 0x3B, 0x21, 0x26, 0x7C, 0x3F, 0x2B, 0x2D, 0x7E, 0x5E].contains(prevChar)
    }

    private static func escapeHTML(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    // MARK: - Keyword Sets

    private static func controlKeywords(for lang: Language) -> Set<String> {
        switch lang {
        case .swift:
            return ["import", "return", "if", "else", "guard", "switch", "case", "default", "for", "while", "repeat", "do", "in", "break", "continue", "fallthrough", "try", "catch", "throw", "throws", "rethrows", "defer", "async", "await", "where"]
        case .javascript:
            return ["import", "export", "from", "as", "return", "if", "else", "switch", "case", "default", "for", "while", "do", "in", "of", "break", "continue", "try", "catch", "finally", "throw", "async", "await", "yield", "with"]
        case .python:
            return ["import", "from", "as", "return", "if", "elif", "else", "for", "while", "in", "break", "continue", "try", "except", "finally", "raise", "with", "async", "await", "yield", "pass", "assert", "match", "case", "del"]
        case .go:
            return ["package", "import", "return", "if", "else", "switch", "case", "default", "for", "range", "break", "continue", "fallthrough", "goto", "defer", "go", "select"]
        case .rust:
            return ["use", "return", "if", "else", "match", "for", "while", "loop", "in", "break", "continue", "async", "await", "where", "move"]
        case .cFamily:
            return ["using", "import", "package", "return", "if", "else", "switch", "case", "default", "for", "foreach", "while", "do", "in", "break", "continue", "goto", "try", "catch", "finally", "throw", "throws", "async", "await", "yield", "when"]
        case .shell:
            return ["if", "then", "else", "elif", "fi", "for", "while", "until", "do", "done", "case", "esac", "in", "return", "exit", "break", "continue", "source", "FROM", "RUN", "CMD", "ENTRYPOINT", "COPY", "ADD", "ENV", "ARG", "WORKDIR", "EXPOSE", "VOLUME", "USER"]
        case .sql:
            return ["select", "from", "where", "join", "inner", "left", "right", "full", "outer", "on", "group", "by", "order", "having", "limit", "offset", "insert", "into", "values", "update", "set", "delete", "create", "alter", "drop", "union", "all", "distinct", "case", "when", "then", "else", "end", "as", "with", "returning"]
        default:
            return []
        }
    }

    private static func keywords(for lang: Language) -> Set<String> {
        switch lang {
        case .swift:
            return ["func", "let", "var", "struct", "class", "enum", "protocol", "extension", "actor", "typealias", "associatedtype", "init", "deinit", "subscript", "operator", "precedencegroup", "private", "fileprivate", "internal", "public", "open", "package", "static", "final", "override", "mutating", "nonmutating", "lazy", "weak", "unowned", "inout", "some", "any", "is", "as", "true", "false", "nil", "self", "Self", "super", "convenience", "required", "optional", "indirect", "consuming", "borrowing", "sending"]
        case .javascript:
            return ["const", "let", "var", "function", "class", "extends", "implements", "interface", "type", "enum", "namespace", "declare", "readonly", "public", "private", "protected", "static", "abstract", "override", "new", "delete", "typeof", "instanceof", "keyof", "infer", "satisfies", "void", "this", "super", "true", "false", "null", "undefined", "NaN", "Infinity", "get", "set", "constructor"]
        case .python:
            return ["def", "class", "lambda", "and", "or", "not", "is", "None", "True", "False", "self", "cls", "global", "nonlocal", "type"]
        case .go:
            return ["func", "var", "const", "type", "struct", "interface", "map", "chan", "true", "false", "nil", "iota", "make", "new", "len", "cap", "append", "copy", "delete", "close", "panic", "recover"]
        case .rust:
            return ["fn", "let", "mut", "const", "static", "struct", "enum", "trait", "impl", "type", "mod", "pub", "crate", "super", "self", "Self", "unsafe", "extern", "dyn", "ref", "as", "true", "false"]
        case .cFamily:
            return ["class", "struct", "enum", "interface", "record", "namespace", "protocol", "implementation", "property", "synthesize", "public", "private", "protected", "internal", "static", "final", "const", "readonly", "volatile", "virtual", "override", "abstract", "sealed", "partial", "extern", "inline", "constexpr", "template", "typename", "typedef", "auto", "var", "val", "fun", "object", "companion", "data", "new", "delete", "sizeof", "typeof", "nameof", "is", "as", "this", "base", "super", "self", "true", "false", "null", "nullptr", "nil", "YES", "NO", "void", "bool", "boolean", "char", "byte", "short", "int", "long", "float", "double", "decimal", "string", "unsigned", "signed", "delegate", "event", "get", "set", "init"]
        case .shell:
            return ["export", "local", "readonly", "declare", "typeset", "unset", "set", "shift", "function", "alias", "echo", "printf", "eval", "exec", "trap", "wait", "true", "false"]
        case .json:
            return ["true", "false", "null"]
        case .css:
            return ["important", "inherit", "initial", "unset", "none", "auto", "solid", "flex", "grid", "block", "inline", "inline-block", "inline-flex", "relative", "absolute", "fixed", "sticky", "hidden", "visible", "scroll", "pointer", "center", "nowrap", "pre", "bold", "normal", "italic", "transparent", "currentColor"]
        case .sql:
            return ["table", "view", "index", "primary", "key", "foreign", "references", "constraint", "unique", "not", "null", "default", "and", "or", "in", "exists", "between", "like", "ilike", "is", "true", "false", "asc", "desc", "count", "sum", "avg", "min", "max", "coalesce", "cast"]
        default:
            return []
        }
    }

    private static func builtinTypes(for lang: Language) -> Set<String> {
        switch lang {
        case .swift:
            return ["String", "Substring", "Character", "Int", "Int8", "Int16", "Int32", "Int64", "UInt", "UInt8", "UInt16", "UInt32", "UInt64", "Double", "Float", "Bool", "CGFloat", "CGPoint", "CGSize", "CGRect", "NSPoint", "NSSize", "NSRect", "NSRange", "Data", "Date", "URL", "URLComponents", "URLRequest", "UUID", "Array", "Dictionary", "Set", "Result", "Optional", "Error", "Never", "Void", "Any", "AnyObject", "Task", "MainActor", "DispatchQueue", "NotificationCenter", "UserDefaults", "FileManager", "NSString", "NSAttributedString", "NSMutableAttributedString", "NSObject", "NSView", "NSViewController", "NSWindow", "NSColor", "NSFont", "NSImage", "NSButton", "NSTextField", "NSTableView", "NSScrollView", "WKWebView", "UIView", "UIViewController", "UIColor", "UIFont", "UIImage", "UILabel", "UIButton"]
        case .javascript:
            return ["Array", "Object", "String", "Number", "Boolean", "Symbol", "BigInt", "Promise", "Map", "Set", "WeakMap", "WeakSet", "Date", "RegExp", "Error", "TypeError", "URL", "URLSearchParams", "Buffer", "Uint8Array", "Int32Array", "Float64Array", "Record", "Partial", "Required", "Readonly", "Pick", "Omit", "Exclude", "Extract", "ReturnType", "any", "unknown", "never", "string", "number", "boolean", "bigint", "symbol", "object"]
        case .python:
            return ["int", "float", "str", "bytes", "bool", "list", "dict", "set", "tuple", "frozenset", "object", "Exception", "ValueError", "TypeError", "KeyError", "RuntimeError", "Any", "Optional", "Union", "List", "Dict", "Set", "Tuple", "Callable", "Sequence", "Iterable"]
        case .go:
            return ["string", "bool", "int", "int8", "int16", "int32", "int64", "uint", "uint8", "uint16", "uint32", "uint64", "uintptr", "byte", "rune", "float32", "float64", "complex64", "complex128", "error", "any"]
        case .rust:
            return ["bool", "char", "str", "i8", "i16", "i32", "i64", "i128", "isize", "u8", "u16", "u32", "u64", "u128", "usize", "f32", "f64", "String", "Vec", "Box", "Rc", "Arc", "Option", "Result", "Some", "None", "Ok", "Err", "HashMap", "HashSet", "BTreeMap", "Cow"]
        case .sql:
            return ["int", "integer", "bigint", "smallint", "serial", "bigserial", "numeric", "decimal", "real", "double", "float", "boolean", "bool", "char", "varchar", "text", "json", "jsonb", "uuid", "date", "time", "timestamp", "timestamptz", "bytea", "blob"]
        default:
            return []
        }
    }
}
