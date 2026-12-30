import AppKit
import QuartzCore

// MARK: - Unified Work Step Item (1:1 Port of iOS WorkGroupCell + WorkGroupSheetViewController)

struct MacWorkStepItem: Equatable, Identifiable {
    enum StepKind: Equatable {
        case reasoning
        case plan(steps: [PierPlanStep])
        case tool(name: String)
        case system
    }

    let id: String
    let kind: StepKind
    let symbolName: String
    let summary: String
    let metaBadge: String
    let isRunning: Bool
    let isFailed: Bool
    let inlineDetail: String
    let sessionId: String?
    let bodyRef: PierToolBodyRef?

    static func fromPierMessage(_ msg: PierMessage, sessionId: String, groupIsRunning: Bool = false) -> MacWorkStepItem {
        let pres = msg.presentation
        let kindStr = pres?.kind ?? "tool"
        let status = pres?.status ?? "completed"
        let running = groupIsRunning && (status == "running")
        let failed = (status == "failed" || status == "error")

        switch kindStr {
        case "reasoning":
            let cleaned = msg.safeText.trimmingCharacters(in: .whitespacesAndNewlines)
            let oneLine = cleaned.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            return MacWorkStepItem(
                id: msg.id,
                kind: .reasoning,
                symbolName: "sparkles",
                summary: oneLine.isEmpty ? "思考过程" : oneLine,
                metaBadge: Self.formatDuration(pres?.durationMs),
                isRunning: running,
                isFailed: false,
                inlineDetail: cleaned.isEmpty ? "该步骤的思考内容未返回或已由模型隐藏。" : cleaned,
                sessionId: sessionId,
                bodyRef: pres?.bodyRef
            )

        case "plan":
            let steps = pres?.steps ?? []
            let doneCount = steps.filter { $0.normalizedStatus == "completed" }.count
            let lines = steps.map { s -> String in
                let mark = s.normalizedStatus == "completed" ? "✓" : (s.normalizedStatus == "in_progress" ? "●" : "○")
                return "\(mark) \(s.text)"
            }
            return MacWorkStepItem(
                id: msg.id,
                kind: .plan(steps: steps),
                symbolName: "checklist",
                summary: msg.safeText.isEmpty ? "执行计划" : msg.safeText,
                metaBadge: steps.isEmpty ? "" : "\(doneCount)/\(steps.count)",
                isRunning: running,
                isFailed: failed,
                inlineDetail: lines.isEmpty ? msg.safeText : lines.joined(separator: "\n\n"),
                sessionId: sessionId,
                bodyRef: nil
            )

        default:
            let name = pres?.name ?? "tool"
            let titleLine: String
            if let cmd = pres?.command?.text, !cmd.isEmpty {
                titleLine = MacWorkGroupDescriber.compactCommand(cmd, maxChars: 110)
            } else if let path = pres?.readPath, !path.isEmpty {
                titleLine = "\(name) · \(path)"
            } else {
                titleLine = name
            }

            let meta: String
            if running {
                meta = "执行中"
            } else if failed {
                meta = "失败"
            } else if status == "interrupted" {
                meta = "已中断"
            } else {
                meta = Self.formatDuration(pres?.durationMs)
            }

            return MacWorkStepItem(
                id: msg.id,
                kind: .tool(name: name),
                symbolName: Self.timelineSymbolName(for: name),
                summary: titleLine,
                metaBadge: meta,
                isRunning: running,
                isFailed: failed,
                inlineDetail: Self.buildToolBodyText(pres: pres, loaded: nil, fallback: msg.safeText),
                sessionId: sessionId,
                bodyRef: pres?.bodyRef
            )
        }
    }

    static func fromAgyFoldedStep(_ step: AgyFoldedWorkStep) -> MacWorkStepItem {
        let stepKind: StepKind
        let badge: String
        switch step.kind {
        case .thinking:
            stepKind = .reasoning
            badge = ""
        case .tool(let name):
            stepKind = .tool(name: name)
            badge = ""
        case .system:
            stepKind = .system
            badge = ""
        }
        return MacWorkStepItem(
            id: step.id,
            kind: stepKind,
            symbolName: step.symbolName,
            summary: step.title,
            metaBadge: badge,
            isRunning: false,
            isFailed: false,
            inlineDetail: step.detail,
            sessionId: nil,
            bodyRef: nil
        )
    }

    static func timelineSymbolName(for toolName: String) -> String {
        let lower = toolName.lowercased()
        if lower.contains("bash") || lower.contains("shell") || lower.contains("exec") || lower.contains("command") {
            return "terminal"
        }
        if lower.contains("read") || lower.contains("grep") || lower.contains("glob") || lower.contains("find") || lower.contains("search") {
            return "doc.text.magnifyingglass"
        }
        if lower.contains("edit") || lower.contains("write") || lower.contains("patch") || lower.contains("replace") {
            return "pencil.and.outline"
        }
        return "wrench.and.screwdriver"
    }

    static func buildToolBodyText(pres: PierMessagePresentation?, loaded: PierToolBodyResponse?, fallback: String) -> String {
        var parts: [String] = []
        if let cmd = loaded?.command?.text ?? pres?.command?.text, !cmd.isEmpty {
            parts.append("$ \(cmd)")
        }
        if let path = pres?.readPath, !path.isEmpty {
            parts.append("路径：\(path)")
        }
        if let input = (loaded?.input ?? pres?.input)?.prettyString, !input.isEmpty {
            parts.append("输入：\n\(input)")
        }
        if let changes = loaded?.changes ?? pres?.changes, !changes.isEmpty {
            for ch in changes {
                var block = "文件：\(ch.path ?? "") (\(ch.kind ?? "update"))"
                if let diff = ch.diff, !diff.isEmpty {
                    block += "\n\(diff)"
                }
                parts.append(block)
            }
        }
        if let output = (loaded?.output ?? pres?.output)?.prettyString, !output.isEmpty {
            parts.append("输出：\n\(output)")
        }
        if parts.isEmpty {
            let trimmed = fallback.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "（无详细输出）" : trimmed
        }
        return parts.joined(separator: "\n\n")
    }

    private static func formatDuration(_ ms: Double?) -> String {
        guard let ms = ms, ms > 0 else { return "" }
        if ms >= 1000 {
            let sec = ms / 1000.0
            return sec >= 10 ? "\(Int(sec.rounded()))s" : String(format: "%.1fs", sec)
        }
        return "\(Int(ms))ms"
    }
}

