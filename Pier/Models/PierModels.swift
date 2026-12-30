import Foundation

// MARK: - Defensive Decoding Helpers

struct FlexString: Codable, Equatable {
    let value: String

    init(_ value: String) { self.value = value }

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let s = try? c.decode(String.self) { value = s; return }
        if let i = try? c.decode(Int64.self) { value = String(i); return }
        if let d = try? c.decode(Double.self) { value = String(d); return }
        if let b = try? c.decode(Bool.self) { value = b ? "true" : "false"; return }
        value = ""
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(value)
    }
}

private struct AnyDecodableSkip: Decodable {}

private extension KeyedDecodingContainer {
    func decodeLossyArray<T: Decodable>(_ type: T.Type, forKey key: K) -> [T] {
        guard var arr = try? nestedUnkeyedContainer(forKey: key) else { return [] }
        var out: [T] = []
        while !arr.isAtEnd {
            if let item = try? arr.decode(T.self) {
                out.append(item)
            } else {
                _ = try? arr.decode(AnyDecodableSkip.self)
            }
        }
        return out
    }
}

// MARK: - Server Nodes & TLS Info

struct PierServerNode: Codable, Equatable, Identifiable {
    let id: String
    var name: String
    var baseURL: String
    var trustSelfSigned: Bool
    var lastCertSummary: String?
    var lastCertFingerprint: String?

    var normalizedOrigin: String {
        var s = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        return s
    }
}

// MARK: - Flexible JSON Value

enum AnyJSON: Codable, Equatable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case array([AnyJSON])
    case object([String: AnyJSON])
    case null

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null; return }
        if let b = try? c.decode(Bool.self) { self = .bool(b); return }
        if let n = try? c.decode(Double.self) { self = .number(n); return }
        if let s = try? c.decode(String.self) { self = .string(s); return }
        if let a = try? c.decode([AnyJSON].self) { self = .array(a); return }
        if let o = try? c.decode([String: AnyJSON].self) { self = .object(o); return }
        self = .null
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let s): try c.encode(s)
        case .number(let n): try c.encode(n)
        case .bool(let b): try c.encode(b)
        case .array(let a): try c.encode(a)
        case .object(let o): try c.encode(o)
        case .null: try c.encodeNil()
        }
    }

    var prettyString: String {
        switch self {
        case .string(let s): return s
        case .number(let n):
            return n.rounded() == n ? String(Int64(n)) : String(n)
        case .bool(let b): return b ? "true" : "false"
        case .null: return ""
        case .array, .object:
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let data = try? enc.encode(self), let s = String(data: data, encoding: .utf8) {
                return s
            }
            return ""
        }
    }
}

// MARK: - Auth

struct PasswordStatusResponse: Decodable {
    let enabled: Bool?
}

struct LoginTokenResponse: Decodable {
    let token: String
    let grant: String?
}

struct PierAPIErrorPayload: Decodable {
    struct Inner: Decodable {
        let code: String?
        let message: String?
    }
    let error: Inner?
    let requestId: String?
}

// MARK: - Sessions Catalog

struct SessionsListResponse: Decodable {
    let sessions: [PierSession]

    enum CodingKeys: String, CodingKey { case sessions }

    init(from decoder: Decoder) throws {
        if let container = try? decoder.container(keyedBy: CodingKeys.self),
           container.contains(.sessions) {
            self.sessions = container.decodeLossyArray(PierSession.self, forKey: .sessions)
            return
        }
        var arr = try decoder.unkeyedContainer()
        var out: [PierSession] = []
        while !arr.isAtEnd {
            if let item = try? arr.decode(PierSession.self) {
                out.append(item)
            } else {
                _ = try? arr.decode(AnyDecodableSkip.self)
            }
        }
        self.sessions = out
    }
}

struct PierDeviceRef: Codable, Equatable {
    let id: String?
    let name: String?
    let online: Bool?
    let role: String?
    let host: String?
    let origin: String?

    enum CodingKeys: String, CodingKey {
        case id, name, online, role, host, origin
    }

    init(id: String? = nil, name: String? = nil, online: Bool? = nil, role: String? = nil, host: String? = nil, origin: String? = nil) {
        self.id = id; self.name = name; self.online = online; self.role = role; self.host = host; self.origin = origin
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try? c.decodeIfPresent(FlexString.self, forKey: .id)?.value
        name = try? c.decodeIfPresent(String.self, forKey: .name)
        online = try? c.decodeIfPresent(Bool.self, forKey: .online)
        role = try? c.decodeIfPresent(String.self, forKey: .role)
        host = try? c.decodeIfPresent(String.self, forKey: .host)
        origin = try? c.decodeIfPresent(String.self, forKey: .origin)
    }
}

struct PierWaitingItem: Codable, Equatable {
    let id: String?
    let kind: String?
    let count: Int?
    let label: String?
    let since: String?

    enum CodingKeys: String, CodingKey { case id, kind, count, label, since }

    init(id: String? = nil, kind: String? = nil, count: Int? = nil, label: String? = nil, since: String? = nil) {
        self.id = id; self.kind = kind; self.count = count; self.label = label; self.since = since
    }

    init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer(),
           let str = try? single.decode(String.self) {
            self.id = nil; self.kind = str; self.count = 1; self.label = str; self.since = nil
            return
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try? c.decodeIfPresent(FlexString.self, forKey: .id)?.value
        kind = try? c.decodeIfPresent(String.self, forKey: .kind)
        count = try? c.decodeIfPresent(Int.self, forKey: .count)
        label = try? c.decodeIfPresent(String.self, forKey: .label)
        since = try? c.decodeIfPresent(String.self, forKey: .since)
    }
}

struct PierActivityFocus: Codable, Equatable {
    let text: String?
    let since: String?
}

struct PierActivity: Codable, Equatable {
    let state: String?
    let since: String?
    let waiting: [PierWaitingItem]?
    let focus: PierActivityFocus?
    let activeTool: String?

    enum CodingKeys: String, CodingKey { case state, since, waiting, focus, activeTool }

    init(state: String? = nil, since: String? = nil, waiting: [PierWaitingItem]? = nil, focus: PierActivityFocus? = nil, activeTool: String? = nil) {
        self.state = state; self.since = since; self.waiting = waiting; self.focus = focus; self.activeTool = activeTool
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        state = try? c.decodeIfPresent(String.self, forKey: .state)
        since = try? c.decodeIfPresent(String.self, forKey: .since)
        let list = c.decodeLossyArray(PierWaitingItem.self, forKey: .waiting)
        waiting = list.isEmpty ? nil : list
        focus = try? c.decodeIfPresent(PierActivityFocus.self, forKey: .focus)
        activeTool = try? c.decodeIfPresent(String.self, forKey: .activeTool)
    }

    var normalizedState: String { state ?? "idle" }
    var isRunning: Bool { normalizedState == "running" }
    var isWaitingApproval: Bool { normalizedState == "waiting-approval" }
    var isWaitingInput: Bool { normalizedState == "waiting-input" }
    var hasWaitingItems: Bool { (waiting?.isEmpty == false) }
    /// True whenever the agent is actively executing OR waiting on an active background task/subagent (excluding standing cron/timers).
    var isActivelyWorking: Bool {
        if isRunning { return true }
        guard let list = waiting, !list.isEmpty else { return false }
        return list.contains { ($0.kind ?? "") != "timer" }
    }
    var needsAttention: Bool { isWaitingApproval || isWaitingInput }

    var waitingSummary: String? {
        guard let list = waiting, !list.isEmpty else { return nil }
        let total = list.reduce(0) { $0 + ($1.count ?? 1) }
        if let firstLabel = list.first?.label, !firstLabel.isEmpty, total == 1 {
            return "等待 \(firstLabel)"
        }
        switch list.first?.kind {
        case "subagent": return "等待子 Agent (\(total))"
        case "timer": return "定时等待中"
        case "thread": return "等待线程 (\(total))"
        default: return "等待任务 (\(total))"
        }
    }
}

struct PierSession: Codable, Equatable, Identifiable {
    let id: String
    let nativeId: String?
    let agent: String?
    let title: String?
    let customTitle: String?
    let cwd: String?
    let updatedAt: String?
    let createdAt: String?
    let recencyAt: String?
    let lastCompletedAt: String?
    let archived: Bool?
    let visibility: String?
    let pierMcp: String?
    let device: PierDeviceRef?
    let activity: PierActivity?
    let preview: String?
    let summary: String?
    let lastMessageText: String?
    let provider: String?
    let model: String?
    let effort: String?

