import Foundation

/// Cross-platform (macOS + iOS) offline HTML builder for rendering rich Markdown documents
/// (with server-resolved inline SVGs/images, scrollable GFM tables, alerts & code blocks)
/// and interactive zoomable vector SVGs / raster images inside a sandboxed `WKWebView`.
enum PierDocumentHTMLBuilder {

    // MARK: - Interactive Vector SVG & Raster Image Viewer

    static func buildMediaViewerHTML(
        art: AgyArtifactContentResponse,
        isDark: Bool
    ) -> String {
        let dataURI: String
        if art.kind == "svg" {
            let b64 = Data(art.content.utf8).base64EncodedString()
            dataURI = "data:image/svg+xml;base64,\(b64)"
        } else if art.encoding == "base64" {
            dataURI = "data:\(art.mimeType);base64,\(art.content)"
        } else {
            dataURI = ""
        }

        let bg = isDark ? "#0d0e11" : "#f6f7f9"
        let fg = isDark ? "#e6e8ec" : "#181a1f"
        let barBg = isDark ? "rgba(26, 28, 34, 0.88)" : "rgba(255, 255, 255, 0.90)"
        let border = isDark ? "rgba(255,255,255,0.14)" : "rgba(0,0,0,0.12)"

        return """
        <!doctype html>
        <html>
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=6.0, user-scalable=yes">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src data:; style-src 'unsafe-inline'; script-src 'unsafe-inline';">
        <style>
          * { box-sizing: border-box; }
          html, body {
            margin: 0; padding: 0; width: 100%; height: 100%;
            background: \(bg); color: \(fg);
            font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif;
            overflow: auto;
            -webkit-font-smoothing: antialiased;
          }
          body.light-canvas #stage-card {
            background: #ffffff;
            box-shadow: 0 4px 20px rgba(0,0,0,0.28);
          }
          #viewport {
            min-width: 100%; min-height: 100%;
            display: flex; align-items: center; justify-content: center;
            padding: 16px 16px 56px 16px;
          }
          #stage-card {
            border-radius: 10px;
            padding: 8px;
            transition: background 0.16s ease;
            display: inline-flex;
            align-items: center;
            justify-content: center;
          }
          #media {
            display: block;
            max-width: none;
            height: auto;
            border-radius: 6px;
            user-select: none;
            -webkit-user-drag: none;
          }
          #media.fit-mode {
            width: 100%;
            max-width: calc(100vw - 48px);
            max-height: calc(100vh - 76px);
            object-fit: contain;
          }
          #toolbar {
            position: fixed; right: 14px; bottom: 12px; z-index: 20;
            display: flex; align-items: center; gap: 4px;
            padding: 4px 6px;
            background: \(barBg);
            border: 0.5px solid \(border);
            border-radius: 999px;
            backdrop-filter: blur(14px);
            -webkit-backdrop-filter: blur(14px);
            box-shadow: 0 4px 16px rgba(0,0,0,0.22);
            font-size: 11.5px;
          }
          #toolbar button {
            appearance: none; border: none; background: transparent;
            color: \(fg); font-size: 11.5px; font-weight: 500;
            padding: 4px 8px; border-radius: 999px; cursor: pointer;
          }
          #toolbar button:hover { background: rgba(128,128,128,0.18); }
          #zoom-label { min-width: 40px; text-align: center; opacity: 0.78; font-variant-numeric: tabular-nums; }
          .sep { width: 1px; height: 12px; background: \(border); margin: 0 2px; }
        </style>
        </head>
        <body>
          <div id="viewport">
            <div id="stage-card">
              <img id="media" class="fit-mode" src="\(dataURI)" alt="\(escapeHTML(art.name))" />
            </div>
          </div>
          <div id="toolbar">
            <button type="button" onclick="stepZoom(-0.25)" title="缩小">−</button>
            <span id="zoom-label">适应</span>
            <button type="button" onclick="stepZoom(0.25)" title="放大">＋</button>
            <button type="button" onclick="setFit()" title="适应面板宽度">适应</button>
            <button type="button" onclick="setNatural()" title="原始 1:1 尺寸">1:1</button>
            <span class="sep"></span>
            <button type="button" onclick="toggleCanvas()" title="切换透明图片衬底">衬底</button>
          </div>
          <script>
            const img = document.getElementById('media');
            const lbl = document.getElementById('zoom-label');
            let mode = 'fit';
            let scale = 1.0;

            function applyZoom() {
              if (mode === 'fit') {
                img.classList.add('fit-mode');
                img.style.width = '';
                lbl.textContent = '适应';
              } else {
                img.classList.remove('fit-mode');
                const baseW = img.naturalWidth || Math.max(320, window.innerWidth - 48);
                img.style.width = Math.round(baseW * scale) + 'px';
                lbl.textContent = Math.round(scale * 100) + '%';
              }
            }
            function setFit() { mode = 'fit'; applyZoom(); }
            function setNatural() { mode = 'scale'; scale = 1.0; applyZoom(); }
            function stepZoom(delta) {
              if (mode === 'fit') {
                const baseW = img.naturalWidth || Math.max(320, window.innerWidth - 48);
                const curW = img.getBoundingClientRect().width || baseW;
                scale = curW / baseW;
                mode = 'scale';
              }
              scale = Math.min(5.0, Math.max(0.2, Math.round((scale + delta) * 20) / 20));
              applyZoom();
            }
            function toggleCanvas() {
              document.body.classList.toggle('light-canvas');
            }
          </script>
        </body>
        </html>
        """
    }

