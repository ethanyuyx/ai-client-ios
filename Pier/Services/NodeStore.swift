import Foundation

extension Notification.Name {
    static let pierNodeDidChange = Notification.Name("app.pier.nodeDidChange")
    static let pierAuthDidChange = Notification.Name("app.pier.authDidChange")
    static let pierAppearanceDidChange = Notification.Name("app.pier.appearanceDidChange")
    static let pierSessionsShouldRefresh = Notification.Name("app.pier.sessionsShouldRefresh")
    static let pierTypographyDidChange = Notification.Name("app.pier.typographyDidChange")
    static let pierChatWidthDidChange = Notification.Name("app.pier.chatWidthDidChange")
    static let pierQuoteSelectionRequested = Notification.Name("app.pier.quoteSelectionRequested")
    static let pierStartSideChatRequested = Notification.Name("app.pier.startSideChatRequested")
    static let pierOpenConversationLinkRequested = Notification.Name("app.pier.openConversationLinkRequested")
    static let pierOpenFileLinkRequested = Notification.Name("app.pier.openFileLinkRequested")
    static let pierPinnedSessionsDidChange = Notification.Name("app.pier.pinnedSessionsDidChange")
}

struct PierCreateSessionPrefs: Codable {
    var lastAgentId: String?
    var lastProviderByAgent: [String: String] = [:]
    var lastModelByChannel: [String: String] = [:]
    var lastEffortByChannel: [String: String] = [:]
    var lastEffortByModel: [String: String]? = [:]
    var lastCwd: String?
}

struct PierRememberedSessionSelection: Codable, Equatable {
    var provider: String?
    var model: String?
    var modelDisplayName: String?
    var effort: String?
    var effortDisplayName: String?
    var updatedAt: TimeInterval
}

final class NodeStore {
    static let shared = NodeStore()

    private let defaults = UserDefaults.standard
    private let nodesKey = "pier.nodes.v1"
    private let activeNodeKey = "pier.activeNodeId.v1"
    private let appearanceKey = "pier.appearanceMode.v1"

    private(set) var nodes: [PierServerNode] = []
    private(set) var activeNodeId: String = ""

    private init() {
        load()
    }

    private func load() {
        if let data = defaults.data(forKey: nodesKey),
           let decoded = try? JSONDecoder().decode([PierServerNode].self, from: data),
           !decoded.isEmpty {
            nodes = decoded
        } else {
            #if os(macOS)
            nodes = [
                PierServerNode(
                    id: "default-local-4477",
                    name: "本机 AI Pier",
                    baseURL: "http://127.0.0.1:4477",
                    trustSelfSigned: true,
                    lastCertSummary: nil,
                    lastCertFingerprint: nil
                )
            ]
            #else
            nodes = [
                PierServerNode(
                    id: "default-remote-4477",
                    name: "默认工作区",
                    baseURL: "https://pier.local:4477",
                    trustSelfSigned: true,
                    lastCertSummary: nil,
                    lastCertFingerprint: nil
                )
            ]
            #endif
            persist()
        }

        if let saved = defaults.string(forKey: activeNodeKey),
           nodes.contains(where: { $0.id == saved }) {
            activeNodeId = saved
        } else {
            activeNodeId = nodes[0].id
            defaults.set(activeNodeId, forKey: activeNodeKey)
        }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(nodes) {
            defaults.set(data, forKey: nodesKey)
        }
        defaults.set(activeNodeId, forKey: activeNodeKey)
    }

    var activeNode: PierServerNode {
        nodes.first(where: { $0.id == activeNodeId }) ?? nodes[0]
    }

    var activeToken: String? {
        KeychainStore.loadToken(forNodeId: activeNode.id)
    }

    func token(for nodeId: String) -> String? {
        KeychainStore.loadToken(forNodeId: nodeId)
    }