    enum CodingKeys: String, CodingKey {
        case id, nativeId, agent, title, customTitle, cwd, updatedAt, createdAt, recencyAt, lastCompletedAt
        case archived, visibility, pierMcp, device, activity, preview, summary, lastMessageText
        case provider, model, effort
    }

    init(
        id: String, nativeId: String?, agent: String?, title: String?, customTitle: String?,
        cwd: String?, updatedAt: String?, createdAt: String?, archived: Bool?,
        visibility: String?, pierMcp: String?, device: PierDeviceRef?, activity: PierActivity?,
        preview: String?, summary: String?, lastMessageText: String?,
        recencyAt: String? = nil, lastCompletedAt: String? = nil,
        provider: String? = nil, model: String? = nil, effort: String? = nil
    ) {
        self.id = id; self.nativeId = nativeId; self.agent = agent; self.title = title
        self.customTitle = customTitle; self.cwd = cwd; self.updatedAt = updatedAt
        self.createdAt = createdAt; self.recencyAt = recencyAt; self.lastCompletedAt = lastCompletedAt
        self.archived = archived; self.visibility = visibility
        self.pierMcp = pierMcp; self.device = device; self.activity = activity
        self.preview = preview; self.summary = summary; self.lastMessageText = lastMessageText
        self.provider = provider; self.model = model; self.effort = effort
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(FlexString.self, forKey: .id).value
        nativeId = try? c.decodeIfPresent(FlexString.self, forKey: .nativeId)?.value
        agent = try? c.decodeIfPresent(String.self, forKey: .agent)
        title = try? c.decodeIfPresent(String.self, forKey: .title)
        customTitle = try? c.decodeIfPresent(String.self, forKey: .customTitle)
        cwd = try? c.decodeIfPresent(String.self, forKey: .cwd)
        updatedAt = try? c.decodeIfPresent(String.self, forKey: .updatedAt)
        createdAt = try? c.decodeIfPresent(String.self, forKey: .createdAt)
        recencyAt = try? c.decodeIfPresent(String.self, forKey: .recencyAt)
        lastCompletedAt = try? c.decodeIfPresent(String.self, forKey: .lastCompletedAt)
        archived = try? c.decodeIfPresent(Bool.self, forKey: .archived)
        visibility = try? c.decodeIfPresent(String.self, forKey: .visibility)
        pierMcp = try? c.decodeIfPresent(FlexString.self, forKey: .pierMcp)?.value
        device = try? c.decodeIfPresent(PierDeviceRef.self, forKey: .device)
        activity = try? c.decodeIfPresent(PierActivity.self, forKey: .activity)
        preview = try? c.decodeIfPresent(String.self, forKey: .preview)
        summary = try? c.decodeIfPresent(String.self, forKey: .summary)
        lastMessageText = try? c.decodeIfPresent(String.self, forKey: .lastMessageText)
        provider = try? c.decodeIfPresent(String.self, forKey: .provider)
        model = try? c.decodeIfPresent(String.self, forKey: .model)
        effort = try? c.decodeIfPresent(String.self, forKey: .effort)
    }

    /// Best timestamp matching AI Pier Web's recency priority (`recencyAt ?? updatedAt`).
    var displayTimestamp: String? {
        if let r = recencyAt, !r.isEmpty { return r }
        if let u = updatedAt, !u.isEmpty { return u }
        return createdAt
    }

    var displayTitle: String {
        if let c = customTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !c.isEmpty { return c }
        if let t = title?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty { return t }
        return id
    }

    var deviceDisplayName: String {
        if let name = device?.name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            return name
        }
        return "本机中控"
    }

    var shortPath: String {
        guard let cwd = cwd, !cwd.isEmpty else { return "" }
        let comps = cwd.split(separator: "/")
        if comps.count <= 2 { return cwd }
        return "…/" + comps.suffix(2).joined(separator: "/")
    }

    var realPreview: String? {
        let cwdTrim = (cwd ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let shortTrim = shortPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let titleTrim = displayTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        for cand in [preview, lastMessageText, summary] {
            if let s = cand?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
                if s == cwdTrim || s == shortTrim || s == titleTrim { continue }
                return s
            }
        }
        return nil
    }

    var displayPreview: String {
        realPreview ?? (shortPath.isEmpty ? id : shortPath)
    }
}

struct ReadCursorsResponse: Decodable {
    let cursors: [String: String]?

    enum CodingKeys: String, CodingKey { case cursors }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        cursors = try? c.decodeIfPresent([String: String].self, forKey: .cursors)
    }
}

// MARK: - Session Detail, Turns & Messages

struct PierSessionAccess: Codable, Equatable {
    let mode: String?
}

struct PierLiveVersion: Codable, Equatable {
    let epoch: String?
    let sequence: Int?

    enum CodingKeys: String, CodingKey { case epoch, sequence }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        epoch = try? c.decodeIfPresent(FlexString.self, forKey: .epoch)?.value
        sequence = try? c.decodeIfPresent(Int.self, forKey: .sequence)
    }
}

struct PierTurn: Codable, Equatable, Identifiable {
    let id: String
    let status: String?
    let startedAt: String?
    let completedAt: String?
    let durationMs: Double?

    enum CodingKeys: String, CodingKey { case id, status, startedAt, completedAt, durationMs }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(FlexString.self, forKey: .id).value) ?? UUID().uuidString
        status = try? c.decodeIfPresent(String.self, forKey: .status)
        startedAt = try? c.decodeIfPresent(String.self, forKey: .startedAt)
        completedAt = try? c.decodeIfPresent(String.self, forKey: .completedAt)
        durationMs = try? c.decodeIfPresent(Double.self, forKey: .durationMs)
    }
}

struct PierToolCommand: Codable, Equatable {
    let text: String?

    enum CodingKeys: String, CodingKey { case text }

    init(text: String?) { self.text = text }

    init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer(),
           let str = try? single.decode(String.self) {
            self.text = str
            return
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.text = try? c.decodeIfPresent(String.self, forKey: .text)
    }
}

struct PierFileChange: Codable, Equatable {
    let path: String?
    let kind: String?
    let diff: String?
}

struct PierToolBodyRef: Codable, Equatable {
    let turnId: String
    let itemId: String
    let revision: String

    enum CodingKeys: String, CodingKey { case turnId, itemId, revision }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        turnId = try c.decode(FlexString.self, forKey: .turnId).value
        itemId = try c.decode(FlexString.self, forKey: .itemId).value
        revision = try c.decode(FlexString.self, forKey: .revision).value
    }
}

struct PierPlanStep: Codable, Equatable {
    let text: String
    let status: String?

    enum CodingKeys: String, CodingKey { case text, title, step, status }

    init(text: String, status: String?) {
        self.text = text
        self.status = status
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let t = (try? c.decodeIfPresent(String.self, forKey: .text))
            ?? (try? c.decodeIfPresent(String.self, forKey: .title))
            ?? (try? c.decodeIfPresent(String.self, forKey: .step))
            ?? ""
        text = t
        status = try? c.decodeIfPresent(String.self, forKey: .status)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(text, forKey: .text)
        try c.encodeIfPresent(status, forKey: .status)
    }

    var normalizedStatus: String {
        switch (status ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "completed", "done": return "completed"
        case "in_progress", "inprogress", "running": return "in_progress"
        case "failed", "error": return "failed"
        case "skipped": return "skipped"
        case "cancelled", "canceled", "interrupted": return "cancelled"
        default: return "pending"
        }
    }
}

struct PierLatestPlan: Decodable, Equatable {
    let messageId: String?
    let turnId: String?
    let text: String?
    let steps: [PierPlanStep]

    enum CodingKeys: String, CodingKey { case messageId, turnId, text, steps }

    init(messageId: String? = nil, turnId: String? = nil, text: String? = nil, steps: [PierPlanStep]) {
        self.messageId = messageId; self.turnId = turnId; self.text = text; self.steps = steps
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        messageId = try? c.decodeIfPresent(FlexString.self, forKey: .messageId)?.value
        turnId = try? c.decodeIfPresent(FlexString.self, forKey: .turnId)?.value
        text = try? c.decodeIfPresent(String.self, forKey: .text)
        steps = c.decodeLossyArray(PierPlanStep.self, forKey: .steps)
    }
}