    // MARK: - Syntax-Highlighted Code & Raw Source Viewer (macOS Right Panel & iOS Sheet)

    private static let feishuInlineSVG = #"<svg class="inline-feishu-icon" width="1em" height="1em" viewBox="0 0 24 24" fill="none" xmlns="http://www.w3.org/2000/svg" data-icon="FileLinkWordOutlined"><path d="M4 3h12.595c.93 0 1.806.355 2.439.96A3.07 3.07 0 0 1 20 6.176V21H7.405a3.53 3.53 0 0 1-2.439-.96A3.068 3.068 0 0 1 4 17.823V3ZM3 1a1 1 0 0 0-1 1v15.823c0 1.373.57 2.69 1.583 3.66A5.529 5.529 0 0 0 7.405 23H21a1 1 0 0 0 1-1V6.176a5.07 5.07 0 0 0-1.583-3.66A5.53 5.53 0 0 0 16.595 1H3Z" fill="currentColor"></path><path d="M6.75 8a1 1 0 0 1 1-1h8.5a1 1 0 1 1 0 2h-8.5a1 1 0 0 1-1-1Zm0 4a1 1 0 0 1 1-1h8.5a1 1 0 1 1 0 2h-8.5a1 1 0 0 1-1-1Zm0 4a1 1 0 0 1 1-1h4.5a1 1 0 1 1 0 2h-4.5a1 1 0 0 1-1-1Z" fill="currentColor"></path></svg>"#