// MARK: - 1:1 Port of iOS `WorkGroupCell` Describer (`等 N 步`)

enum MacWorkGroupDescriber {
    static func summarizePierSteps(
        _ steps: [PierMessage],
        isRunning: Bool,
        liveFocusText: String? = nil,
        waitingSummary: String? = nil
    ) -> (symbol: String, text: String, moreText: String?) {
        let cleanWaiting = waitingSummary?.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanFocus = liveFocusText?.trimmingCharacters(in: .whitespacesAndNewlines)

        if steps.isEmpty && isRunning {
            if let w = cleanWaiting, !w.isEmpty {
                return ("hourglass", "\(clip(w, maxChars: 52))…", nil)
            }
            if let f = cleanFocus, !f.isEmpty {
                return ("sparkles", "\(clip(f, maxChars: 52))…", nil)
            }
            return ("sparkles", "Working…", nil)
        }

        let toolSteps = steps.filter { $0.presentation?.kind == "tool" }
        let planSteps = steps.filter { $0.presentation?.kind == "plan" }
        let reasoningSteps = steps.filter { $0.presentation?.kind == "reasoning" }

        if isRunning, let w = cleanWaiting, !w.isEmpty {
            let more = steps.count > 0 ? "等 \(steps.count) 步" : nil
            return ("hourglass", "\(clip(w, maxChars: 48))…", more)
        }

        let runningTool = isRunning ? toolSteps.last(where: { $0.presentation?.status == "running" }) : nil
        let activeTool = runningTool ?? toolSteps.last
        let summaryText: String
        let symbolName: String

        if isRunning && runningTool == nil, let f = cleanFocus, !f.isEmpty {
            summaryText = "\(clip(f, maxChars: 48))…"
            symbolName = "sparkles"
            let more = steps.count > 0 ? "等 \(steps.count) 步" : nil
            return (symbolName, summaryText, more)
        }

        if let tool = activeTool {
            let desc = describeTool(tool, isRunning: runningTool != nil)
            if isRunning && runningTool == nil {
                // All recorded tool calls finished and the LLM is currently thinking / generating next output
                summaryText = "思考中 · \(desc.text)"
                symbolName = "sparkles"
            } else {
                summaryText = desc.text
                symbolName = isRunning ? "circle.grid.2x2" : (steps.count > 1 ? "square.stack.3d.up" : desc.symbol)
            }
        } else if let plan = planSteps.last, let item = describePlan(plan) {
            summaryText = clip(item, maxChars: 54)
            symbolName = isRunning ? "circle.grid.2x2" : (steps.count > 1 ? "square.stack.3d.up" : "checklist")
        } else if let reasoning = reasoningSteps.last {
            summaryText = clip(describeReasoning(reasoning, isRunning: isRunning), maxChars: 54)
            symbolName = isRunning ? "sparkles" : (steps.count > 1 ? "square.stack.3d.up" : "sparkles")
        } else {
            summaryText = isRunning ? "Working…" : "已思考"
            symbolName = isRunning ? "sparkles" : "square.stack.3d.up"
        }

        // Exact iOS wording: "等 \(steps.count) 步", plus Antigravity-style inline completed plan summary (`✓ N/N steps`)
        var moreParts: [String] = []
        if steps.count > 1 {
            moreParts.append("等 \(steps.count) 步")
        }
        if !isRunning, let lastPlanItems = planSteps.last?.presentation?.steps, !lastPlanItems.isEmpty {
            let doneCount = lastPlanItems.filter { $0.normalizedStatus == "completed" }.count
            let totalCount = lastPlanItems.count
            let prefix = (doneCount == totalCount) ? "✓ " : ""
            moreParts.append("\(prefix)\(doneCount)/\(totalCount) steps")
        }
        let more = moreParts.isEmpty ? nil : moreParts.joined(separator: " · ")
        return (symbolName, summaryText, more)
    }

    static func clip(_ s: String, maxChars: Int) -> String {
        guard s.count > maxChars else { return s }
        return String(s.prefix(maxChars)) + "…"
    }

    static func compactCommand(_ raw: String, maxChars: Int = 52) -> String {
        var line = singleLine(raw)
        if line.hasPrefix("export PATH="), let semi = line.firstIndex(of: ";") {
            let after = line[line.index(after: semi)...].trimmingCharacters(in: .whitespaces)
            if !after.isEmpty { line = after }
        }
        return clip(line, maxChars: maxChars)
    }