struct PierQuestionOption: Codable, Equatable {
    let id: String?
    let label: String?
    let value: String?
    let description: String?

    var optionValue: String { value ?? label ?? id ?? "" }
    var optionTitle: String { label ?? value ?? id ?? "" }
}

struct PierQuestionItem: Codable, Equatable {
    let id: String
    let customId: String?
    let header: String?
    let question: String?
    let prompt: String?
    let multiple: Bool?
    let required: Bool?
    let options: [PierQuestionOption]?

    var displayPrompt: String { question ?? prompt ?? header ?? id }
}

struct PierCardPayload: Codable, Equatable {
    let summary: String?
    let title: String?
}

struct PierMessagePresentation: Codable, Equatable {
    let kind: String
    let name: String?
    let title: String?
    let status: String?
    let actionKind: String?
    let readPath: String?
    let callId: String?
    let command: PierToolCommand?
    let input: AnyJSON?
    let output: AnyJSON?
    let durationMs: Double?
    let exitCode: Int?
    let changes: [PierFileChange]?
    let bodyRef: PierToolBodyRef?
    let steps: [PierPlanStep]?
    let imageKey: String?
    let mediaType: String?
    let imageSource: String?
    let htmlKey: String?
    let card: PierCardPayload?
    let key: String?
    let questions: [PierQuestionItem]?
    let answered: Bool?

    enum CodingKeys: String, CodingKey {
        case kind, name, title, status, actionKind, readPath, callId, command
        case input, output, durationMs, exitCode, changes, bodyRef, steps
        case imageKey, mediaType, imageSource, htmlKey, card, key, questions, answered
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = (try? c.decode(String.self, forKey: .kind)) ?? "unknown"
        name = try? c.decodeIfPresent(String.self, forKey: .name)
        title = try? c.decodeIfPresent(String.self, forKey: .title)
        status = try? c.decodeIfPresent(String.self, forKey: .status)
        actionKind = try? c.decodeIfPresent(String.self, forKey: .actionKind)
        readPath = try? c.decodeIfPresent(String.self, forKey: .readPath)
        callId = try? c.decodeIfPresent(FlexString.self, forKey: .callId)?.value
        command = try? c.decodeIfPresent(PierToolCommand.self, forKey: .command)
        input = try? c.decodeIfPresent(AnyJSON.self, forKey: .input)
        output = try? c.decodeIfPresent(AnyJSON.self, forKey: .output)
        durationMs = try? c.decodeIfPresent(Double.self, forKey: .durationMs)
        exitCode = try? c.decodeIfPresent(Int.self, forKey: .exitCode)
        let ch = c.decodeLossyArray(PierFileChange.self, forKey: .changes)
        changes = ch.isEmpty ? nil : ch
        bodyRef = try? c.decodeIfPresent(PierToolBodyRef.self, forKey: .bodyRef)
        let st = c.decodeLossyArray(PierPlanStep.self, forKey: .steps)
        steps = st.isEmpty ? nil : st
        imageKey = try? c.decodeIfPresent(String.self, forKey: .imageKey)
        mediaType = try? c.decodeIfPresent(String.self, forKey: .mediaType)
        imageSource = try? c.decodeIfPresent(String.self, forKey: .imageSource)
        htmlKey = try? c.decodeIfPresent(String.self, forKey: .htmlKey)
        card = try? c.decodeIfPresent(PierCardPayload.self, forKey: .card)
        key = try? c.decodeIfPresent(FlexString.self, forKey: .key)?.value
        let qs = c.decodeLossyArray(PierQuestionItem.self, forKey: .questions)
        questions = qs.isEmpty ? nil : qs
        answered = try? c.decodeIfPresent(Bool.self, forKey: .answered)
    }
}

struct PierMessage: Codable, Equatable, Identifiable {
    let id: String
    let turnId: String?
    let sourceMessageId: String?
    let role: String
    let phase: String?
    let at: String?
    let text: String?
    let presentation: PierMessagePresentation?
    var provisional: Bool?
    var streamInterrupted: Bool?

    enum CodingKeys: String, CodingKey {
        case id, turnId, sourceMessageId, role, phase, at, text, presentation, provisional, streamInterrupted
    }

    init(
        id: String, turnId: String?, sourceMessageId: String?, role: String, phase: String?,
        at: String?, text: String?, presentation: PierMessagePresentation?,
        provisional: Bool? = nil, streamInterrupted: Bool? = nil
    ) {
        self.id = id; self.turnId = turnId; self.sourceMessageId = sourceMessageId
        self.role = role; self.phase = phase; self.at = at; self.text = text
        self.presentation = presentation; self.provisional = provisional; self.streamInterrupted = streamInterrupted
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(FlexString.self, forKey: .id).value) ?? UUID().uuidString
        turnId = try? c.decodeIfPresent(FlexString.self, forKey: .turnId)?.value
        sourceMessageId = try? c.decodeIfPresent(FlexString.self, forKey: .sourceMessageId)?.value
        role = (try? c.decode(String.self, forKey: .role)) ?? "assistant"
        phase = try? c.decodeIfPresent(String.self, forKey: .phase)
        at = try? c.decodeIfPresent(String.self, forKey: .at)
        text = try? c.decodeIfPresent(String.self, forKey: .text)
        presentation = try? c.decodeIfPresent(PierMessagePresentation.self, forKey: .presentation)
        provisional = try? c.decodeIfPresent(Bool.self, forKey: .provisional)
        streamInterrupted = try? c.decodeIfPresent(Bool.self, forKey: .streamInterrupted)
    }

    var safeText: String { text ?? "" }
}

struct PierHistoryInfo: Decodable, Equatable {
    let before: String?
}

struct PierHistoryResponse: Decodable {
    let sessionId: String?
    let turns: [PierTurn]?
    let messages: [PierMessage]
    let history: PierHistoryInfo?

    enum CodingKeys: String, CodingKey { case sessionId, turns, messages, history }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sessionId = try? c.decodeIfPresent(FlexString.self, forKey: .sessionId)?.value
        let t = c.decodeLossyArray(PierTurn.self, forKey: .turns)
        turns = t.isEmpty ? nil : t
        messages = c.decodeLossyArray(PierMessage.self, forKey: .messages)
        history = try? c.decodeIfPresent(PierHistoryInfo.self, forKey: .history)
    }
}

struct PierReplySelection: Codable, Equatable {
    let permissionMode: String?
    let model: String?
    let effort: String?
}

struct PierLastFailure: Codable, Equatable {
    let kind: String?
    let detail: String?
    let agent: String?
    let providerId: String?
}

struct PierModelsControls: Codable, Equatable {
    let model: Bool?
    let effort: Bool?
}

struct PierSessionDetail: Decodable {
    let session: PierSession
    let turns: [PierTurn]?
    let messages: [PierMessage]
    let access: PierSessionAccess?
    let canSend: Bool?
    let canSteer: Bool?
    let steerableTurnId: String?
    let canReview: Bool?
    let acceptsImages: Bool?
    let canConfigureReply: Bool?
    let replyControls: PierModelsControls?
    let interruptibleTurnId: String?
    let liveVersion: PierLiveVersion?
    let history: PierHistoryInfo?
    let replySelection: PierReplySelection?
    let lastReplyModel: String?
    let latestPlan: PierLatestPlan?
    let lastFailure: PierLastFailure?
    let provider: String?