    static func buildCodeViewerHTML(
        art: AgyArtifactContentResponse,
        lineRange: (start: Int, end: Int)? = nil,
        isDark: Bool,
        customFontFamily: String = "",
        codeFontSize: CGFloat = 13.0
    ) -> String {
        let highlightedLines = PierSyntaxHighlighter.highlightLinesHTML(
            code: art.content,
            languageHint: art.name
        )

        let bg = isDark ? "#0d0e11" : "#ffffff"
        let fg = isDark ? "#e6edf3" : "#1f2328"
        let gutterBg = isDark ? "#0d0e11" : "#ffffff"
        let gutterFg = isDark ? "#5c6473" : "#8c959f"
        let gutterBorder = isDark ? "rgba(255,255,255,0.06)" : "rgba(0,0,0,0.06)"
        let hlRowBg = isDark ? "rgba(86, 156, 214, 0.16)" : "rgba(11, 99, 206, 0.10)"
        let hlGutterBg = isDark ? "#172636" : "#e8f2ff"
        let hlGutterFg = isDark ? "#8cc4ff" : "#0b63ce"
        let hlAccent = isDark ? "#58a6ff" : "#0b63ce"
        let selectionBg = isDark ? "rgba(88, 166, 255, 0.28)" : "rgba(11, 99, 206, 0.20)"

        let customFontCSS = customFontFamily.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? ""
            : "\"\(escapeCSSString(customFontFamily))\","

        var rowsHTML = ""
        rowsHTML.reserveCapacity(art.content.utf8.count + highlightedLines.count * 68)
        for (idx, lineHTML) in highlightedLines.enumerated() {
            let lineNo = idx + 1
            let isHL: Bool
            if let r = lineRange {
                isHL = (lineNo >= r.start && lineNo <= r.end)
            } else {
                isHL = false
            }
            let rowCls = isHL ? " class=\"hl\"" : ""
            let body = lineHTML.isEmpty ? "&#8203;" : lineHTML
            rowsHTML += "<tr id=\"L\(lineNo)\"\(rowCls)><td class=\"ln\">\(lineNo)</td><td class=\"lc\">\(body)</td></tr>\n"
        }

        let scrollTargetLine = lineRange?.start ?? 0
        let truncatedBanner = art.truncated
            ? "<div class=\"trunc-note\">已加载前 \(art.content.utf8.count / 1024) KB 预览（原文件共 \(art.sizeBytes / 1024) KB）</div>"
            : ""

        return """
        <!doctype html>
        <html>
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=5.0">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline';">
        <style>
          * { box-sizing: border-box; }
          html, body {
            margin: 0; padding: 0;
            background: \(bg); color: \(fg);
            font-family: \(customFontCSS) "SF Mono", ui-monospace, Menlo, Monaco, monospace;
            font-size: \(String(format: "%.1f", codeFontSize))px;
            line-height: 1.56;
            -webkit-font-smoothing: antialiased;
            -webkit-text-size-adjust: 100%;
          }
          ::selection { background: \(selectionBg); }
          .code-scroll {
            width: 100%;
            padding: 10px 0 28px 0;
          }
          table.code-table {
            width: 100%;
            border-collapse: collapse;
            border-spacing: 0;
            tab-size: 4;
          }
          td.ln {
            position: sticky;
            left: 0;
            z-index: 2;
            width: 1%;
            min-width: 44px;
            padding: 0 12px 0 12px;
            text-align: right;
            vertical-align: top;
            color: \(gutterFg);
            background: \(gutterBg);
            border-right: 0.5px solid \(gutterBorder);
            font-variant-numeric: tabular-nums;
            user-select: none;
            -webkit-user-select: none;
            white-space: nowrap;
          }
          td.lc {
            padding: 0 18px 0 14px;
            vertical-align: top;
            white-space: pre;
            color: \(fg);
          }
          tr.hl td.lc {
            background: \(hlRowBg);
          }
          tr.hl td.ln {
            background: \(hlGutterBg);
            color: \(hlGutterFg);
            font-weight: 600;
            box-shadow: inset 2.5px 0 0 \(hlAccent);
          }
          .trunc-note {
            margin: 8px 14px 0 14px;
            padding: 6px 10px;
            font-size: 11.5px;
            opacity: 0.72;
          }
        \(PierSyntaxHighlighter.syntaxCSS(isDark: isDark))
        </style>
        </head>
        <body>
          <div class="code-scroll">
            <table class="code-table"><tbody>
        \(rowsHTML)
            </tbody></table>
            \(truncatedBanner)
          </div>
          <script>
            (function() {
              const target = \(scrollTargetLine);
              if (target > 0) {
                const el = document.getElementById('L' + target);
                if (el) {
                  requestAnimationFrame(function() {
                    el.scrollIntoView({ block: 'center', behavior: 'instant' });
                  });
                }
              }
            })();
          </script>
        </body>
        </html>
        """
    }

    // MARK: - Rich GFM Markdown Document HTML Builder