    static func singleLine(_ raw: String) -> String {
        let first = raw
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty }) ?? ""
        return first.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
    }

    private static func shortFileName(_ path: String) -> String {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        return (trimmed as NSString).lastPathComponent
    }

    private static func extractInputHint(_ input: AnyJSON?) -> String? {
        guard case .object(let dict) = input else { return nil }
        let keys = ["toolSummary", "command", "cmd", "CommandLine", "file_path", "path", "Path", "TargetFile", "pattern", "query", "Query", "url"]
        for k in keys {
            if case .string(let val) = dict[k] {
                let cleaned = singleLine(val)
                if !cleaned.isEmpty {
                    if k.lowercased().contains("path") || k == "TargetFile" {
                        return shortFileName(cleaned)
                    }
                    if k == "command" || k == "cmd" || k == "CommandLine" {
                        return compactCommand(cleaned, maxChars: 48)
                    }
                    return clip(cleaned, maxChars: 52)
                }
            }
        }
        return nil
    }

    static func describeTool(_ msg: PierMessage, isRunning: Bool) -> (text: String, symbol: String) {
        let pres = msg.presentation
        let rawName = (pres?.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = rawName.lowercased()

        if let cmd = pres?.command?.text, !singleLine(cmd).isEmpty {
            let line = compactCommand(cmd, maxChars: 48)
            return (isRunning ? "运行 \(line)…" : "运行 \(line)", "terminal")
        }
        if let readPath = pres?.readPath, !readPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let fname = shortFileName(readPath)
            return (isRunning ? "查看 \(fname)…" : "查看 \(fname)", "doc.text")
        }
        if let changes = pres?.changes, !changes.isEmpty {
            if changes.count == 1, let p = changes.first?.path, !p.isEmpty {
                let fname = shortFileName(p)
                return (isRunning ? "修改 \(fname)…" : "修改 \(fname)", "pencil")
            }
            return (isRunning ? "修改 \(changes.count) 个文件…" : "修改 \(changes.count) 个文件", "pencil")
        }
        if let title = pres?.title, !singleLine(title).isEmpty {
            let t = clip(singleLine(title), maxChars: 52)
            return (isRunning ? "\(t)…" : t, "terminal")
        }

        let hint = extractInputHint(pres?.input)
        let symbol: String
        let verb: String
        if lower.contains("bash") || lower.contains("exec") || lower.contains("shell") || lower.contains("command") || lower.contains("terminal") {
            symbol = "terminal"; verb = "运行"
        } else if lower.contains("read") || lower.contains("view") || lower.contains("cat") {
            symbol = "doc.text"; verb = "查看"
        } else if lower.contains("edit") || lower.contains("write") || lower.contains("patch") || lower.contains("replace") {
            symbol = "pencil"; verb = "编辑"
        } else if lower.contains("grep") || lower.contains("search") || lower.contains("find") || lower.contains("glob") {
            symbol = "magnifyingglass"; verb = "搜索"
        } else if lower.contains("web") || lower.contains("fetch") || lower.contains("browse") {
            symbol = "globe"; verb = "检索"
        } else {
            symbol = "wrench"; verb = rawName.isEmpty ? "执行工具" : rawName
        }

        if let h = hint, !h.isEmpty {
            let combined = clip((symbol == "wrench") ? "\(verb) · \(h)" : "\(verb) \(h)", maxChars: 52)
            return (isRunning ? "\(combined)…" : combined, symbol)
        }
        return (isRunning ? "\(verb)…" : verb, symbol)
    }

    static func describePlan(_ msg: PierMessage) -> String? {
        if let steps = msg.presentation?.steps, !steps.isEmpty {
            if let active = steps.first(where: { $0.normalizedStatus == "in_progress" }) {
                return singleLine(active.text)
            }
            if let last = steps.last, !singleLine(last.text).isEmpty {
                return singleLine(last.text)
            }
        }
        let fallback = singleLine(msg.safeText)
        return fallback.isEmpty ? nil : fallback
    }

    static func describeReasoning(_ msg: PierMessage, isRunning: Bool) -> String {
        var line = singleLine(msg.safeText)
        while line.hasPrefix("#") || line.hasPrefix("*") || line.hasPrefix("-") || line.hasPrefix(">") || line.hasPrefix(" ") {
            line.removeFirst()
        }
        line = line.replacingOccurrences(of: "**", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !line.isEmpty {
            return line
        }
        if let ms = msg.presentation?.durationMs, ms >= 1000 {
            return "已思考 \(Int((ms / 1000.0).rounded()))s"
        }
        return isRunning ? "思考中…" : "已思考"
    }
}

// MARK: - 1:1 Port of iOS `WorkGroupCell` (with `pierWorkPulse` Animation + Spring Chevron + Scrollable Timeline)

final class MacWorkGroupCellView: NSTableCellView {
    static let collapsedHeight: CGFloat = 32
    static let maxTimelineBoxHeight: CGFloat = 290

    static func measuredHeight(
        stepCount: Int,
        isExpanded: Bool,
        isViewingSingleStep: Bool
    ) -> CGFloat {
        guard isExpanded else { return collapsedHeight }
        if isViewingSingleStep {
            return collapsedHeight + maxTimelineBoxHeight + 10
        }
        let timelineContentH = CGFloat(max(1, stepCount)) * 42 + 40
        let boxH = min(maxTimelineBoxHeight, timelineContentH)
        return collapsedHeight + boxH + 10
    }

    var useCenteredChatColumn: Bool = true

    private let headerRowWrap = MacThemedView()
    private let headerButton = NSButton()
    private let iconView = NSImageView()
    private let runningDotsView = MacRunningFourDotsView()
    private let summaryLabel = NSTextField.makeLabel("", font: .systemFont(ofSize: 13.5, weight: .regular), color: MacTheme.textSecondary)
    private let moreLabel = NSTextField.makeLabel("", font: .systemFont(ofSize: 13.5, weight: .regular), color: MacTheme.textTertiary)
    private let durationLabel = NSTextField.makeLabel("", font: .monospacedDigitSystemFont(ofSize: 13.0, weight: .regular), color: MacTheme.textTertiary)
    private let chevronView = NSImageView()

    // Inline Scrollable Sheet Card (1:1 visual port of iOS `WorkGroupSheetViewController` + push `WorkStepDetailViewController`)
    private let sheetCard = MacThemedView()
    private let sheetNavBar = MacThemedView()
    private let sheetBackBtn = NSButton()
    private let sheetTitleLabel = NSTextField.makeLabel("", font: .systemFont(ofSize: 13, weight: .semibold), color: MacTheme.textPrimary)
    private let sheetSubLabel = NSTextField.makeLabel("", font: .systemFont(ofSize: 11, weight: .medium), color: MacTheme.textSecondary)
    private let sheetCopyBtn = NSButton()
    private let sheetOpenSubagentBtn = NSButton()
    private let sheetPopoutBtn = NSButton()
    private let sheetNavDivider = MacThemedView()

    private let timelineScroll = MacNestedScrollView()
    private let timelineDocument = MacThemedView()

    private let stepDetailScroll = MacNestedScrollView()
    private let stepDetailTextView = NSTextView(frame: NSRect(x: 0, y: 0, width: 320, height: 220))

    private var currentSteps: [MacWorkStepItem] = []
    private var pierMessagesById: [String: PierMessage] = [:]
    private var isGroupExpanded = false
    private var isGroupRunning = false
    private var customSheetHeaderTitle: String?
    private var activeDetailStep: MacWorkStepItem?
    private var loadedBodies: [String: PierToolBodyResponse] = [:]
    private var loadingStepIds = Set<String>()
    private var trackingAreaRef: NSTrackingArea?
    private var currentTiming: PierWorkGroupTiming?
    private var liveTimer: Timer?
    private var lastRenderedDurationWidth: CGFloat = 0

    var onToggleExpand: (() -> Void)?
    var onDetailModeChanged: ((Bool) -> Void)?
    var onCacheToolBody: ((String, PierToolBodyResponse) -> Void)?
    var onRequestPopover: (([MacWorkStepItem], [String: PierMessage], [String: PierToolBodyResponse]) -> Void)?
    var onOpenSubagent: (() -> Void)?

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func setupUI() {
        wantsLayer = true
        layer?.masksToBounds = false
        headerRowWrap.wantsLayer = true

        iconView.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 12.5, weight: .regular)
        iconView.contentTintColor = MacTheme.textTertiary