    enum CodingKeys: String, CodingKey {
        case session, turns, messages, access, canSend, canSteer, steerableTurnId
        case canReview, acceptsImages, canConfigureReply, replyControls
        case interruptibleTurnId, liveVersion, history, replySelection, lastReplyModel, latestPlan, lastFailure, provider
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        session = try c.decode(PierSession.self, forKey: .session)
        let t = c.decodeLossyArray(PierTurn.self, forKey: .turns)
        turns = t.isEmpty ? nil : t
        messages = c.decodeLossyArray(PierMessage.self, forKey: .messages)
        access = try? c.decodeIfPresent(PierSessionAccess.self, forKey: .access)
        canSend = try? c.decodeIfPresent(Bool.self, forKey: .canSend)
        canSteer = try? c.decodeIfPresent(Bool.self, forKey: .canSteer)
        steerableTurnId = try? c.decodeIfPresent(FlexString.self, forKey: .steerableTurnId)?.value
        canReview = try? c.decodeIfPresent(Bool.self, forKey: .canReview)
        acceptsImages = try? c.decodeIfPresent(Bool.self, forKey: .acceptsImages)
        canConfigureReply = try? c.decodeIfPresent(Bool.self, forKey: .canConfigureReply)
        replyControls = try? c.decodeIfPresent(PierModelsControls.self, forKey: .replyControls)
        interruptibleTurnId = try? c.decodeIfPresent(FlexString.self, forKey: .interruptibleTurnId)?.value
        liveVersion = try? c.decodeIfPresent(PierLiveVersion.self, forKey: .liveVersion)
        history = try? c.decodeIfPresent(PierHistoryInfo.self, forKey: .history)
        replySelection = try? c.decodeIfPresent(PierReplySelection.self, forKey: .replySelection)
        lastReplyModel = try? c.decodeIfPresent(String.self, forKey: .lastReplyModel)
        latestPlan = try? c.decodeIfPresent(PierLatestPlan.self, forKey: .latestPlan)
        lastFailure = try? c.decodeIfPresent(PierLastFailure.self, forKey: .lastFailure)
        provider = try? c.decodeIfPresent(String.self, forKey: .provider)
    }
}

struct PierLiveMessage: Decodable {
    let id: String
    let turnId: String?
    let sourceMessageId: String?
    let text: String?
    let at: String?
    let phase: String?
    let anchor: String?
    let streamInterrupted: Bool?

    enum CodingKeys: String, CodingKey {
        case id, turnId, sourceMessageId, text, at, phase, anchor, streamInterrupted
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(FlexString.self, forKey: .id).value) ?? UUID().uuidString
        turnId = try? c.decodeIfPresent(FlexString.self, forKey: .turnId)?.value
        sourceMessageId = try? c.decodeIfPresent(FlexString.self, forKey: .sourceMessageId)?.value
        text = try? c.decodeIfPresent(String.self, forKey: .text)
        at = try? c.decodeIfPresent(String.self, forKey: .at)
        phase = try? c.decodeIfPresent(String.self, forKey: .phase)
        anchor = try? c.decodeIfPresent(String.self, forKey: .anchor)
        streamInterrupted = try? c.decodeIfPresent(Bool.self, forKey: .streamInterrupted)
    }
}

struct PierLiveResponse: Decodable {
    let sessionId: String?
    let version: PierLiveVersion?
    let messages: [PierLiveMessage]?

    enum CodingKeys: String, CodingKey { case sessionId, version, messages }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sessionId = try? c.decodeIfPresent(FlexString.self, forKey: .sessionId)?.value
        version = try? c.decodeIfPresent(PierLiveVersion.self, forKey: .version)
        messages = c.decodeLossyArray(PierLiveMessage.self, forKey: .messages)
    }
}

struct PierToolBodyResponse: Decodable {
    let command: PierToolCommand?
    let input: AnyJSON?
    let output: AnyJSON?
    let changes: [PierFileChange]?
    let durationMs: Double?
    let exitCode: Int?

    enum CodingKeys: String, CodingKey { case command, input, output, changes, durationMs, exitCode }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        command = try? c.decodeIfPresent(PierToolCommand.self, forKey: .command)
        input = try? c.decodeIfPresent(AnyJSON.self, forKey: .input)
        output = try? c.decodeIfPresent(AnyJSON.self, forKey: .output)
        let ch = c.decodeLossyArray(PierFileChange.self, forKey: .changes)
        changes = ch.isEmpty ? nil : ch
        durationMs = try? c.decodeIfPresent(Double.self, forKey: .durationMs)
        exitCode = try? c.decodeIfPresent(Int.self, forKey: .exitCode)
    }
}

// MARK: - Approvals

struct PierApproval: Codable, Equatable, Identifiable {
    let key: String
    let title: String?
    let description: String?
    let command: String?
    let choices: [String]?

    enum CodingKeys: String, CodingKey { case key, title, description, command, choices }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = try c.decode(FlexString.self, forKey: .key).value
        title = try? c.decodeIfPresent(String.self, forKey: .title)
        description = try? c.decodeIfPresent(String.self, forKey: .description)
        command = try? c.decodeIfPresent(String.self, forKey: .command)
        choices = try? c.decodeIfPresent([String].self, forKey: .choices)
    }

    var id: String { key }
    var displayTitle: String { title?.isEmpty == false ? title! : "需要审批确认" }
    var displayDescription: String {
        if let d = description, !d.isEmpty { return d }
        if let c = command, !c.isEmpty { return c }
        return "Agent 请求执行高风险操作，请确认是否放行。"
    }
}

// MARK: - Models, Permission Modes & Creation

struct PierPermissionMode: Codable, Equatable {
    let id: String
    let label: String?
    let name: String?
    let description: String?
    let requiresConfirmation: Bool?

    var displayName: String { label ?? name ?? id }
}

struct PierPermissionModesResponse: Decodable {
    let current: String?
    let modes: [PierPermissionMode]?

    enum CodingKeys: String, CodingKey { case current, modes }

    init(from decoder: Decoder) throws {
        if let c = try? decoder.container(keyedBy: CodingKeys.self),
           c.contains(.modes) || c.contains(.current) {
            current = try? c.decodeIfPresent(String.self, forKey: .current)
            modes = c.decodeLossyArray(PierPermissionMode.self, forKey: .modes)
            return
        }
        var arr = try decoder.unkeyedContainer()
        var out: [PierPermissionMode] = []
        while !arr.isAtEnd {
            if let item = try? arr.decode(PierPermissionMode.self) {
                out.append(item)
            } else {
                _ = try? arr.decode(AnyDecodableSkip.self)
            }
        }
        current = nil
        modes = out
    }
}

struct PierModelEffort: Codable, Equatable {
    let id: String
    let description: String?

    static func displayLabel(for rawId: String?) -> String? {
        guard let raw = rawId?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        switch raw.lowercased() {
        case "none": return "无"
        case "minimal": return "极低"
        case "low": return "低"
        case "medium": return "中"
        case "high": return "高"
        case "xhigh": return "很高"
        case "ultra": return "超高"
        case "max": return "最高"
        case "persistent": return "持续"
        case "auto": return "自动"
        default: return raw
        }
    }

    static func tierRank(for rawId: String) -> Int? {
        switch rawId.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "none": return 0
        case "minimal": return 1
        case "low": return 2
        case "medium": return 3
        case "high": return 4
        case "xhigh": return 5
        case "ultra": return 6
        case "max": return 7
        case "persistent": return 8
        default: return nil
        }
    }

    var displayName: String {
        Self.displayLabel(for: id) ?? id
    }
}

struct PierModelOption: Codable, Equatable {
    let id: String
    let name: String?
    let isDefault: Bool?
    let defaultEffort: String?
    let efforts: [PierModelEffort]?

    enum CodingKeys: String, CodingKey { case id, name, isDefault, defaultEffort, efforts }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(FlexString.self, forKey: .id).value
        name = try? c.decodeIfPresent(String.self, forKey: .name)
        isDefault = try? c.decodeIfPresent(Bool.self, forKey: .isDefault)
        defaultEffort = try? c.decodeIfPresent(String.self, forKey: .defaultEffort)
        let e = c.decodeLossyArray(PierModelEffort.self, forKey: .efforts)
        efforts = e.isEmpty ? nil : e
    }

    var displayName: String { name ?? id }

    /// Resolves a valid effort ID for this model:
    /// - Returns `nil` when the model exposes no selectable efforts (e.g. `agy-app` tier models).
    /// - Matches `preferred` case-insensitively first, then snaps by `tierRank` (tie-breaking upward so high/max intent is never silently dropped to `low`!).
    /// - Falls back to `fallback`, then `defaultEffort`, then the model's first supported effort.
    func resolveEffort(preferred: String?, fallback: String? = nil) -> String? {
        guard let supported = efforts, !supported.isEmpty else { return nil }
        if let rawPref = preferred?.trimmingCharacters(in: .whitespacesAndNewlines), !rawPref.isEmpty {
            if let exact = supported.first(where: { $0.id.caseInsensitiveCompare(rawPref) == .orderedSame }) {
                return exact.id
            }
            if let targetRank = PierModelEffort.tierRank(for: rawPref) {
                var bestId: String?
                var bestDist = Int.max
                var bestRank = Int.min
                for item in supported {
                    guard let r = PierModelEffort.tierRank(for: item.id) else { continue }
                    let dist = abs(r - targetRank)
                    if dist < bestDist || (dist == bestDist && r > bestRank) {
                        bestDist = dist
                        bestRank = r
                        bestId = item.id
                    }
                }
                if let bestId { return bestId }
            }
        }
        if let rawFallback = fallback?.trimmingCharacters(in: .whitespacesAndNewlines), !rawFallback.isEmpty,
           let matchedFallback = supported.first(where: { $0.id.caseInsensitiveCompare(rawFallback) == .orderedSame }) {
            return matchedFallback.id
        }
        if let def = defaultEffort?.trimmingCharacters(in: .whitespacesAndNewlines), !def.isEmpty,
           let matchedDef = supported.first(where: { $0.id.caseInsensitiveCompare(def) == .orderedSame }) {
            return matchedDef.id
        }
        return supported.first?.id
    }
}