    static func buildMarkdownHTML(
        art: AgyArtifactContentResponse,
        isDark: Bool,
        customFontFamily: String = "",
        baseFontSize: CGFloat = 14.0
    ) -> String {
        let embedded = art.embeddedAssets ?? [:]
        let bodyHTML = renderMarkdownBody(art.content, embeddedAssets: embedded)

        let bg = isDark ? "#0d0e11" : "#f8f9fb"
        let fg = isDark ? "#eef0f4" : "#14171f"
        let fgMuted = isDark ? "#9aa1ae" : "#5b6270"
        let surface = isDark ? "#15171c" : "#ffffff"
        let surfaceAlt = isDark ? "rgba(255,255,255,0.04)" : "rgba(0,0,0,0.03)"
        let border = isDark ? "rgba(255,255,255,0.12)" : "rgba(0,0,0,0.11)"
        let linkColor = isDark ? "#5ea8ff" : "#0b63ce"
        let codePillBg = isDark ? "rgba(77, 158, 255, 0.16)" : "rgba(20, 110, 235, 0.10)"
        let codePillBorder = isDark ? "rgba(115, 185, 255, 0.24)" : "rgba(20, 110, 235, 0.18)"
        let codePillFg = isDark ? "#7bc0ff" : "#0a58be"

        let customFontCSS = customFontFamily.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? ""
            : "\"\(escapeCSSString(customFontFamily))\","

        return """
        <!doctype html>
        <html>
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=5.0">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src data: https: http:; style-src 'unsafe-inline'; script-src 'unsafe-inline';">
        <style>
          * { box-sizing: border-box; }
          html, body {
            margin: 0; padding: 0;
            background: \(bg); color: \(fg);
            font-family: \(customFontCSS) -apple-system, BlinkMacSystemFont, "SF Pro Text", "PingFang SC", sans-serif;
            font-size: \(String(format: "%.1f", baseFontSize))px;
            line-height: 1.62;
            -webkit-font-smoothing: antialiased;
            word-wrap: break-word;
          }
          .doc-wrap {
            padding: 16px 18px 40px 18px;
            max-width: 960px;
            margin: 0 auto;
          }
          h1, h2, h3, h4, h5, h6 {
            margin: 1.2em 0 0.5em 0;
            font-weight: 650;
            line-height: 1.32;
            color: \(fg);
          }
          h1:first-child, h2:first-child, h3:first-child { margin-top: 0.15em; }
          h1 { font-size: 1.38em; padding-bottom: 0.28em; border-bottom: 0.5px solid \(border); }
          h2 { font-size: 1.20em; padding-bottom: 0.22em; border-bottom: 0.5px solid \(border); }
          h3 { font-size: 1.08em; }
          h4, h5, h6 { font-size: 1.0em; }
          p { margin: 0.55em 0; }
          a { color: \(linkColor); text-decoration: none; }
          a:hover { text-decoration: underline; }
          hr { border: none; border-top: 0.5px solid \(border); margin: 16px 0; }
          ul, ol { margin: 0.5em 0; padding-left: 1.45em; }
          li { margin: 0.24em 0; }
          li.task-item { list-style: none; margin-left: -1.2em; }
          li.task-item input { margin-right: 6px; vertical-align: middle; }
          code.inline-code {
            font-family: \(customFontCSS) "SF Mono", ui-monospace, Menlo, monospace;
            font-size: 0.90em;
            background: \(codePillBg);
            border: 0.5px solid \(codePillBorder);
            color: \(codePillFg);
            padding: 1px 5.5px;
            border-radius: 5.5px;
          }
          .code-card {
            margin: 10px 0;
            background: \(surface);
            border: 0.5px solid \(border);
            border-radius: 10px;
            overflow: hidden;
          }
          .code-head {
            display: flex; align-items: center; justify-content: space-between;
            padding: 5px 11px;
            font-size: 11px;
            color: \(fgMuted);
            background: \(surfaceAlt);
            border-bottom: 0.5px solid \(border);
            font-family: "SF Mono", ui-monospace, Menlo, monospace;
          }
          .code-card pre {
            margin: 0; padding: 11px 13px;
            overflow-x: auto;
            font-family: \(customFontCSS) "SF Mono", ui-monospace, Menlo, monospace;
            font-size: 0.88em;
            line-height: 1.5;
          }
          .table-wrap {
            margin: 10px 0;
            overflow-x: auto;
            border: 0.5px solid \(border);
            border-radius: 10px;
            background: \(surface);
          }
          table {
            width: 100%;
            border-collapse: collapse;
            font-size: 0.92em;
          }
          th, td {
            padding: 8px 11px;
            text-align: left;
            vertical-align: top;
            border-bottom: 0.5px solid \(border);
            border-right: 0.5px solid \(border);
          }
          th:last-child, td:last-child { border-right: none; }
          tr:last-child td { border-bottom: none; }
          th {
            background: \(surfaceAlt);
            font-weight: 600;
            white-space: nowrap;
          }
          blockquote {
            margin: 10px 0;
            padding: 6px 12px;
            border-left: 3px solid \(linkColor);
            background: \(surfaceAlt);
            border-radius: 0 8px 8px 0;
            color: \(fgMuted);
          }
          .gfm-alert {
            margin: 10px 0;
            padding: 9px 12px;
            border-left: 3.5px solid \(linkColor);
            background: \(surfaceAlt);
            border-radius: 0 8px 8px 0;
          }
          .gfm-alert-title {
            font-size: 0.88em;
            font-weight: 650;
            margin-bottom: 3px;
          }
          .gfm-alert.note { border-left-color: #4c9aff; }
          .gfm-alert.note .gfm-alert-title { color: #5ea8ff; }
          .gfm-alert.tip { border-left-color: #36b37e; }
          .gfm-alert.tip .gfm-alert-title { color: #36b37e; }
          .gfm-alert.important { border-left-color: #9f7aea; }
          .gfm-alert.important .gfm-alert-title { color: #b794f4; }
          .gfm-alert.warning { border-left-color: #f59e0b; }
          .gfm-alert.warning .gfm-alert-title { color: #fbbf24; }
          .gfm-alert.caution { border-left-color: #ef4444; }
          .gfm-alert.caution .gfm-alert-title { color: #f87171; }
          figure.md-figure {
            margin: 12px 0;
            padding: 10px;
            background: \(surface);
            border: 0.5px solid \(border);
            border-radius: 10px;
            text-align: center;
          }
          figure.md-figure img, p img {
            max-width: 100%;
            height: auto;
            border-radius: 6px;
            cursor: zoom-in;
          }
          figure.md-figure figcaption {
            margin-top: 6px;
            font-size: 0.84em;
            color: \(fgMuted);
          }
          #lightbox {
            display: none;
            position: fixed; inset: 0; z-index: 99;
            background: rgba(8, 9, 12, 0.92);
            overflow: auto;
            padding: 20px;
            cursor: zoom-out;
          }
          #lightbox.open {
            display: flex; align-items: center; justify-content: center;
          }
          #lightbox img {
            max-width: none;
            width: auto;
            max-height: none;
            border-radius: 8px;
          }
          .inline-feishu-icon {
            display: inline-block;
            width: 1.05em;
            height: 1.05em;
            vertical-align: -0.16em;
            margin-right: 0.24em;
            color: #4C88FF;
          }
        \(PierSyntaxHighlighter.syntaxCSS(isDark: isDark))
        </style>
        </head>
        <body>
          <div class="doc-wrap">
            \(bodyHTML)
          </div>
          <div id="lightbox" onclick="this.classList.remove('open')">
            <img id="lightbox-img" src="" alt="" />
          </div>
          <script>
            document.addEventListener('click', function(e) {
              const img = e.target.closest('.doc-wrap img');
              if (img && img.src) {
                e.preventDefault();
                const lb = document.getElementById('lightbox');
                const lbImg = document.getElementById('lightbox-img');
                lbImg.src = img.src;
                lb.classList.add('open');
              }
            });
            document.addEventListener('keydown', function(e) {
              if (e.key === 'Escape') document.getElementById('lightbox').classList.remove('open');
            });
          </script>
        </body>
        </html>
        """
    }