    func setToken(_ token: String?, forNodeId nodeId: String? = nil) {
        let id = nodeId ?? activeNode.id
        if let token = token, !token.isEmpty {
            KeychainStore.saveToken(token, forNodeId: id)
        } else {
            KeychainStore.deleteToken(forNodeId: id)
        }
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .pierAuthDidChange, object: nil)
        }
    }

    func selectNode(id: String) {
        guard nodes.contains(where: { $0.id == id }) else { return }
        activeNodeId = id
        persist()
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .pierNodeDidChange, object: nil)
        }
    }

    @discardableResult
    func upsertNode(id: String? = nil, name: String, baseURL: String, trustSelfSigned: Bool = true) -> PierServerNode {
        var normalized = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while normalized.hasSuffix("/") { normalized.removeLast() }

        if let id = id, let idx = nodes.firstIndex(where: { $0.id == id }) {
            nodes[idx].name = name
            nodes[idx].baseURL = normalized
            nodes[idx].trustSelfSigned = trustSelfSigned
            persist()
            NotificationCenter.default.post(name: .pierNodeDidChange, object: nil)
            return nodes[idx]
        }

        if let existingIdx = nodes.firstIndex(where: { $0.normalizedOrigin.caseInsensitiveCompare(normalized) == .orderedSame }) {
            if !name.isEmpty { nodes[existingIdx].name = name }
            nodes[existingIdx].trustSelfSigned = trustSelfSigned
            persist()
            return nodes[existingIdx]
        }

        let node = PierServerNode(
            id: UUID().uuidString,
            name: name.isEmpty ? (URL(string: normalized)?.host ?? "Pier 节点") : name,
            baseURL: normalized,
            trustSelfSigned: trustSelfSigned,
            lastCertSummary: nil,
            lastCertFingerprint: nil
        )
        nodes.append(node)
        persist()
        return node
    }

    func deleteNode(id: String) {
        guard nodes.count > 1 else { return }
        KeychainStore.deleteToken(forNodeId: id)
        nodes.removeAll(where: { $0.id == id })
        if activeNodeId == id {
            activeNodeId = nodes[0].id
        }
        persist()
        NotificationCenter.default.post(name: .pierNodeDidChange, object: nil)
    }

    func recordCertificate(summary: String, fingerprint: String, forOrigin origin: String) {
        var norm = origin
        while norm.hasSuffix("/") { norm.removeLast() }
        guard let idx = nodes.firstIndex(where: { $0.normalizedOrigin.caseInsensitiveCompare(norm) == .orderedSame }) else {
            return
        }
        if nodes[idx].lastCertSummary == summary && nodes[idx].lastCertFingerprint == fingerprint {
            return
        }
        nodes[idx].lastCertSummary = summary
        nodes[idx].lastCertFingerprint = fingerprint
        persist()
    }

    var appearanceMode: PierAppearanceMode {
        get {
            guard let raw = defaults.string(forKey: appearanceKey),
                  let mode = PierAppearanceMode(rawValue: raw) else {
                return .system
            }
            return mode
        }
        set {
            defaults.set(newValue.rawValue, forKey: appearanceKey)
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .pierAppearanceDidChange, object: nil)
            }
        }
    }

    // MARK: - Remember Last New-Session Harness / Channel / Model / Effort / Cwd

    private func createPrefsKey(forNodeId nodeId: String?) -> String {
        "pier.createSessionPrefs.v1.\(nodeId ?? activeNode.id)"
    }

    func createSessionPrefs(forNodeId nodeId: String? = nil) -> PierCreateSessionPrefs {
        let key = createPrefsKey(forNodeId: nodeId)
        guard let data = defaults.data(forKey: key),
              let decoded = try? JSONDecoder().decode(PierCreateSessionPrefs.self, from: data) else {
            return PierCreateSessionPrefs()
        }
        return decoded
    }

    func saveCreateSessionPrefs(_ prefs: PierCreateSessionPrefs, forNodeId nodeId: String? = nil) {
        let key = createPrefsKey(forNodeId: nodeId)
        if let data = try? JSONEncoder().encode(prefs) {
            defaults.set(data, forKey: key)
        }
    }

    func updateCreateSessionPrefs(forNodeId nodeId: String? = nil, _ mutate: (inout PierCreateSessionPrefs) -> Void) {
        var prefs = createSessionPrefs(forNodeId: nodeId)
        mutate(&prefs)
        saveCreateSessionPrefs(prefs, forNodeId: nodeId)
    }

    // MARK: - Sticky Per-Session Model & Effort Memory

    private let sessionSelectionLock = NSLock()

    private func sessionSelectionsKey(forNodeId nodeId: String?) -> String {
        "pier.sessionSelections.v1.\(nodeId ?? activeNode.id)"
    }

    func rememberedSessionSelection(forSessionId sessionId: String, nodeId: String? = nil) -> PierRememberedSessionSelection? {
        guard !sessionId.isEmpty else { return nil }
        sessionSelectionLock.lock()
        defer { sessionSelectionLock.unlock() }
        let key = sessionSelectionsKey(forNodeId: nodeId)
        guard let data = defaults.data(forKey: key),
              let dict = try? JSONDecoder().decode([String: PierRememberedSessionSelection].self, from: data) else {
            return nil
        }
        return dict[sessionId]
    }

    func rememberSessionSelection(
        sessionId: String,
        provider: String? = nil,
        model: String? = nil,
        modelDisplayName: String? = nil,
        effort: String? = nil,
        effortDisplayName: String? = nil,
        clearEffort: Bool = false,
        nodeId: String? = nil
    ) {
        guard !sessionId.isEmpty, !sessionId.hasPrefix("pending-") else { return }
        sessionSelectionLock.lock()
        defer { sessionSelectionLock.unlock() }
        let key = sessionSelectionsKey(forNodeId: nodeId)
        var dict: [String: PierRememberedSessionSelection] = {
            guard let data = defaults.data(forKey: key),
                  let decoded = try? JSONDecoder().decode([String: PierRememberedSessionSelection].self, from: data) else {
                return [:]
            }
            return decoded
        }()

        var entry = dict[sessionId] ?? PierRememberedSessionSelection(
            provider: nil,
            model: nil,
            modelDisplayName: nil,
            effort: nil,
            effortDisplayName: nil,
            updatedAt: Date().timeIntervalSince1970
        )
        if let provider, !provider.isEmpty { entry.provider = provider }
        if let model, !model.isEmpty {
            if entry.model != model {
                entry.modelDisplayName = nil
            }
            entry.model = model
        }
        if let modelDisplayName, !modelDisplayName.isEmpty {
            entry.modelDisplayName = modelDisplayName
        }
        if clearEffort {
            entry.effort = nil
            entry.effortDisplayName = nil
        } else {
            if let effort, !effort.isEmpty {
                if entry.effort != effort {
                    entry.effortDisplayName = PierModelEffort.displayLabel(for: effort)
                }
                entry.effort = effort
            }
            if let effortDisplayName, !effortDisplayName.isEmpty {
                entry.effortDisplayName = effortDisplayName
            }
        }
        entry.updatedAt = Date().timeIntervalSince1970
        dict[sessionId] = entry

        if dict.count > 400 {
            let sorted = dict.sorted { $0.value.updatedAt > $1.value.updatedAt }.prefix(320)
            dict = Dictionary(uniqueKeysWithValues: sorted.map { ($0.key, $0.value) })
        }
        if let encoded = try? JSONEncoder().encode(dict) {
            defaults.set(encoded, forKey: key)
        }
    }

    // MARK: - Pinned Sessions (Local Instant Cache + Pier Hub Cross-Device Sync)

    private let pinnedLock = NSLock()
    private var pinnedCacheByNode: [String: [String: Double]] = [:]

    private func pinnedSessionsKey(forNodeId nodeId: String?) -> String {
        "pier.pinnedSessions.v1.\(nodeId ?? activeNode.id)"
    }

    private func pinnedUpdatedAtKey(forNodeId nodeId: String?) -> String {
        "pier.pinnedSessionsUpdatedAtMs.v1.\(nodeId ?? activeNode.id)"
    }

    func pinnedSessionTimestamps(forNodeId nodeId: String? = nil) -> [String: Double] {
        let nid = nodeId ?? activeNode.id
        pinnedLock.lock()
        defer { pinnedLock.unlock() }
        if let cached = pinnedCacheByNode[nid] {
            return cached
        }
        let key = pinnedSessionsKey(forNodeId: nid)
        guard let data = defaults.data(forKey: key),
              let decoded = try? JSONDecoder().decode([String: Double].self, from: data) else {
            pinnedCacheByNode[nid] = [:]
            return [:]
        }
        pinnedCacheByNode[nid] = decoded
        return decoded
    }

    func isSessionPinned(_ sessionId: String, nodeId: String? = nil) -> Bool {
        guard !sessionId.isEmpty else { return false }
        return pinnedSessionTimestamps(forNodeId: nodeId)[sessionId] != nil
    }

    func pinnedAt(for sessionId: String, nodeId: String? = nil) -> Double? {
        guard !sessionId.isEmpty else { return nil }
        return pinnedSessionTimestamps(forNodeId: nodeId)[sessionId]
    }

    @discardableResult
    func toggleSessionPinned(_ sessionId: String, nodeId: String? = nil) -> Bool {
        let next = !isSessionPinned(sessionId, nodeId: nodeId)
        setSessionPinned(sessionId, pinned: next, nodeId: nodeId)
        return next
    }

    func setSessionPinned(_ sessionId: String, pinned: Bool, nodeId: String? = nil) {
        guard !sessionId.isEmpty, !sessionId.hasPrefix("pending-") else { return }
        let nid = nodeId ?? activeNode.id
        let nowSec = Date().timeIntervalSince1970
        let nowMs = Int64(nowSec * 1000)

        var snapshot: [String: Double] = [:]
        pinnedLock.lock()
        var current = pinnedCacheByNode[nid] ?? {
            if let data = defaults.data(forKey: pinnedSessionsKey(forNodeId: nid)),
               let decoded = try? JSONDecoder().decode([String: Double].self, from: data) {
                return decoded
            }
            return [:]
        }()
        if pinned {
            current[sessionId] = nowSec
        } else {
            current.removeValue(forKey: sessionId)
        }
        pinnedCacheByNode[nid] = current
        snapshot = current
        if let encoded = try? JSONEncoder().encode(current) {
            defaults.set(encoded, forKey: pinnedSessionsKey(forNodeId: nid))
        }
        defaults.set(nowMs, forKey: pinnedUpdatedAtKey(forNodeId: nid))
        pinnedLock.unlock()

        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .pierPinnedSessionsDidChange, object: nil)
        }

        guard nid == activeNode.id else { return }
        Task {
            try? await PierAPIClient.shared.writeSyncedUIState(pinnedSessions: snapshot, updatedAtMs: nowMs)
        }
    }

    func syncPinnedSessionsFromServer() {
        let nid = activeNode.id
        guard activeToken != nil else { return }
        Task {
            guard let env = try? await PierAPIClient.shared.readSyncedUIState() else { return }
            guard self.activeNode.id == nid else { return }

            self.pinnedLock.lock()
            let localMap = self.pinnedCacheByNode[nid] ?? {
                if let data = self.defaults.data(forKey: self.pinnedSessionsKey(forNodeId: nid)),
                   let decoded = try? JSONDecoder().decode([String: Double].self, from: data) {
                    return decoded
                }
                return [:]
            }()
            self.pinnedCacheByNode[nid] = localMap
            let localUpdatedMs = Int64(self.defaults.integer(forKey: self.pinnedUpdatedAtKey(forNodeId: nid)))

            if let remoteState = env.state, let remotePins = remoteState.pinnedSessions {
                let remoteUpdatedMs = remoteState.updatedAtMs ?? 0
                if remoteUpdatedMs >= localUpdatedMs || localUpdatedMs == 0 {
                    let changed = (remotePins != localMap)
                    if changed {
                        self.pinnedCacheByNode[nid] = remotePins
                        if let encoded = try? JSONEncoder().encode(remotePins) {
                            self.defaults.set(encoded, forKey: self.pinnedSessionsKey(forNodeId: nid))
                        }
                    }
                    if remoteUpdatedMs > 0 {
                        self.defaults.set(remoteUpdatedMs, forKey: self.pinnedUpdatedAtKey(forNodeId: nid))
                    }
                    self.pinnedLock.unlock()
                    if changed {
                        await MainActor.run {
                            NotificationCenter.default.post(name: .pierPinnedSessionsDidChange, object: nil)
                        }
                    }
                    return
                }
            }
            let pushSnapshot = localMap
            let pushMs = localUpdatedMs > 0 ? localUpdatedMs : Int64(Date().timeIntervalSince1970 * 1000)
            self.pinnedLock.unlock()

            // Server had no pinned state yet (or older than local offline edit) -> push local pins up
            if !pushSnapshot.isEmpty {
                try? await PierAPIClient.shared.writeSyncedUIState(pinnedSessions: pushSnapshot, updatedAtMs: pushMs)
            }
        }
    }
}