struct PierModelsCurrent: Codable, Equatable {
    let model: String?
    let effort: String?
}

struct PierModelsResponse: Decodable {
    let controls: PierModelsControls?
    let current: PierModelsCurrent?
    let models: [PierModelOption]?

    enum CodingKeys: String, CodingKey { case controls, current, models }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        controls = try? c.decodeIfPresent(PierModelsControls.self, forKey: .controls)
        current = try? c.decodeIfPresent(PierModelsCurrent.self, forKey: .current)
        models = c.decodeLossyArray(PierModelOption.self, forKey: .models)
    }
}

struct PierProviderInfo: Decodable, Equatable {
    let id: String
    let label: String?
    let mode: String?
    let wireApi: String?
    let agents: [String]?
    let isDefault: Bool?
    let hasCredentials: Bool?

    var displayName: String { label ?? id }
    var isProxy: Bool { mode == "proxy" }
}

struct PierCreateChannel: Decodable, Equatable {
    let agent: String
    let agentLabel: String?
    let providerId: String
    let providerLabel: String?
    let mode: String?
    let canCreate: Bool?
    let isDefaultGateway: Bool?
    let defaultModel: String?

    var displayProvider: String { providerLabel ?? providerId }
    var isProxy: Bool { mode == "proxy" }
}

struct PierCreateCatalogResponse: Decodable {
    let deviceId: String?
    let runtimes: [PierRuntime]
    let providers: [PierProviderInfo]
    let channels: [PierCreateChannel]

    enum CodingKeys: String, CodingKey { case deviceId, runtimes, providers, channels }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        deviceId = try? c.decodeIfPresent(FlexString.self, forKey: .deviceId)?.value
        runtimes = c.decodeLossyArray(PierRuntime.self, forKey: .runtimes)
        providers = c.decodeLossyArray(PierProviderInfo.self, forKey: .providers)
        channels = c.decodeLossyArray(PierCreateChannel.self, forKey: .channels)
    }
}

struct PierRuntime: Codable, Equatable, Identifiable {
    let id: String
    let label: String?
    let canCreate: Bool?
    let canFork: Bool?
    let canListModels: Bool?
    let supportsPierMcp: Bool?
    let boundCwd: String?
    let supportedWireApis: [String]?

    var displayName: String { label ?? PierBrandNames.label(for: id) }
}

struct PierRuntimesWrapper: Decodable {
    let runtimes: [PierRuntime]

    enum CodingKeys: String, CodingKey { case runtimes }

    init(from decoder: Decoder) throws {
        if let c = try? decoder.container(keyedBy: CodingKeys.self), c.contains(.runtimes) {
            runtimes = c.decodeLossyArray(PierRuntime.self, forKey: .runtimes)
            return
        }
        var arr = try decoder.unkeyedContainer()
        var out: [PierRuntime] = []
        while !arr.isAtEnd {
            if let item = try? arr.decode(PierRuntime.self) { out.append(item) }
            else { _ = try? arr.decode(AnyDecodableSkip.self) }
        }
        runtimes = out
    }
}

struct PierDirectoryEntry: Codable, Equatable {
    let path: String
    let name: String?
    let isRepo: Bool?

    var displayName: String { name ?? (path as NSString).lastPathComponent }
}

struct PierDirectoriesResponse: Decodable {
    let home: String?
    let current: String?
    let entries: [PierDirectoryEntry]?
    let suggested: [PierDirectoryEntry]?

    enum CodingKeys: String, CodingKey { case home, current, entries, suggested }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        home = try? c.decodeIfPresent(String.self, forKey: .home)
        current = try? c.decodeIfPresent(String.self, forKey: .current)
        entries = c.decodeLossyArray(PierDirectoryEntry.self, forKey: .entries)
        suggested = c.decodeLossyArray(PierDirectoryEntry.self, forKey: .suggested)
    }
}

struct PierDevicesResponse: Decodable {
    let id: String?
    let name: String?
    let role: String?
    let devices: [PierDeviceRef]?

    enum CodingKeys: String, CodingKey { case id, name, role, devices }

    init(from decoder: Decoder) throws {
        if let c = try? decoder.container(keyedBy: CodingKeys.self) {
            id = try? c.decodeIfPresent(FlexString.self, forKey: .id)?.value
            name = try? c.decodeIfPresent(String.self, forKey: .name)
            role = try? c.decodeIfPresent(String.self, forKey: .role)
            devices = c.decodeLossyArray(PierDeviceRef.self, forKey: .devices)
            return
        }
        var arr = try decoder.unkeyedContainer()
        var out: [PierDeviceRef] = []
        while !arr.isAtEnd {
            if let item = try? arr.decode(PierDeviceRef.self) { out.append(item) }
            else { _ = try? arr.decode(AnyDecodableSkip.self) }
        }
        id = nil; name = nil; role = nil; devices = out
    }
}

struct PierDaemonStatusResponse: Decodable {
    let running: Bool?
    let version: String?
    let deviceName: String?
    let role: String?
    let uptimeMs: Double?
    let pid: Int?
    let status: String?

    enum CodingKeys: String, CodingKey { case running, version, deviceName, role, uptimeMs, pid, status }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        running = try? c.decodeIfPresent(Bool.self, forKey: .running)
        version = try? c.decodeIfPresent(FlexString.self, forKey: .version)?.value
        deviceName = try? c.decodeIfPresent(String.self, forKey: .deviceName)
        role = try? c.decodeIfPresent(String.self, forKey: .role)
        uptimeMs = try? c.decodeIfPresent(Double.self, forKey: .uptimeMs)
        pid = try? c.decodeIfPresent(Int.self, forKey: .pid)
        status = try? c.decodeIfPresent(String.self, forKey: .status)
    }
}

struct PierCreateSessionResponse: Decodable {
    let sessionId: String?
    let id: String?
    let turnId: String?

    var resolvedSessionId: String? { sessionId ?? id }
}

// MARK: - Outbound Payloads

struct PierMentionPayload: Encodable, Equatable {
    let sessionId: String
    let title: String
    let agent: String?
    let deviceName: String?
    let cwd: String?
    let mode: String
}

struct PierImageAttachmentPayload: Encodable, Equatable {
    let mediaType: String
    let data: String
}

// MARK: - SSE Events

struct PierSSEEvent: Decodable {
    let type: String
    let sessionId: String?
    let turnId: String?
    let cursor: Int?
    let observedAt: String?

    enum CodingKeys: String, CodingKey { case type, sessionId, turnId, cursor, observedAt }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        type = (try? c.decode(String.self, forKey: .type)) ?? ""
        sessionId = try? c.decodeIfPresent(FlexString.self, forKey: .sessionId)?.value
        turnId = try? c.decodeIfPresent(FlexString.self, forKey: .turnId)?.value
        cursor = try? c.decodeIfPresent(Int.self, forKey: .cursor)
        observedAt = try? c.decodeIfPresent(String.self, forKey: .observedAt)
    }
}

// MARK: - Date Formatting Helpers