    // MARK: - Pure Swift GFM Markdown -> HTML Converter

    private static func resolveEmbeddedAsset(_ rawSrc: String, embedded: [String: String]) -> String {
        let trimmed = rawSrc.trimmingCharacters(in: .whitespacesAndNewlines)
        if let exact = embedded[trimmed] { return exact }
        if let decoded = trimmed.removingPercentEncoding, let hit = embedded[decoded] { return hit }
        let cleanRel = trimmed.hasPrefix("./") ? String(trimmed.dropFirst(2)) : "./\(trimmed)"
        if let hit = embedded[cleanRel] { return hit }
        let base = (trimmed as NSString).lastPathComponent
        if !base.isEmpty {
            let matches = embedded.filter { ($0.key as NSString).lastPathComponent == base }
            if matches.count == 1, let first = matches.first {
                return first.value
            }
        }
        return trimmed
    }

    private static func renderMarkdownBody(_ markdown: String, embeddedAssets: [String: String]) -> String {
        let normalized = markdown.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        var out: [String] = []
        var i = 0

        let standaloneImgRe = try? NSRegularExpression(
            pattern: #"^!\[([^\]]*)\]\(\s*(?:<([^>\n]+)>|([^)\s\n]+))(?:\s+["']([^"']*)["'])?\s*\)$"#
        )

        while i < lines.count {
            let line = lines[i]
            let stripped = line.trimmingCharacters(in: .whitespaces)

            if stripped.isEmpty {
                i += 1
                continue
            }

            // 1. Fenced code block
            if stripped.hasPrefix("```") || stripped.hasPrefix("~~~") {
                let ch = stripped.first!
                let fenceLen = stripped.prefix(while: { $0 == ch }).count
                let fence = String(repeating: ch, count: max(3, fenceLen))
                let lang = String(stripped.dropFirst(fenceLen)).trimmingCharacters(in: .whitespaces)
                var codeLines: [String] = []
                i += 1
                while i < lines.count {
                    let cur = lines[i]
                    let cs = cur.trimmingCharacters(in: .whitespaces)
                    if cs.hasPrefix(fence) && cs.dropFirst(fence.count).trimmingCharacters(in: .whitespaces).isEmpty {
                        i += 1
                        break
                    }
                    codeLines.append(cur)
                    i += 1
                }
                let headHTML = lang.isEmpty ? "" : "<div class=\"code-head\"><span>\(escapeHTML(lang))</span></div>"
                let highlightedCode = PierSyntaxHighlighter.highlightBlockHTML(
                    code: codeLines.joined(separator: "\n"),
                    languageHint: lang
                )
                out.append("<div class=\"code-card\">\(headHTML)<pre><code>\(highlightedCode)</code></pre></div>")
                continue
            }

            // 2. Horizontal rule
            if stripped == "---" || stripped == "***" || stripped == "___" {
                out.append("<hr />")
                i += 1
                continue
            }

            // 3. ATX Heading (# .. ######)
            if stripped.hasPrefix("#") {
                let hashes = stripped.prefix(while: { $0 == "#" }).count
                if hashes >= 1 && hashes <= 6 {
                    let after = stripped.dropFirst(hashes)
                    if after.isEmpty || after.first == " " {
                        let title = after.trimmingCharacters(in: .whitespaces)
                        out.append("<h\(hashes)>\(renderInlineHTML(title, embeddedAssets: embeddedAssets))</h\(hashes)>")
                        i += 1
                        continue
                    }
                }
            }

            // 4. Standalone image figure `![alt](src)`
            if let re = standaloneImgRe {
                let ns = stripped as NSString
                if let m = re.firstMatch(in: stripped, range: NSRange(location: 0, length: ns.length)) {
                    let alt = m.range(at: 1).location != NSNotFound ? ns.substring(with: m.range(at: 1)) : ""
                    let raw1 = m.range(at: 2).location != NSNotFound ? ns.substring(with: m.range(at: 2)) : ""
                    let raw2 = m.range(at: 3).location != NSNotFound ? ns.substring(with: m.range(at: 3)) : ""
                    let rawSrc = raw1.isEmpty ? raw2 : raw1
                    let resolvedSrc = resolveEmbeddedAsset(rawSrc, embedded: embeddedAssets)
                    let captionHTML = alt.isEmpty ? "" : "<figcaption>\(escapeHTML(alt))</figcaption>"
                    out.append("<figure class=\"md-figure\"><img src=\"\(escapeAttr(resolvedSrc))\" alt=\"\(escapeAttr(alt))\" />\(captionHTML)</figure>")
                    i += 1
                    continue
                }
            }

            // 5. GFM Pipe Table
            if i + 1 < lines.count,
               isPipeRow(stripped),
               isPipeSeparator(lines[i + 1].trimmingCharacters(in: .whitespaces)) {
                let headers = splitPipeCells(stripped)
                i += 2
                var bodyRows: [[String]] = []
                while i < lines.count {
                    let rs = lines[i].trimmingCharacters(in: .whitespaces)
                    guard !rs.isEmpty, isPipeRow(rs) else { break }
                    bodyRows.append(splitPipeCells(rs))
                    i += 1
                }
                let colCount = max(headers.count, bodyRows.map(\.count).max() ?? 0)
                var tbl = "<div class=\"table-wrap\"><table><thead><tr>"
                for c in 0..<colCount {
                    let cell = c < headers.count ? headers[c] : ""
                    tbl += "<th>\(renderInlineHTML(cell, embeddedAssets: embeddedAssets))</th>"
                }
                tbl += "</tr></thead><tbody>"
                for r in bodyRows {
                    tbl += "<tr>"
                    for c in 0..<colCount {
                        let cell = c < r.count ? r[c] : ""
                        tbl += "<td>\(renderInlineHTML(cell, embeddedAssets: embeddedAssets))</td>"
                    }
                    tbl += "</tr>"
                }
                tbl += "</tbody></table></div>"
                out.append(tbl)
                continue
            }

            // 6. Blockquote & GFM Alerts (`> [!NOTE]` etc.)
            if stripped.hasPrefix(">") {
                var qLines: [String] = []
                while i < lines.count {
                    let cs = lines[i].trimmingCharacters(in: .whitespaces)
                    guard cs.hasPrefix(">") else { break }
                    var content = String(cs.dropFirst())
                    if content.hasPrefix(" ") { content.removeFirst() }
                    qLines.append(content)
                    i += 1
                }
                if let first = qLines.first?.trimmingCharacters(in: .whitespaces),
                   let alertMatch = parseGFMAlertHeader(first) {
                    let restLines = [alertMatch.remainder].filter { !$0.isEmpty } + Array(qLines.dropFirst())
                    let inner = restLines.map { renderInlineHTML($0, embeddedAssets: embeddedAssets) }.joined(separator: "<br/>")
                    out.append("<div class=\"gfm-alert \(alertMatch.cssClass)\"><div class=\"gfm-alert-title\">\(alertMatch.label)</div><div>\(inner)</div></div>")
                } else {
                    let inner = qLines.map { renderInlineHTML($0, embeddedAssets: embeddedAssets) }.joined(separator: "<br/>")
                    out.append("<blockquote>\(inner)</blockquote>")
                }
                continue
            }

            // 7. Unordered / Ordered Lists
            if isListItem(stripped) {
                let ordered = isOrderedListItem(stripped)
                let tag = ordered ? "ol" : "ul"
                var itemsHTML: [String] = []
                while i < lines.count {
                    let cs = lines[i].trimmingCharacters(in: .whitespaces)
                    guard !cs.isEmpty, isListItem(cs), isOrderedListItem(cs) == ordered else { break }
                    let itemBody = stripListMarker(cs)
                    if itemBody.hasPrefix("[x] ") || itemBody.hasPrefix("[X] ") {
                        let txt = String(itemBody.dropFirst(4))
                        itemsHTML.append("<li class=\"task-item\"><input type=\"checkbox\" checked disabled />\(renderInlineHTML(txt, embeddedAssets: embeddedAssets))</li>")
                    } else if itemBody.hasPrefix("[ ] ") {
                        let txt = String(itemBody.dropFirst(4))
                        itemsHTML.append("<li class=\"task-item\"><input type=\"checkbox\" disabled />\(renderInlineHTML(txt, embeddedAssets: embeddedAssets))</li>")
                    } else {
                        itemsHTML.append("<li>\(renderInlineHTML(itemBody, embeddedAssets: embeddedAssets))</li>")
                    }
                    i += 1
                }
                out.append("<\(tag)>\(itemsHTML.joined())</\(tag)>")
                continue
            }

            // 8. Paragraph
            var pLines: [String] = []
            while i < lines.count {
                let cur = lines[i]
                let cs = cur.trimmingCharacters(in: .whitespaces)
                if cs.isEmpty || cs.hasPrefix("```") || cs.hasPrefix("~~~") || cs.hasPrefix("#") || cs.hasPrefix(">") || cs == "---" || cs == "***" || isListItem(cs) {
                    break
                }
                if i + 1 < lines.count && isPipeRow(cs) && isPipeSeparator(lines[i + 1].trimmingCharacters(in: .whitespaces)) {
                    break
                }
                pLines.append(cs)
                i += 1
            }
            if !pLines.isEmpty {
                let joined = pLines.map { renderInlineHTML($0, embeddedAssets: embeddedAssets) }.joined(separator: "<br/>")
                out.append("<p>\(joined)</p>")
            } else {
                i += 1
            }
        }

        return out.joined(separator: "\n")
    }