        chevronView.image = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: nil)
        chevronView.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 10.5, weight: .medium)
        chevronView.contentTintColor = MacTheme.textTertiary
        chevronView.wantsLayer = true

        headerButton.title = ""
        headerButton.isBordered = false
        headerButton.isTransparent = true
        headerButton.target = self
        headerButton.action = #selector(didClickHeader)

        [iconView, runningDotsView, summaryLabel, moreLabel, durationLabel, chevronView, headerButton].forEach { headerRowWrap.addSubview($0) }
        runningDotsView.isHidden = true
        addSubview(headerRowWrap)

        // Sheet Card (iOS WorkGroupSheetViewController dark surface `white: 0.08`)
        sheetCard.backgroundFillColor = MacTheme.codeBlockFill
        sheetCard.borderStrokeColor = MacTheme.hairlineSeparator
        sheetCard.borderWidthValue = 0.5
        sheetCard.cornerRadiusValue = 16
        sheetCard.wantsLayer = true
        sheetCard.layer?.masksToBounds = true
        sheetCard.isHidden = true
        addSubview(sheetCard)

        sheetNavBar.backgroundFillColor = MacTheme.chipFill

        sheetBackBtn.bezelStyle = .inline
        sheetBackBtn.isBordered = false
        sheetBackBtn.title = " 返回"
        sheetBackBtn.image = NSImage(systemSymbolName: "chevron.left", accessibilityDescription: "返回步骤列表")
        sheetBackBtn.imagePosition = .imageLeading
        sheetBackBtn.font = .systemFont(ofSize: 11.5, weight: .medium)
        sheetBackBtn.contentTintColor = MacTheme.accent
        sheetBackBtn.target = self
        sheetBackBtn.action = #selector(didClickBackToTimeline)
        sheetBackBtn.isHidden = true

        sheetCopyBtn.bezelStyle = .inline
        sheetCopyBtn.isBordered = false
        sheetCopyBtn.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: "复制")
        sheetCopyBtn.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 11.5, weight: .medium)
        sheetCopyBtn.contentTintColor = MacTheme.textSecondary
        sheetCopyBtn.toolTip = "复制该步内容"
        sheetCopyBtn.target = self
        sheetCopyBtn.action = #selector(didClickCopyStep)
        sheetCopyBtn.isHidden = true

        sheetOpenSubagentBtn.bezelStyle = .inline
        sheetOpenSubagentBtn.isBordered = false
        sheetOpenSubagentBtn.title = " 子代理对话 ↗"
        sheetOpenSubagentBtn.font = .systemFont(ofSize: 11.5, weight: .semibold)
        sheetOpenSubagentBtn.contentTintColor = MacTheme.accent
        sheetOpenSubagentBtn.toolTip = "在右侧面板打开该子代理完整对话"
        sheetOpenSubagentBtn.target = self
        sheetOpenSubagentBtn.action = #selector(didClickOpenSubagent)
        sheetOpenSubagentBtn.isHidden = true

        sheetPopoutBtn.bezelStyle = .inline
        sheetPopoutBtn.isBordered = false
        sheetPopoutBtn.image = NSImage(systemSymbolName: "arrow.up.left.and.arrow.down.right", accessibilityDescription: "独立窗口")
        sheetPopoutBtn.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 11, weight: .medium)
        sheetPopoutBtn.contentTintColor = MacTheme.textTertiary
        sheetPopoutBtn.toolTip = "在独立悬浮面板中查看"
        sheetPopoutBtn.target = self
        sheetPopoutBtn.action = #selector(didClickPopout)

        sheetNavDivider.backgroundFillColor = MacTheme.hairlineSeparator

        [sheetBackBtn, sheetTitleLabel, sheetSubLabel, sheetOpenSubagentBtn, sheetCopyBtn, sheetPopoutBtn].forEach { sheetNavBar.addSubview($0) }

        timelineScroll.drawsBackground = false
        timelineScroll.hasVerticalScroller = true
        timelineScroll.autohidesScrollers = true
        timelineScroll.allowVerticalScroll = true
        timelineScroll.documentView = timelineDocument

        stepDetailTextView.drawsBackground = false
        stepDetailTextView.isEditable = false
        stepDetailTextView.isSelectable = true
        stepDetailTextView.textContainerInset = NSSize(width: 14, height: 10)
        stepDetailTextView.autoresizingMask = [.width]

        stepDetailScroll.drawsBackground = false
        stepDetailScroll.hasVerticalScroller = true
        stepDetailScroll.autohidesScrollers = true
        stepDetailScroll.allowVerticalScroll = true
        stepDetailScroll.documentView = stepDetailTextView
        stepDetailScroll.isHidden = true

        [sheetNavBar, sheetNavDivider, timelineScroll, stepDetailScroll].forEach { sheetCard.addSubview($0) }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let old = trackingAreaRef { removeTrackingArea(old) }
        let area = NSTrackingArea(
            rect: headerRowWrap.frame,
            options: [.mouseEnteredAndExited, .activeInKeyWindow],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        guard !isGroupRunning else { return }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.14
            headerRowWrap.animator().alphaValue = 0.72
        }
    }

    override func mouseExited(with event: NSEvent) {
        guard !isGroupRunning else { return }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.14
            headerRowWrap.animator().alphaValue = 1.0
        }
    }

    deinit {
        liveTimer?.invalidate()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            stopLiveDurationTimer()
        } else if isGroupRunning {
            startLiveDurationTimerIfNeeded()
        }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        stopLiveDurationTimer()
        headerRowWrap.layer?.removeAnimation(forKey: "pierWorkPulse")
        headerRowWrap.alphaValue = 1.0
        activeDetailStep = nil
        customSheetHeaderTitle = nil
        onOpenSubagent = nil
        sheetOpenSubagentBtn.isHidden = true
    }

    private func stopLiveDurationTimer() {
        liveTimer?.invalidate()
        liveTimer = nil
    }

    private func startLiveDurationTimerIfNeeded() {
        guard isGroupRunning, currentTiming?.startDate != nil else {
            stopLiveDurationTimer()
            return
        }
        guard liveTimer == nil else { return }
        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.refreshDurationLabel()
        }
        RunLoop.main.add(timer, forMode: .common)
        liveTimer = timer
    }

    private func refreshDurationLabel() {
        if let text = currentTiming?.formattedText(isRunning: isGroupRunning), !text.isEmpty {
            let formatted = (!moreLabel.isHidden) ? "· \(text)" : text
            if durationLabel.stringValue != formatted || durationLabel.isHidden {
                durationLabel.stringValue = formatted
                durationLabel.isHidden = false
                let newW = durationLabel.exactFittingWidth
                if abs(newW - lastRenderedDurationWidth) > 0.5 {
                    needsLayout = true
                }
            }
        } else if !durationLabel.isHidden {
            durationLabel.stringValue = ""
            durationLabel.isHidden = true
            lastRenderedDurationWidth = 0
            needsLayout = true
        }
    }

    func configure(
        header: (symbol: String, text: String, moreText: String?),
        steps: [MacWorkStepItem],
        pierMessages: [PierMessage] = [],
        cachedBodies: [String: PierToolBodyResponse] = [:],
        timing: PierWorkGroupTiming? = nil,
        isRunning: Bool,
        isExpanded: Bool,
        customSheetTitle: String? = nil,
        hasSubagentJump: Bool = false,
        animateChevron: Bool = false
    ) {
        self.currentSteps = steps
        self.pierMessagesById = Dictionary(uniqueKeysWithValues: pierMessages.map { ($0.id, $0) })
        for (k, v) in cachedBodies { self.loadedBodies[k] = v }
        let wasExpanded = self.isGroupExpanded
        self.isGroupExpanded = isExpanded
        self.isGroupRunning = isRunning
        self.currentTiming = timing
        self.customSheetHeaderTitle = customSheetTitle
        self.sheetOpenSubagentBtn.isHidden = !hasSubagentJump
        if !isExpanded { activeDetailStep = nil }

        let useAnimatedFourDots = isRunning && header.symbol == "circle.grid.2x2"
        runningDotsView.configure(isRunning: useAnimatedFourDots, needsAttention: false)
        iconView.isHidden = useAnimatedFourDots
        iconView.image = NSImage(systemSymbolName: header.symbol, accessibilityDescription: nil)
        iconView.contentTintColor = isRunning ? MacTheme.textSecondary : MacTheme.textTertiary

        let rowFontSize = MacTypography.secondaryFontSize
        summaryLabel.font = MacTypography.font(size: rowFontSize, weight: .regular)
        moreLabel.font = MacTypography.font(size: rowFontSize, weight: .regular)
        durationLabel.font = MacTypography.monospacedDigitsFont(size: max(12.0, rowFontSize - 0.5), weight: .regular)

        summaryLabel.stringValue = header.text
        summaryLabel.textColor = isRunning ? MacTheme.textPrimary.withAlphaComponent(0.85) : MacTheme.textSecondary

        if let more = header.moreText, !more.isEmpty {
            moreLabel.stringValue = more
            moreLabel.isHidden = false
        } else {
            moreLabel.stringValue = ""
            moreLabel.isHidden = true
        }

        refreshDurationLabel()

        // Only the actively executing trailing WorkGroup pulses; when `runningDotsView` is active, let the 4 dots animate at full crisp contrast!
        if isRunning {
            startLiveDurationTimerIfNeeded()
            if useAnimatedFourDots {
                headerRowWrap.layer?.removeAnimation(forKey: "pierWorkPulse")
                headerRowWrap.alphaValue = 1.0
            } else if headerRowWrap.layer?.animation(forKey: "pierWorkPulse") == nil {
                let pulse = CABasicAnimation(keyPath: "opacity")
                pulse.fromValue = 1.0
                pulse.toValue = 0.48
                pulse.duration = 0.95
                pulse.autoreverses = true
                pulse.repeatCount = .infinity
                pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                headerRowWrap.layer?.add(pulse, forKey: "pierWorkPulse")
            }
        } else {
            stopLiveDurationTimer()
            headerRowWrap.layer?.removeAnimation(forKey: "pierWorkPulse")
            headerRowWrap.alphaValue = 1.0
        }

        let canExpand = !steps.isEmpty
        chevronView.isHidden = !canExpand
        headerButton.isEnabled = canExpand
        if !canExpand {
            self.isGroupExpanded = false
        }

        applyChevronRotation(expanded: self.isGroupExpanded, animated: animateChevron || (wasExpanded != self.isGroupExpanded && window != nil))

        sheetCard.alphaValue = 1.0
        sheetCard.isHidden = !self.isGroupExpanded
        if self.isGroupExpanded {
            refreshSheetContent()
        }
        needsLayout = true
    }

    func setExpandedAnimated(_ expanded: Bool) {
        guard !currentSteps.isEmpty, isGroupExpanded != expanded else { return }
        isGroupExpanded = expanded
        if !expanded {
            activeDetailStep = nil
        }
        applyChevronRotation(expanded: expanded, animated: true)

        if expanded {
            refreshSheetContent()
            sheetCard.isHidden = false
            sheetCard.alphaValue = 0.0
            needsLayout = true
            layoutSubtreeIfNeeded()

            if let layer = sheetCard.layer {
                let slide = CABasicAnimation(keyPath: "transform.translation.y")
                slide.fromValue = -8.0
                slide.toValue = 0.0
                slide.duration = 0.24
                slide.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                layer.add(slide, forKey: "pierSheetSlideIn")
            }
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.22
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                sheetCard.animator().alphaValue = 1.0
            }
        } else {
            if let layer = sheetCard.layer {
                let slide = CABasicAnimation(keyPath: "transform.translation.y")
                slide.fromValue = 0.0
                slide.toValue = -6.0
                slide.duration = 0.18
                slide.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                layer.add(slide, forKey: "pierSheetSlideOut")
            }
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.17
                ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                sheetCard.animator().alphaValue = 0.0
            }, completionHandler: { [weak self] in
                guard let self, !self.isGroupExpanded else { return }
                self.sheetCard.isHidden = true
                self.sheetCard.alphaValue = 1.0
            })
        }
    }

    private func applyChevronRotation(expanded: Bool, animated: Bool) {
        chevronView.image = NSImage(systemSymbolName: expanded ? "chevron.down" : "chevron.right", accessibilityDescription: nil)
        guard animated, let layer = chevronView.layer else { return }
        let anim = CASpringAnimation(keyPath: "transform.rotation.z")
        anim.damping = 15
        anim.stiffness = 240
        anim.duration = 0.25
        anim.fromValue = expanded ? (CGFloat.pi / 2) : (-CGFloat.pi / 2)
        anim.toValue = 0
        layer.add(anim, forKey: "pierChevronSpring")
    }

    @objc private func didClickHeader() {
        onToggleExpand?()
    }

    @objc private func didClickPopout() {
        onRequestPopover?(currentSteps, pierMessagesById, loadedBodies)
    }

    @objc private func didClickOpenSubagent() {
        onOpenSubagent?()
    }

    @objc private func didClickBackToTimeline() {
        activeDetailStep = nil
        refreshSheetContent()
        onDetailModeChanged?(false)
        needsLayout = true
    }

    @objc private func didClickCopyStep() {
        let str = stepDetailTextView.string
        guard !str.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(str, forType: .string)
        // Exact iOS `WorkStepDetailViewController.didTapCopy` checkmark feedback (`1.2s`)
        sheetCopyBtn.image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: "已复制")
        sheetCopyBtn.contentTintColor = MacTheme.codexGreen
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            self?.sheetCopyBtn.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: "复制")
            self?.sheetCopyBtn.contentTintColor = MacTheme.textSecondary
        }
    }

    private func refreshSheetContent() {
        if let step = activeDetailStep {
            sheetBackBtn.isHidden = false
            sheetCopyBtn.isHidden = false
            timelineScroll.isHidden = true
            stepDetailScroll.isHidden = false

            switch step.kind {
            case .reasoning: sheetTitleLabel.stringValue = "思考详情"
            case .plan: sheetTitleLabel.stringValue = "执行计划"
            case .tool(let n): sheetTitleLabel.stringValue = n
            case .system: sheetTitleLabel.stringValue = "系统记录"
            }
            sheetSubLabel.stringValue = step.metaBadge
            renderStepDetailText(for: step)
        } else {
            sheetBackBtn.isHidden = true
            sheetCopyBtn.isHidden = true
            timelineScroll.isHidden = false
            stepDetailScroll.isHidden = true

            let toolCount = currentSteps.filter {
                if case .tool = $0.kind { return true }
                return false
            }.count
            sheetTitleLabel.stringValue = customSheetHeaderTitle ?? (toolCount > 0 ? "思考与工具过程" : "思考过程")
            sheetSubLabel.stringValue = isGroupRunning ? "进行中 · 共 \(currentSteps.count) 步" : "共 \(currentSteps.count) 步"
            sheetSubLabel.textColor = isGroupRunning ? MacTheme.accent : MacTheme.textSecondary
            rebuildTimelineRows()
        }
    }

    private func rebuildTimelineRows() {
        timelineDocument.subviews.forEach { $0.removeFromSuperview() }
        let boxW = max(200, columnMetrics().width)
        var y: CGFloat = 4
        for (idx, step) in currentSteps.enumerated() {
            let row = MacActivityTimelineRowView(
                step: step,
                isFirst: idx == 0,
                isLast: idx == currentSteps.count - 1,
                width: boxW
            )
            row.onSelect = { [weak self] in
                self?.openStepDetail(step)
            }
            row.frame.origin = NSPoint(x: 0, y: y)
            timelineDocument.addSubview(row)
            y += row.frame.height
        }
        y += 4
        timelineDocument.frame = NSRect(x: 0, y: 0, width: boxW, height: y)
        let needsScroll = (y > Self.maxTimelineBoxHeight - 36)
        timelineScroll.allowVerticalScroll = needsScroll
        if isGroupRunning && needsScroll {
            let visibleH = timelineScroll.bounds.height > 20 ? timelineScroll.bounds.height : (Self.maxTimelineBoxHeight - 35)
            let bottomY = max(0, y - visibleH)
            timelineScroll.contentView.scroll(to: NSPoint(x: 0, y: bottomY))
            timelineScroll.reflectScrolledClipView(timelineScroll.contentView)
        }
    }

    private func openStepDetail(_ step: MacWorkStepItem) {
        activeDetailStep = step
        refreshSheetContent()
        onDetailModeChanged?(true)
        needsLayout = true

        if loadedBodies[step.id] == nil,
           !loadingStepIds.contains(step.id),
           let sid = step.sessionId,
           let ref = step.bodyRef {
            loadingStepIds.insert(step.id)
            renderStepDetailText(for: step)
            Task {
                let loaded = try? await PierAPIClient.shared.readToolBody(sessionId: sid, ref: ref)
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.loadingStepIds.remove(step.id)
                    if let loaded {
                        self.loadedBodies[step.id] = loaded
                        self.onCacheToolBody?(step.id, loaded)
                    }
                    if self.activeDetailStep?.id == step.id {
                        self.renderStepDetailText(for: step)
                    }
                }
            }
        }
    }

    private func renderStepDetailText(for step: MacWorkStepItem) {
        // Exact port of `WorkStepDetailViewController.renderCurrentContent()`
        if case .reasoning = step.kind {
            stepDetailTextView.textStorage?.setAttributedString(
                MacMarkdownRenderer.renderProse(step.inlineDetail, isSecondary: false, fontSize: 13.5)
            )
            return
        }

        let txt: String
        if loadingStepIds.contains(step.id) {
            txt = "正在加载详情…"
        } else if let loaded = loadedBodies[step.id], let msg = pierMessagesById[step.id] {
            txt = MacWorkStepItem.buildToolBodyText(pres: msg.presentation, loaded: loaded, fallback: msg.safeText)
        } else {
            txt = step.inlineDetail
        }

        let mono = MacTypography.codeFont()
        let p = NSMutableParagraphStyle()
        p.lineSpacing = 3.5
        stepDetailTextView.textStorage?.setAttributedString(NSAttributedString(
            string: txt,
            attributes: [
                .font: mono,
                .foregroundColor: MacTheme.textPrimary,
                .paragraphStyle: p
            ]
        ))
    }

    private func columnMetrics() -> (x: CGFloat, width: CGFloat) {
        if useCenteredChatColumn {
            return MacTheme.chatColumnFrame(in: bounds.width)
        }
        return (14, max(160, bounds.width - 28))
    }

    override func layout() {
        super.layout()
        let col = columnMetrics()
        let leftX = col.x
        let maxW = col.width

        headerRowWrap.frame = NSRect(x: leftX, y: 0, width: maxW, height: Self.collapsedHeight)
        iconView.frame = NSRect(x: 0, y: 8.5, width: 15, height: 15)
        runningDotsView.frame = NSRect(x: 0, y: 8.5, width: 15, height: 15)

        let moreW: CGFloat = moreLabel.isHidden ? 0 : moreLabel.exactFittingWidth
        let durW: CGFloat = durationLabel.isHidden ? 0 : durationLabel.exactFittingWidth
        lastRenderedDurationWidth = durW
        let extraTrailingW = (moreW > 0 ? moreW + 5 : 0) + (durW > 0 ? durW + 6 : 0)
        let availSummaryW = max(60, maxW - 22 - extraTrailingW - 22)
        let summaryW = min(availSummaryW, summaryLabel.exactFittingWidth)

        summaryLabel.frame = NSRect(x: 22, y: 7, width: summaryW, height: 18)
        var cursorX = summaryLabel.frame.maxX + 6

        if !moreLabel.isHidden {
            moreLabel.frame = NSRect(x: cursorX, y: 7, width: moreW, height: 18)
            cursorX += moreW + 5
        }

        if !durationLabel.isHidden {
            durationLabel.frame = NSRect(x: cursorX, y: 7, width: durW, height: 18)
            cursorX += durW + 6
        }

        chevronView.frame = NSRect(x: cursorX, y: 10, width: 10, height: 11)
        headerButton.frame = NSRect(x: 0, y: 0, width: min(maxW, cursorX + 18), height: Self.collapsedHeight)

        if isGroupExpanded || !sheetCard.isHidden {
            let cardY = Self.collapsedHeight + 2
            let fallbackH: CGFloat = activeDetailStep != nil
                ? Self.maxTimelineBoxHeight
                : min(Self.maxTimelineBoxHeight, CGFloat(max(1, currentSteps.count)) * 42 + 40)
            let availH = bounds.height - cardY - 6
            let cardH = availH >= 60 ? availH : max(60, fallbackH)
            sheetCard.frame = NSRect(x: leftX, y: cardY, width: maxW, height: cardH)

            let navH: CGFloat = 34
            sheetNavBar.frame = NSRect(x: 0, y: 0, width: maxW, height: navH)
            sheetBackBtn.frame = NSRect(x: 10, y: 6, width: 52, height: 22)
            sheetPopoutBtn.frame = NSRect(x: maxW - 30, y: 6, width: 22, height: 22)
            var rightAnchorX = sheetPopoutBtn.frame.minX
            if !sheetCopyBtn.isHidden {
                sheetCopyBtn.frame = NSRect(x: rightAnchorX - 26, y: 6, width: 22, height: 22)
                rightAnchorX = sheetCopyBtn.frame.minX
            }
            if !sheetOpenSubagentBtn.isHidden {
                let btnW = ceil((sheetOpenSubagentBtn.title as NSString).size(withAttributes: [.font: sheetOpenSubagentBtn.font ?? .systemFont(ofSize: 11.5)]).width) + 12
                sheetOpenSubagentBtn.frame = NSRect(x: rightAnchorX - btnW - 6, y: 6, width: btnW, height: 22)
                rightAnchorX = sheetOpenSubagentBtn.frame.minX
            }

            let titleStartX: CGFloat = sheetBackBtn.isHidden ? 14 : 66
            let tw = sheetTitleLabel.exactFittingWidth
            sheetTitleLabel.frame = NSRect(x: titleStartX, y: 8, width: max(40, min(tw, rightAnchorX - titleStartX - 70)), height: 18)
            let sw = sheetSubLabel.exactFittingWidth
            sheetSubLabel.frame = NSRect(x: sheetTitleLabel.frame.maxX + 6, y: 9, width: max(0, min(sw, rightAnchorX - sheetTitleLabel.frame.maxX - 12)), height: 16)

            sheetNavDivider.frame = NSRect(x: 0, y: navH, width: maxW, height: 0.5)
            let bodyFrame = NSRect(x: 0, y: navH + 1, width: maxW, height: max(24, cardH - navH - 1))
            timelineScroll.frame = bodyFrame
            stepDetailScroll.frame = bodyFrame

            if activeDetailStep == nil && abs(timelineDocument.frame.width - maxW) > 1 {
                rebuildTimelineRows()
            }
        }
    }
}