enum PierDateFormatter {
    private static let isoWithFrac: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let isoBasic: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    private static let timeOnly: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    private static let monthDay: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "M/d"
        return f
    }()

    private static var parseCache: [String: Date] = [:]
    private static let cacheLock = NSLock()

    static func parse(_ raw: String?) -> Date? {
        guard let raw = raw, !raw.isEmpty else { return nil }
        cacheLock.lock()
        if let cached = parseCache[raw] {
            cacheLock.unlock()
            return cached
        }
        cacheLock.unlock()

        guard let parsed = isoWithFrac.date(from: raw) ?? isoBasic.date(from: raw) else {
            return nil
        }
        cacheLock.lock()
        if parseCache.count > 2048 {
            parseCache.removeAll(keepingCapacity: true)
        }
        parseCache[raw] = parsed
        cacheLock.unlock()
        return parsed
    }

    static func relativeString(from raw: String?) -> String {
        guard let date = parse(raw) else { return "" }
        let diff = Int(Date().timeIntervalSince(date))
        if diff < 60 { return "刚刚" }
        if diff < 3600 { return "\(diff / 60)m" }
        if diff < 86400 { return "\(diff / 3600)h" }
        if diff < 86400 * 7 { return "\(diff / 86400)d" }
        return monthDay.string(from: date)
    }

    static func elapsedString(since raw: String?) -> String {
        guard let date = parse(raw) else { return "" }
        let sec = max(0, Int(Date().timeIntervalSince(date)))
        if sec < 60 { return "\(sec)s" }
        return "\(sec / 60)m\(sec % 60)s"
    }

    static func clockString(from raw: String?) -> String {
        guard let date = parse(raw) else { return "" }
        return timeOnly.string(from: date)
    }
}

// MARK: - Shared Appearance & Brand Helpers (Cross-Platform)

enum PierAppearanceMode: String, CaseIterable {
    case system
    case light
    case dark

    var displayTitle: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }
}

enum PierBrandNames {
    static func label(for agent: String?) -> String {
        let raw = (agent ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return "Agent" }
        switch raw.lowercased() {
        case "claude", "claude-code": return "Claude"
        case "codex": return "Codex"
        case "agy-app", "agy", "antigravity": return "Antigravity"
        case "gemini": return "Gemini"
        case "workflow": return "Workflow"
        default: return raw
        }
    }

    static func assetName(for agent: String?) -> String? {
        let lower = (agent ?? "").lowercased()
        if lower.contains("claude") { return "brand_claude" }
        if lower.contains("codex") { return "brand_codex" }
        if lower.contains("agy") || lower.contains("antigravity") { return "brand_antigravity" }
        if lower.contains("gemini") { return "brand_gemini" }
        if lower.contains("openai") || lower.contains("gpt") { return "brand_openai" }
        if lower.contains("deepseek") { return "brand_deepseek" }
        if lower.contains("glm") { return "brand_glm" }
        if lower.contains("kimi") { return "brand_kimi" }
        if lower.contains("doubao") { return "brand_doubao" }
        if lower.contains("ark") { return "brand_ark" }
        if lower.contains("qwen") { return "brand_qwen" }
        if lower.contains("minimax") { return "brand_minimax" }
        if lower.contains("workflow") { return "brand_workflow" }
        return nil
    }
}

// MARK: - Agy Panel Plugin API Models (macOS & iOS Shared)

struct AgyPanelCounts: Codable, Equatable {
    let sideQuestions: Int
    let subagents: Int
    let artifacts: Int

    var total: Int { sideQuestions + subagents + artifacts }
}

struct AgySideQuestion: Codable, Equatable, Identifiable {
    let id: String
    let title: String
    let updatedAt: String?
    let hasTranscript: Bool
    let transcriptBytes: Int
}

struct AgySubagent: Codable, Equatable, Identifiable {
    let id: String
    let parentId: String
    let title: String
    let role: String
    let status: String
    let nestingDepth: Int
    let running: Bool
    let killed: Bool
    let stepCount: Int?
    let updatedAt: String?
    let hasTranscript: Bool
    let transcriptBytes: Int

    var shortStatus: String {
        if killed { return "已终止" }
        if running { return "运行中" }
        return "空闲"
    }
}

struct AgyArtifactItem: Codable, Equatable, Identifiable {
    let relPath: String
    let name: String
    let category: String
    let kind: String
    let mimeType: String
    let sizeBytes: Int
    let updatedAt: String?
    let summary: String?
    let userFacing: Bool

    var id: String { relPath }

    var categoryLabel: String {
        switch category {
        case "artifact": return "文档"
        case "scratch": return "临时文件"
        case "uploaded": return "附件"
        default: return category
        }
    }

    var formattedSize: String {
        if sizeBytes < 1024 { return "\(sizeBytes) B" }
        if sizeBytes < 1024 * 1024 { return String(format: "%.1f KB", Double(sizeBytes) / 1024.0) }
        return String(format: "%.1f MB", Double(sizeBytes) / (1024.0 * 1024.0))
    }
}

struct AgyPanelOverview: Codable, Equatable {
    let sessionId: String
    let nativeId: String?
    let agent: String
    let supported: Bool
    let deviceId: String?
    let deviceName: String?
    let canSendSideQuestion: Bool?
    let sidecarReason: String?
    let sideQuestions: [AgySideQuestion]
    let subagents: [AgySubagent]
    let artifacts: [AgyArtifactItem]
    let counts: AgyPanelCounts

    static func empty(sessionId: String, agent: String = "") -> AgyPanelOverview {
        AgyPanelOverview(
            sessionId: sessionId,
            nativeId: nil,
            agent: agent,
            supported: false,
            deviceId: nil,
            deviceName: nil,
            canSendSideQuestion: false,
            sidecarReason: nil,
            sideQuestions: [],
            subagents: [],
            artifacts: [],
            counts: AgyPanelCounts(sideQuestions: 0, subagents: 0, artifacts: 0)
        )
    }
}

struct AgyToolCallSummary: Codable, Equatable, Identifiable {
    let name: String
    let summary: String

    var id: String { "\(name):\(summary)" }
}

struct AgyTranscriptEntry: Codable, Equatable, Identifiable {
    let id: String
    let stepIndex: Int
    let kind: String
    let at: String?
    let model: String?
    let text: String
    let thinking: String?
    let toolCalls: [AgyToolCallSummary]?
}

struct AgyTranscriptResponse: Codable, Equatable {
    let sessionId: String
    let targetId: String
    let targetKind: String
    let title: String
    let role: String?
    let status: String?
    let running: Bool?
    let canSend: Bool?
    let sidecarReason: String?
    let updatedAt: String?
    let totalEntries: Int
    let truncated: Bool
    let entries: [AgyTranscriptEntry]
}

struct AgySendSideQuestionResponse: Codable, Equatable {
    let sessionId: String?
    let ok: Bool?
    let targetId: String?
    let conversationId: String?
}

struct AgyCreateSideChatResponse: Codable, Equatable {
    let sessionId: String?
    let ok: Bool?
    let targetId: String
    let conversationId: String?
    let title: String?
}

struct PierSyncedUIStatePayload: Codable, Equatable {
    var pinnedSessions: [String: Double]?
    var updatedAtMs: Int64?
}

struct PierPluginStateEnvelope: Decodable {
    let state: PierSyncedUIStatePayload?
    let updatedAt: String?
    let revision: Int?
}

enum PierUserQuoteParser {
    static func split(_ raw: String) -> (quote: String?, body: String) {
        let lines = raw.components(separatedBy: "\n")
        var quoteLines: [String] = []
        var idx = 0
        while idx < lines.count {
            let trimmed = lines[idx].trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("> ") {
                quoteLines.append(String(trimmed.dropFirst(2)))
                idx += 1
            } else if trimmed == ">" {
                quoteLines.append("")
                idx += 1
            } else if trimmed.isEmpty && !quoteLines.isEmpty {
                idx += 1
                break
            } else {
                break
            }
        }
        guard !quoteLines.isEmpty else {
            let cleaned = raw.replacingOccurrences(of: "@[Quote]", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            return (nil, cleaned.isEmpty ? raw : cleaned)
        }
        let quote = quoteLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        let body = idx < lines.count
            ? lines[idx...].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            : ""
        return (quote.isEmpty ? nil : quote, body)
    }

    static func composeMessage(quote: String?, body: String) -> String {
        let trimmedBody = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let q = quote?.trimmingCharacters(in: .whitespacesAndNewlines), !q.isEmpty else {
            return trimmedBody
        }
        let quotedBlock = q
            .components(separatedBy: .newlines)
            .map { "> \($0)" }
            .joined(separator: "\n")
        return trimmedBody.isEmpty ? quotedBlock : "\(quotedBlock)\n\n\(trimmedBody)"
    }
}

struct AgyArtifactContentResponse: Codable, Equatable {
    let sessionId: String
    let relPath: String
    let resolvedPath: String?
    let dirPath: String?
    let name: String
    let category: String
    let kind: String
    let mimeType: String
    let encoding: String
    let content: String
    let sizeBytes: Int
    let updatedAt: String?
    let summary: String?
    let truncated: Bool
    let embeddedAssets: [String: String]?