    private static func parseGFMAlertHeader(_ line: String) -> (cssClass: String, label: String, remainder: String)? {
        let map: [(prefix: String, css: String, label: String)] = [
            ("[!NOTE]", "note", "说明"),
            ("[!TIP]", "tip", "提示"),
            ("[!IMPORTANT]", "important", "重要"),
            ("[!WARNING]", "warning", "注意"),
            ("[!CAUTION]", "caution", "警告")
        ]
        let upper = line.uppercased()
        for item in map {
            if upper.hasPrefix(item.prefix) {
                let rem = String(line.dropFirst(item.prefix.count)).trimmingCharacters(in: .whitespaces)
                return (item.css, item.label, rem)
            }
        }
        return nil
    }

    private static func isPipeRow(_ s: String) -> Bool {
        s.contains("|") && splitPipeCells(s).count >= 2
    }

    private static func isPipeSeparator(_ s: String) -> Bool {
        guard s.contains("|"), s.contains("-") else { return false }
        let cleaned = s.replacingOccurrences(of: "|", with: "")
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: ":", with: "")
            .trimmingCharacters(in: .whitespaces)
        return cleaned.isEmpty
    }

    private static func splitPipeCells(_ line: String) -> [String] {
        var s = line.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("|") { s.removeFirst() }
        if s.hasSuffix("|") { s.removeLast() }
        return s.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private static func isOrderedListItem(_ s: String) -> Bool {
        guard let dotIdx = s.firstIndex(of: ".") else { return false }
        let prefix = s[..<dotIdx]
        guard !prefix.isEmpty, prefix.allSatisfy(\.isNumber) else { return false }
        let after = s[s.index(after: dotIdx)...]
        return after.hasPrefix(" ")
    }

    private static func isListItem(_ s: String) -> Bool {
        if s.hasPrefix("- ") || s.hasPrefix("* ") || s.hasPrefix("+ ") { return true }
        return isOrderedListItem(s)
    }

    private static func stripListMarker(_ s: String) -> String {
        if s.hasPrefix("- ") || s.hasPrefix("* ") || s.hasPrefix("+ ") {
            return String(s.dropFirst(2))
        }
        if let dotIdx = s.firstIndex(of: ".") {
            return String(s[s.index(after: dotIdx)...]).trimmingCharacters(in: .whitespaces)
        }
        return s
    }

    private static func renderInlineHTML(_ raw: String, embeddedAssets: [String: String]) -> String {
        // Protect inline code spans first so `...` contents are never altered by bold/link regexes
        var codeTokens: [String] = []
        var working = ""
        let chars = Array(raw)
        var idx = 0
        while idx < chars.count {
            if chars[idx] == "`" {
                var tickCount = 0
                while idx + tickCount < chars.count && chars[idx + tickCount] == "`" {
                    tickCount += 1
                }
                let delimiter = String(repeating: "`", count: tickCount)
                let contentStart = idx + tickCount
                var searchIdx = contentStart
                var foundEnd: Int? = nil
                while searchIdx + tickCount <= chars.count {
                    if String(chars[searchIdx..<(searchIdx + tickCount)]) == delimiter {
                        foundEnd = searchIdx
                        break
                    }
                    searchIdx += 1
                }
                if let end = foundEnd {
                    let codeContent = String(chars[contentStart..<end])
                    let placeholder = "\u{0001}CODE\(codeTokens.count)\u{0002}"
                    codeTokens.append("<code class=\"inline-code\">\(escapeHTML(codeContent))</code>")
                    working += placeholder
                    idx = end + tickCount
                    continue
                }
            }
            working.append(chars[idx])
            idx += 1
        }

        // Escape raw HTML
        var html = escapeHTML(working)

        // Inline images: ![alt](url)
        if let imgRe = try? NSRegularExpression(pattern: #"!\[([^\]]*)\]\(\s*([^)\s]+)(?:\s+&quot;[^&]*&quot;)?\s*\)"#) {
            let ns = html as NSString
            let matches = imgRe.matches(in: html, range: NSRange(location: 0, length: ns.length)).reversed()
            for m in matches {
                let alt = ns.substring(with: m.range(at: 1))
                let rawUrl = unescapeHTML(ns.substring(with: m.range(at: 2)))
                let resolved = resolveEmbeddedAsset(rawUrl, embedded: embeddedAssets)
                let tag = "<img src=\"\(escapeAttr(resolved))\" alt=\"\(escapeAttr(alt))\" />"
                html = (html as NSString).replacingCharacters(in: m.range, with: tag)
            }
        }

        // Links: [label](url)
        if let linkRe = try? NSRegularExpression(pattern: #"\[([^\]]+)\]\(\s*([^)\s]+)\s*\)"#) {
            let ns = html as NSString
            let matches = linkRe.matches(in: html, range: NSRange(location: 0, length: ns.length)).reversed()
            for m in matches {
                let label = ns.substring(with: m.range(at: 1))
                let rawHref = unescapeHTML(ns.substring(with: m.range(at: 2)))
                let safeHref = sanitizeHref(rawHref)
                let iconPrefix: String
                if let parsedURL = URL(string: safeHref), PierFileIcon.isFeishuDocURL(parsedURL) {
                    iconPrefix = feishuInlineSVG
                } else {
                    iconPrefix = ""
                }
                let tag = "<a href=\"\(escapeAttr(safeHref))\">\(iconPrefix)\(label)</a>"
                html = (html as NSString).replacingCharacters(in: m.range, with: tag)
            }
        }

        // Bold (**...**), Italic (*...*), Strikethrough (~~...~~)
        if let boldRe = try? NSRegularExpression(pattern: #"\*\*([^*]+?)\*\*"#) {
            html = boldRe.stringByReplacingMatches(in: html, range: NSRange(location: 0, length: (html as NSString).length), withTemplate: "<strong>$1</strong>")
        }
        if let strikeRe = try? NSRegularExpression(pattern: #"~~([^~]+?)~~"#) {
            html = strikeRe.stringByReplacingMatches(in: html, range: NSRange(location: 0, length: (html as NSString).length), withTemplate: "<del>$1</del>")
        }
        if let italicRe = try? NSRegularExpression(pattern: #"(?<![*a-zA-Z0-9])\*([^*]+?)\*(?![*a-zA-Z0-9])"#) {
            html = italicRe.stringByReplacingMatches(in: html, range: NSRange(location: 0, length: (html as NSString).length), withTemplate: "<em>$1</em>")
        }

        // Restore protected inline code tokens
        for (tIdx, codeHTML) in codeTokens.enumerated() {
            html = html.replacingOccurrences(of: "\u{0001}CODE\(tIdx)\u{0002}", with: codeHTML)
        }
        return html
    }

    private static func sanitizeHref(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        if lower.hasPrefix("javascript:") || lower.hasPrefix("vbscript:") || lower.hasPrefix("data:text/html") {
            return "#"
        }
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("file://") || lower.hasPrefix("conversation://") || lower.hasPrefix("pierfile://") || lower.hasPrefix("#") {
            return trimmed
        }
        // Encode relative or POSIX file path into `pierfile://open?path=...` so WKNavigationDelegate intercepts cleanly!
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&=+#")
        let enc = trimmed.addingPercentEncoding(withAllowedCharacters: allowed) ?? trimmed
        return "pierfile://open?path=\(enc)"
    }

    private static func escapeHTML(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static func unescapeHTML(_ s: String) -> String {
        s.replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    private static func escapeAttr(_ s: String) -> String {
        escapeHTML(s).replacingOccurrences(of: "'", with: "&#39;")
    }

    private static func escapeCSSString(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }
}