// MARK: - 1:1 Port of iOS `ActivityTimelineCell` (Continuous Vertical Rail + Dot/Icon + Summary + Duration + Chevron)

private final class MacActivityTimelineRowView: MacThemedView {
    var onSelect: (() -> Void)?
    private var hoverArea: NSTrackingArea?

    init(step: MacWorkStepItem, isFirst: Bool, isLast: Bool, width: CGFloat) {
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: 42))

        let gutterX: CGFloat = 24
        if !isFirst {
            let topRail = MacThemedView(frame: NSRect(x: gutterX, y: 0, width: 1, height: 10))
            topRail.backgroundFillColor = MacTheme.hairlineSeparator
            addSubview(topRail)
        }
        if !isLast {
            let botRail = MacThemedView(frame: NSRect(x: gutterX, y: 31, width: 1, height: 11))
            botRail.backgroundFillColor = MacTheme.hairlineSeparator
            addSubview(botRail)
        }

        if step.isRunning {
            let dots = MacRunningFourDotsView(frame: NSRect(x: gutterX - 6.5, y: 14, width: 14, height: 14))
            dots.configure(isRunning: true, needsAttention: false)
            addSubview(dots)
        } else if case .reasoning = step.kind {
            let dot = MacThemedView(frame: NSRect(x: gutterX - 3, y: 17.5, width: 7, height: 7))
            dot.cornerRadiusValue = 3.5
            dot.backgroundFillColor = MacTheme.textTertiary
            addSubview(dot)
        } else {
            let iv = NSImageView(frame: NSRect(x: gutterX - 7.5, y: 13, width: 16, height: 16))
            iv.image = NSImage(systemSymbolName: step.symbolName, accessibilityDescription: nil)
            iv.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 12.5, weight: .medium)
            if case .plan = step.kind {
                iv.contentTintColor = MacTheme.accent
            } else {
                iv.contentTintColor = step.isFailed ? MacTheme.dangerRed : MacTheme.textSecondary
            }
            addSubview(iv)
        }

        let chev = NSImageView(frame: NSRect(x: width - 24, y: 15.5, width: 10, height: 11))
        chev.image = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: nil)
        chev.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
        chev.contentTintColor = MacTheme.textTertiary
        addSubview(chev)

        let metaColor: NSColor = {
            if step.isFailed { return MacTheme.dangerRed }
            if step.isRunning { return MacTheme.accent }
            if case .plan = step.kind { return MacTheme.accent }
            return MacTheme.textTertiary
        }()
        let metaLbl = NSTextField.makeLabel(step.metaBadge, font: .systemFont(ofSize: 12), color: metaColor)
        let metaW = step.metaBadge.isEmpty ? 0 : metaLbl.exactFittingWidth
        if !step.metaBadge.isEmpty {
            metaLbl.frame = NSRect(x: chev.frame.minX - 6 - metaW, y: 13, width: metaW, height: 16)
            addSubview(metaLbl)
        }

        let isToolMono: Bool = {
            if case .tool = step.kind { return true }
            return false
        }()
        let font: NSFont = isToolMono
            ? MacTypography.codeFont(size: max(12.0, MacTypography.codeFontSize))
            : MacTypography.font(size: MacTypography.secondaryFontSize, weight: .regular)
        let summaryLbl = NSTextField.makeLabel(step.summary, font: font, color: MacTheme.textPrimary)
        summaryLbl.frame = NSRect(x: 46, y: 12, width: max(60, width - 46 - metaW - 34), height: 18)
        addSubview(summaryLbl)

        let btn = NSButton(frame: bounds)
        btn.title = ""
        btn.isBordered = false
        btn.isTransparent = true
        btn.target = self
        btn.action = #selector(didTap)
        addSubview(btn)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let old = hoverArea { removeTrackingArea(old) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow], owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        backgroundFillColor = MacTheme.chipFill
    }

    override func mouseExited(with event: NSEvent) {
        backgroundFillColor = .clear
    }

    @objc private func didTap() { onSelect?() }
}