    /// Parses `#L10`, `#L10-L20`, or `#L10-20` URL fragments into 1-based `(startLine, endLine)`.
    static func parseLineFragment(_ fragment: String?) -> (start: Int, end: Int)? {
        guard let raw = fragment?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        let upper = raw.uppercased()
        guard upper.hasPrefix("L") else { return nil }
        let body = String(upper.dropFirst())
        let parts = body.split(separator: "-").map { str -> String in
            let s = String(str)
            return s.hasPrefix("L") ? String(s.dropFirst()) : s
        }
        guard let first = parts.first, let start = Int(first), start >= 1 else { return nil }
        if parts.count >= 2, let end = Int(parts[1]), end >= start {
            return (start, end)
        }
        return (start, start)
    }
}

// MARK: - Shared Agy Transcript Work-Group Folding (macOS & iOS)

struct AgyFoldedWorkStep: Equatable, Identifiable {
    enum Kind: Equatable {
        case thinking
        case tool(name: String)
        case system
    }

    let id: String
    let kind: Kind
    let title: String
    var detail: String
    let at: String?

    var symbolName: String {
        switch kind {
        case .thinking:
            return "sparkles"
        case .system:
            return "info.circle"
        case .tool(let name):
            let lower = name.lowercased()
            if lower.contains("command") || lower.contains("bash") || lower.contains("shell") || lower.contains("exec") {
                return "terminal"
            }
            if lower.contains("read") || lower.contains("grep") || lower.contains("search") || lower.contains("find") || lower.contains("list") {
                return "doc.text.magnifyingglass"
            }
            if lower.contains("edit") || lower.contains("write") || lower.contains("replace") {
                return "pencil"
            }
            if lower.contains("web") || lower.contains("browser") {
                return "globe"
            }
            return "wrench"
        }
    }
}

// MARK: - Unified WorkGroup Elapsed Duration Calculator & Formatter (1:1 Agy App `1m 56s` Style)

struct PierWorkGroupTiming: Equatable {
    let startDate: Date?
    let staticDurationSeconds: TimeInterval?

    static func compute(
        steps: [PierMessage],
        precedingUserAt: String?,
        followingAssistantAt: String?,
        activitySince: String?,
        isRunning: Bool
    ) -> PierWorkGroupTiming {
        let stepDates = steps.compactMap { PierDateFormatter.parse($0.at) }
        var start = stepDates.min()
        if let firstStep = start,
           let prevUser = PierDateFormatter.parse(precedingUserAt) {
            let gap = firstStep.timeIntervalSince(prevUser)
            if gap >= 0 && gap <= 90 {
                start = prevUser
            }
        }
        if isRunning {
            let resolvedStart = start
                ?? PierDateFormatter.parse(precedingUserAt)
                ?? PierDateFormatter.parse(activitySince)
                ?? Date()
            return PierWorkGroupTiming(startDate: resolvedStart, staticDurationSeconds: nil)
        }

        let explicitDur = steps.compactMap { $0.presentation?.durationMs }.reduce(0, +) / 1000.0
        guard let s = start else {
            return PierWorkGroupTiming(startDate: nil, staticDurationSeconds: explicitDur > 0.2 ? explicitDur : nil)
        }
        let lastStep = stepDates.max() ?? s
        let lastToolDur = max(0, (steps.last?.presentation?.durationMs ?? 0) / 1000.0)
        var end = lastStep.addingTimeInterval(lastToolDur)
        if let nextAsst = PierDateFormatter.parse(followingAssistantAt) {
            let tailGap = nextAsst.timeIntervalSince(lastStep)
            if tailGap >= 0 && tailGap <= 300 {
                end = max(end, nextAsst)
            }
        }
        let elapsed = max(explicitDur, end.timeIntervalSince(s))
        return PierWorkGroupTiming(startDate: s, staticDurationSeconds: max(1.0, elapsed))
    }

    static func computeForAgySteps(
        steps: [AgyFoldedWorkStep],
        precedingUserAt: String?,
        followingAssistantAt: String?,
        isRunning: Bool
    ) -> PierWorkGroupTiming {
        let stepDates = steps.compactMap { PierDateFormatter.parse($0.at) }
        var start = stepDates.min()
        if let firstStep = start,
           let prevUser = PierDateFormatter.parse(precedingUserAt) {
            let gap = firstStep.timeIntervalSince(prevUser)
            if gap >= 0 && gap <= 90 {
                start = prevUser
            }
        }
        if isRunning {
            return PierWorkGroupTiming(startDate: start, staticDurationSeconds: nil)
        }
        guard let s = start else {
            return PierWorkGroupTiming(startDate: nil, staticDurationSeconds: nil)
        }
        var end = stepDates.max() ?? s
        if let nextAsst = PierDateFormatter.parse(followingAssistantAt) {
            let tailGap = nextAsst.timeIntervalSince(end)
            if tailGap >= 0 && tailGap <= 300 {
                end = max(end, nextAsst)
            }
        }
        let elapsed = end.timeIntervalSince(s)
        return PierWorkGroupTiming(startDate: s, staticDurationSeconds: elapsed >= 0.5 ? elapsed : nil)
    }

    func formattedText(now: Date = Date(), isRunning: Bool) -> String? {
        if isRunning {
            guard let s = startDate else { return nil }
            return Self.format(seconds: max(1.0, now.timeIntervalSince(s)))
        }
        guard let dur = staticDurationSeconds else { return nil }
        return Self.format(seconds: dur)
    }

    static func format(seconds: TimeInterval) -> String {
        let total = max(1, Int(seconds.rounded()))
        if total < 60 {
            return "\(total)s"
        }
        if total < 3600 {
            return "\(total / 60)m \(total % 60)s"
        }
        return "\(total / 3600)h \((total % 3600) / 60)m"
    }
}

enum AgyFoldedTranscriptRow: Equatable, Identifiable {
    case user(id: String, text: String, at: String?)
    case assistant(id: String, text: String, at: String?, model: String?)
    case workGroup(id: String, steps: [AgyFoldedWorkStep], isRunning: Bool, timing: PierWorkGroupTiming)