// MARK: - Detachable Large Popover Inspector

final class MacWorkGroupPopoverController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    private let steps: [MacWorkStepItem]
    private let pierMessagesById: [String: PierMessage]
    private var loadedBodies: [String: PierToolBodyResponse]
    private let onCacheBody: ((String, PierToolBodyResponse) -> Void)?

    private let listTable = NSTableView()
    private let detailTextView = NSTextView(frame: NSRect(x: 0, y: 0, width: 420, height: 420))
    private var selectedIndex: Int = 0

    init(
        steps: [MacWorkStepItem],
        pierMessagesById: [String: PierMessage],
        loadedBodies: [String: PierToolBodyResponse],
        onCacheBody: ((String, PierToolBodyResponse) -> Void)?
    ) {
        self.steps = steps
        self.pierMessagesById = pierMessagesById
        self.loadedBodies = loadedBodies
        self.onCacheBody = onCacheBody
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func loadView() {
        let root = MacThemedView(frame: NSRect(x: 0, y: 0, width: 680, height: 440))
        root.backgroundFillColor = MacTheme.canvasBase

        let split = NSSplitView(frame: root.bounds)
        split.isVertical = true
        split.dividerStyle = .thin
        split.autoresizingMask = [.width, .height]

        let leftScroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 250, height: 440))
        leftScroll.hasVerticalScroller = true
        leftScroll.drawsBackground = false

        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("step"))
        col.width = 230
        listTable.addTableColumn(col)
        listTable.headerView = nil
        listTable.rowHeight = 36
        listTable.backgroundColor = .clear
        listTable.dataSource = self
        listTable.delegate = self
        leftScroll.documentView = listTable

        let rightScroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 430, height: 440))
        rightScroll.hasVerticalScroller = true
        rightScroll.drawsBackground = false
        detailTextView.isEditable = false
        detailTextView.isSelectable = true
        detailTextView.drawsBackground = false
        detailTextView.textContainerInset = NSSize(width: 14, height: 12)
        detailTextView.autoresizingMask = [.width]
        rightScroll.documentView = detailTextView

        split.addSubview(leftScroll)
        split.addSubview(rightScroll)
        split.setPosition(250, ofDividerAt: 0)
        root.addSubview(split)
        self.view = root
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        if !steps.isEmpty {
            listTable.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
            showStep(at: 0)
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { steps.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row >= 0 && row < steps.count else { return nil }
        let id = NSUserInterfaceItemIdentifier("popStep")
        let cell = (tableView.makeView(withIdentifier: id, owner: nil) as? NSTableCellView) ?? {
            let c = NSTableCellView()
            c.identifier = id
            let iv = NSImageView()
            iv.translatesAutoresizingMaskIntoConstraints = false
            let tf = NSTextField.makeLabel("", font: .systemFont(ofSize: 12.5))
            tf.translatesAutoresizingMaskIntoConstraints = false
            c.addSubview(iv)
            c.addSubview(tf)
            c.imageView = iv
            c.textField = tf
            NSLayoutConstraint.activate([
                iv.leadingAnchor.constraint(equalTo: c.leadingAnchor, constant: 8),
                iv.centerYAnchor.constraint(equalTo: c.centerYAnchor),
                iv.widthAnchor.constraint(equalToConstant: 15),
                iv.heightAnchor.constraint(equalToConstant: 15),
                tf.leadingAnchor.constraint(equalTo: iv.trailingAnchor, constant: 7),
                tf.trailingAnchor.constraint(equalTo: c.trailingAnchor, constant: -8),
                tf.centerYAnchor.constraint(equalTo: c.centerYAnchor)
            ])
            return c
        }()
        let step = steps[row]
        cell.imageView?.image = NSImage(systemSymbolName: step.symbolName, accessibilityDescription: nil)
        cell.imageView?.contentTintColor = MacTheme.textSecondary
        cell.textField?.stringValue = step.summary
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let r = listTable.selectedRow
        guard r >= 0 && r < steps.count else { return }
        selectedIndex = r
        showStep(at: r)
    }

    private func showStep(at index: Int) {
        let step = steps[index]
        let txt: String
        if let loaded = loadedBodies[step.id], let msg = pierMessagesById[step.id] {
            txt = MacWorkStepItem.buildToolBodyText(pres: msg.presentation, loaded: loaded, fallback: msg.safeText)
        } else {
            txt = step.inlineDetail
            if let sid = step.sessionId, let ref = step.bodyRef {
                Task {
                    if let body = try? await PierAPIClient.shared.readToolBody(sessionId: sid, ref: ref) {
                        await MainActor.run { [weak self] in
                            guard let self else { return }
                            self.loadedBodies[step.id] = body
                            self.onCacheBody?(step.id, body)
                            if self.selectedIndex == index {
                                self.showStep(at: index)
                            }
                        }
                    }
                }
            }
        }

        if case .reasoning = step.kind {
            detailTextView.textStorage?.setAttributedString(MacMarkdownRenderer.renderProse(txt, fontSize: 13.5))
        } else {
            let p = NSMutableParagraphStyle()
            p.lineSpacing = 3
            detailTextView.textStorage?.setAttributedString(NSAttributedString(
                string: txt,
                attributes: [
                    .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular),
                    .foregroundColor: MacTheme.textPrimary,
                    .paragraphStyle: p
                ]
            ))
        }
    }
}