    var id: String {
        switch self {
        case .user(let id, _, _): return id
        case .assistant(let id, _, _, _): return id
        case .workGroup(let id, _, _, _): return id
        }
    }
}

enum AgyTranscriptFolder {
    static func fold(
        _ response: AgyTranscriptResponse,
        optimisticUserText: String? = nil,
        isAwaitingReply: Bool = false,
        awaitingSince: Date? = nil
    ) -> [AgyFoldedTranscriptRow] {
        var rows: [AgyFoldedTranscriptRow] = []
        var workBuffer: [AgyFoldedWorkStep] = []
        let isTranscriptRunning = (response.running == true)
        var lastPrecedingUserAt: String?

        func flushWork(isTrailing: Bool, followingAssistantAt: String? = nil) {
            guard !workBuffer.isEmpty else { return }
            let gid = "agy-wg-\(workBuffer[0].id)"
            let active = isTrailing && isTranscriptRunning
            let timing = PierWorkGroupTiming.computeForAgySteps(
                steps: workBuffer,
                precedingUserAt: lastPrecedingUserAt,
                followingAssistantAt: followingAssistantAt,
                isRunning: active
            )
            rows.append(.workGroup(id: gid, steps: workBuffer, isRunning: active, timing: timing))
            workBuffer.removeAll()
            lastPrecedingUserAt = nil
        }

        for entry in response.entries {
            switch entry.kind {
            case "user":
                flushWork(isTrailing: false)
                let cleaned = entry.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleaned.isEmpty {
                    rows.append(.user(id: entry.id, text: cleaned, at: entry.at))
                    lastPrecedingUserAt = entry.at
                }

            case "assistant":
                if let thinking = entry.thinking?.trimmingCharacters(in: .whitespacesAndNewlines), !thinking.isEmpty {
                    let firstLine = Self.firstSummaryLine(from: thinking) ?? "思考过程"
                    workBuffer.append(AgyFoldedWorkStep(
                        id: "\(entry.id)-think",
                        kind: .thinking,
                        title: firstLine,
                        detail: thinking,
                        at: entry.at
                    ))
                }

                let calls = entry.toolCalls ?? []
                let trimmedText = entry.text.trimmingCharacters(in: .whitespacesAndNewlines)

                if calls.isEmpty {
                    flushWork(isTrailing: false, followingAssistantAt: !trimmedText.isEmpty ? entry.at : nil)
                    if !trimmedText.isEmpty {
                        rows.append(.assistant(id: entry.id, text: trimmedText, at: entry.at, model: entry.model))
                        lastPrecedingUserAt = nil
                    }
                } else {
                    if !trimmedText.isEmpty {
                        flushWork(isTrailing: false, followingAssistantAt: entry.at)
                        rows.append(.assistant(id: entry.id, text: trimmedText, at: entry.at, model: entry.model))
                        lastPrecedingUserAt = nil
                    }
                    for (idx, tc) in calls.enumerated() {
                        let summary = tc.summary.trimmingCharacters(in: .whitespacesAndNewlines)
                        let title = summary.isEmpty ? tc.name : "\(tc.name) · \(summary)"
                        workBuffer.append(AgyFoldedWorkStep(
                            id: "\(entry.id)-tc-\(idx)",
                            kind: .tool(name: tc.name),
                            title: title,
                            detail: summary.isEmpty ? tc.name : "调用：\(tc.name)\n参数摘要：\(summary)",
                            at: entry.at
                        ))
                    }
                }

            case "tool_result":
                let out = entry.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !out.isEmpty else { continue }
                if let lastIdx = workBuffer.indices.reversed().first(where: {
                    if case .tool = workBuffer[$0].kind { return true }
                    return false
                }), !workBuffer[lastIdx].detail.contains("\n输出：\n") {
                    workBuffer[lastIdx].detail += "\n\n输出：\n\(out)"
                } else {
                    workBuffer.append(AgyFoldedWorkStep(
                        id: entry.id,
                        kind: .tool(name: "tool_output"),
                        title: "工具返回结果",
                        detail: out,
                        at: entry.at
                    ))
                }

            default:
                let sys = entry.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !sys.isEmpty else { continue }
                let title = entry.kind == "checkpoint" ? "上下文检查点" : (Self.firstSummaryLine(from: sys) ?? "系统消息")
                workBuffer.append(AgyFoldedWorkStep(
                    id: entry.id,
                    kind: .system,
                    title: title,
                    detail: sys,
                    at: entry.at
                ))
            }
        }

        flushWork(isTrailing: true)

        if let opt = optimisticUserText?.trimmingCharacters(in: .whitespacesAndNewlines), !opt.isEmpty {
            let alreadyPresent = rows.reversed().contains { row in
                if case .user(_, let txt, _) = row {
                    return txt == opt
                }
                return false
            }
            if !alreadyPresent {
                rows.append(.user(id: "optimistic-user", text: opt, at: nil))
            }
        }

        if isAwaitingReply || isTranscriptRunning {
            let endsWithUser: Bool = {
                guard let last = rows.last else { return isAwaitingReply }
                if case .user = last { return true }
                return false
            }()
            if endsWithUser {
                let start = awaitingSince ?? PierDateFormatter.parse(lastPrecedingUserAt) ?? Date()
                rows.append(.workGroup(
                    id: "agy-wg-working",
                    steps: [],
                    isRunning: true,
                    timing: PierWorkGroupTiming(startDate: start, staticDurationSeconds: nil)
                ))
            }
        }

        return rows
    }

    static func summaryForGroup(steps: [AgyFoldedWorkStep], isRunning: Bool) -> (symbol: String, title: String, countBadge: String?) {
        if steps.isEmpty && isRunning {
            return ("sparkles", "Working…", nil)
        }
        let lastTool = steps.last {
            if case .tool = $0.kind { return true }
            return false
        }
        let chosen = lastTool ?? steps.last
        let title = chosen?.title ?? (isRunning ? "Working…" : "已思考")
        let symbol = isRunning ? "circle.grid.2x2" : (steps.count > 1 ? "square.stack.3d.up" : (chosen?.symbolName ?? "sparkles"))
        let badge = steps.count > 1 ? "等 \(steps.count) 步" : nil
        let displayTitle = (isRunning && !title.hasSuffix("…")) ? "\(title)…" : title
        return (symbol, displayTitle, badge)
    }

    /// Converts a sub-agent's live transcript into an inline expandable timeline + concise live headline for `⏳ 等待 <subagent>…`.
    static func extractWaitingStepsAndHeadline(
        from response: AgyTranscriptResponse,
        subagentLabel: String
    ) -> (headline: String, steps: [AgyFoldedWorkStep]) {
        var steps: [AgyFoldedWorkStep] = []
        var latestActionSnippet: String?

        for entry in response.entries {
            switch entry.kind {
            case "user":
                let cleaned = entry.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !cleaned.isEmpty, let first = firstSummaryLine(from: cleaned) else { continue }
                steps.append(AgyFoldedWorkStep(
                    id: "\(entry.id)-brief",
                    kind: .system,
                    title: "任务指令 · \(first)",
                    detail: cleaned,
                    at: entry.at
                ))

            case "assistant":
                if let thinking = entry.thinking?.trimmingCharacters(in: .whitespacesAndNewlines), !thinking.isEmpty {
                    let firstLine = firstSummaryLine(from: thinking) ?? "思考过程"
                    steps.append(AgyFoldedWorkStep(
                        id: "\(entry.id)-think",
                        kind: .thinking,
                        title: firstLine,
                        detail: thinking,
                        at: entry.at
                    ))
                    latestActionSnippet = firstLine
                }

                let trimmedText = entry.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmedText.isEmpty, let firstLine = firstSummaryLine(from: trimmedText) {
                    steps.append(AgyFoldedWorkStep(
                        id: "\(entry.id)-report",
                        kind: .system,
                        title: "进展 · \(firstLine)",
                        detail: trimmedText,
                        at: entry.at
                    ))
                    latestActionSnippet = firstLine
                }

                for (idx, tc) in (entry.toolCalls ?? []).enumerated() {
                    let summary = tc.summary.trimmingCharacters(in: .whitespacesAndNewlines)
                    let title = summary.isEmpty ? tc.name : "\(tc.name) · \(summary)"
                    steps.append(AgyFoldedWorkStep(
                        id: "\(entry.id)-tc-\(idx)",
                        kind: .tool(name: tc.name),
                        title: title,
                        detail: summary.isEmpty ? tc.name : "调用：\(tc.name)\n参数摘要：\(summary)",
                        at: entry.at
                    ))
                    latestActionSnippet = summary.isEmpty ? tc.name : summary
                }

            case "tool_result":
                let out = entry.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !out.isEmpty else { continue }
                if let lastIdx = steps.indices.reversed().first(where: {
                    if case .tool = steps[$0].kind { return true }
                    return false
                }), !steps[lastIdx].detail.contains("\n输出：\n") {
                    steps[lastIdx].detail += "\n\n输出：\n\(out)"
                } else {
                    steps.append(AgyFoldedWorkStep(
                        id: entry.id,
                        kind: .tool(name: "tool_output"),
                        title: "工具返回结果",
                        detail: out,
                        at: entry.at
                    ))
                }

            default:
                break
            }
        }

        let baseWait = "等待 \(subagentLabel)"
        let headline: String
        if let snippet = latestActionSnippet?.trimmingCharacters(in: .whitespacesAndNewlines), !snippet.isEmpty {
            let clipped = snippet.count > 38 ? String(snippet.prefix(38)) + "…" : snippet
            headline = "\(baseWait) · \(clipped)"
        } else {
            headline = "\(baseWait)…"
        }
        return (headline, steps)
    }

    private static func firstSummaryLine(from raw: String) -> String? {
        for rawLine in raw.components(separatedBy: .newlines) {
            var line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            while line.hasPrefix("#") || line.hasPrefix("*") || line.hasPrefix("-") || line.hasPrefix(">") || line.hasPrefix(" ") {
                line.removeFirst()
            }
            line = line.replacingOccurrences(of: "**", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !line.isEmpty {
                return line.count > 72 ? String(line.prefix(72)) + "…" : line
            }
        }
        return nil
    }
}
