import Foundation

enum PierAPIError: LocalizedError {
    case invalidURL
    case unauthorized(String)
    case http(status: Int, code: String, message: String)
    case network(Error)
    case decoding(Error)

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "服务器地址无效。"
        case .unauthorized(let msg):
            return msg.isEmpty ? "授权已失效，请重新登录。" : msg
        case .http(_, _, let msg):
            return msg
        case .network(let err):
            let ns = err as NSError
            if ns.code == NSURLErrorTimedOut {
                return "连接超时，请确认 VPN 已开启且节点在线。"
            }
            if ns.code == NSURLErrorCannotConnectToHost || ns.code == NSURLErrorCannotFindHost {
                return "无法连接到 Pier 节点，请检查 VPN 与地址。"
            }
            return err.localizedDescription
        case .decoding(let err):
            if let de = err as? DecodingError {
                return "数据解析失败：\(Self.describeDecodingError(de))"
            }
            return "数据解析失败：\(err.localizedDescription)"
        }
    }

    private static func describeDecodingError(_ err: DecodingError) -> String {
        func path(_ keys: [CodingKey]) -> String {
            keys.map { $0.intValue.map { "[\($0)]" } ?? $0.stringValue }.joined(separator: ".")
        }
        switch err {
        case .typeMismatch(let t, let ctx):
            return "字段 \(path(ctx.codingPath)) 类型不匹配（期望 \(t)）"
        case .keyNotFound(let k, let ctx):
            return "缺少字段 \(path(ctx.codingPath + [k]))"
        case .valueNotFound(let t, let ctx):
            return "字段 \(path(ctx.codingPath)) 为空（期望 \(t)）"
        case .dataCorrupted(let ctx):
            return "JSON 损坏：\(ctx.debugDescription)"
        @unknown default:
            return err.localizedDescription
        }
    }

    var isUnauthorized: Bool {
        if case .unauthorized = self { return true }
        return false
    }
}

final class PierAPIClient {
    static let shared = PierAPIClient()

    private let overrideNode: PierServerNode?
    private let overrideToken: String?
    private var tlsDelegate: PierTLSDelegate!
    private var session: URLSession!
    private var etagCache: [String: (etag: String, data: Data)] = [:]
    private let cacheLock = NSLock()

    init(node: PierServerNode? = nil, token: String? = nil) {
        self.overrideNode = node
        self.overrideToken = token
        self.tlsDelegate = PierTLSDelegate(
            originProvider: { [weak self] in self?.currentNode.normalizedOrigin ?? "" },
            trustSelfSignedProvider: { [weak self] in self?.currentNode.trustSelfSigned ?? true }
        )
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 120
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        self.session = URLSession(configuration: config, delegate: self.tlsDelegate, delegateQueue: nil)
    }

    var currentNode: PierServerNode {
        overrideNode ?? NodeStore.shared.activeNode
    }

    var currentToken: String? {
        overrideToken ?? NodeStore.shared.activeToken
    }

    func clearCache() {
        cacheLock.lock()
        etagCache.removeAll()
        cacheLock.unlock()
    }

    // MARK: - Core Request

    private func buildRequest(
        path: String,
        method: String = "GET",
        body: Data? = nil,
        contentType: String? = "application/json",
        extraHeaders: [String: String] = [:],
        skipAuth: Bool = false
    ) throws -> URLRequest {
        let origin = currentNode.normalizedOrigin
        guard let url = URL(string: origin + path) else {
            throw PierAPIError.invalidURL
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.setValue(origin, forHTTPHeaderField: "Origin")
        req.setValue(origin + "/", forHTTPHeaderField: "Referer")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let ct = contentType, body != nil {
            req.setValue(ct, forHTTPHeaderField: "Content-Type")
        }
        if !skipAuth, let token = currentToken, !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        for (k, v) in extraHeaders {
            req.setValue(v, forHTTPHeaderField: k)
        }
        req.httpBody = body
        return req
    }

    private func performRaw(
        path: String,
        method: String = "GET",
        body: Data? = nil,
        contentType: String? = "application/json",
        extraHeaders: [String: String] = [:],
        skipAuth: Bool = false,
        useETag: Bool = false,
        timeoutInterval: TimeInterval? = nil
    ) async throws -> Data {
        var headers = extraHeaders
        let cacheKey = "\(currentNode.id)|\(path)"
        if useETag && method == "GET" {
            cacheLock.lock()
            let cached = etagCache[cacheKey]
            cacheLock.unlock()
            if let cached = cached {
                headers["If-None-Match"] = cached.etag
            }
        }

        var req = try buildRequest(
            path: path,
            method: method,
            body: body,
            contentType: contentType,
            extraHeaders: headers,
            skipAuth: skipAuth
        )
        if let timeoutInterval = timeoutInterval {
            req.timeoutInterval = timeoutInterval
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: req)
        } catch {
            throw PierAPIError.network(error)
        }

        guard let http = response as? HTTPURLResponse else {
            throw PierAPIError.http(status: 0, code: "invalid_response", message: "响应格式异常。")
        }

        if http.statusCode == 304 && useETag {
            cacheLock.lock()
            let cached = etagCache[cacheKey]
            cacheLock.unlock()
            if let cached = cached {
                return cached.data
            }
        }

        if (200...299).contains(http.statusCode) {
            if useETag, let etag = http.value(forHTTPHeaderField: "ETag"), !etag.isEmpty {
                cacheLock.lock()
                etagCache[cacheKey] = (etag, data)
                cacheLock.unlock()
            }
            return data
        }

        let errPayload = try? JSONDecoder().decode(PierAPIErrorPayload.self, from: data)
        let code = errPayload?.error?.code ?? "http_\(http.statusCode)"
        let msg = errPayload?.error?.message ?? HTTPURLResponse.localizedString(forStatusCode: http.statusCode)

        if http.statusCode == 401 || http.statusCode == 403 {
            throw PierAPIError.unauthorized(msg)
        }
        throw PierAPIError.http(status: http.statusCode, code: code, message: msg)
    }

    private func request<T: Decodable>(
        _ type: T.Type,
        path: String,
        method: String = "GET",
        jsonBody: Any? = nil,
        skipAuth: Bool = false,
        useETag: Bool = false,
        timeoutInterval: TimeInterval? = nil
    ) async throws -> T {
        var bodyData: Data?
        if let jsonBody = jsonBody {
            bodyData = try JSONSerialization.data(withJSONObject: jsonBody, options: [])
        }
        let data = try await performRaw(
            path: path,
            method: method,
            body: bodyData,
            skipAuth: skipAuth,
            useETag: useETag,
            timeoutInterval: timeoutInterval
        )
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw PierAPIError.decoding(error)
        }
    }

    private func requestVoid(
        path: String,
        method: String = "POST",
        jsonBody: Any? = nil,
        skipAuth: Bool = false
    ) async throws {
        var bodyData: Data?
        if let jsonBody = jsonBody {
            bodyData = try JSONSerialization.data(withJSONObject: jsonBody, options: [])
        }
        _ = try await performRaw(path: path, method: method, body: bodyData, skipAuth: skipAuth)
    }

    // MARK: - Auth

    func checkPasswordStatus() async throws -> Bool {
        let res = try await request(PasswordStatusResponse.self, path: "/api/access/password/status", skipAuth: true)
        return res.enabled ?? false
    }

    func loginWithPassword(_ password: String) async throws -> String {
        let res = try await request(
            LoginTokenResponse.self,
            path: "/api/access/password/login",
            method: "POST",
            jsonBody: ["password": password],
            skipAuth: true
        )
        return res.token
    }

    func redeemInvite(_ invite: String) async throws -> String {
        let res = try await request(
            LoginTokenResponse.self,
            path: "/api/access/redeem",
            method: "POST",
            jsonBody: ["invite": invite],
            skipAuth: true
        )
        return res.token
    }

    func testConnection() async throws -> Bool {
        _ = try await performRaw(path: "/api/access/password/status", skipAuth: true)
        return true
    }

    // MARK: - Sessions Catalog

    func listSessions(includeHidden: Bool = false, useETag: Bool = true) async throws -> [PierSession] {
        let path = includeHidden ? "/api/sessions?includeHidden=true" : "/api/sessions"
        let res = try await request(SessionsListResponse.self, path: path, useETag: useETag)
        return res.sessions
    }

    func refreshCatalog(includeHidden: Bool = false) async throws {
        let path = includeHidden ? "/api/sessions/refresh?includeHidden=true" : "/api/sessions/refresh"
        try await requestVoid(path: path, method: "POST")
        clearCache()
    }

    func readReadCursors() async throws -> [String: String] {
        let res = try await request(ReadCursorsResponse.self, path: "/api/sessions/read-cursors")
        return res.cursors ?? [:]
    }

    func markSessionsRead(_ sessionIds: [String]) async throws {
        guard !sessionIds.isEmpty else { return }
        try await requestVoid(
            path: "/api/sessions/read-cursors",
            method: "POST",
            jsonBody: ["sessionIds": sessionIds]
        )
    }

    func patchSession(id: String, title: String? = nil, archived: Bool? = nil) async throws {
        var payload: [String: Any] = [:]
        if let title = title { payload["title"] = title }
        if let archived = archived { payload["archived"] = archived }
        guard !payload.isEmpty else { return }
        let enc = encodeSegment(id)
        try await requestVoid(path: "/api/sessions/\(enc)", method: "PATCH", jsonBody: payload)
    }

    // MARK: - Session Detail, Live & Messaging

    func readSession(id: String, turns: Int = 10) async throws -> PierSessionDetail {
        let enc = encodeSegment(id)
        let clamped = max(1, min(turns, 20))
        return try await request(
            PierSessionDetail.self,
            path: "/api/sessions/\(enc)?turns=\(clamped)&toolBodies=on-demand"
        )
    }

    func readHistory(sessionId: String, before: String, turns: Int = 10) async throws -> PierHistoryResponse {
        let enc = encodeSegment(sessionId)
        let beforeEnc = encodeQuery(before)
        let clamped = max(1, min(turns, 20))
        return try await request(
            PierHistoryResponse.self,
            path: "/api/sessions/\(enc)/history?before=\(beforeEnc)&turns=\(clamped)&toolBodies=on-demand"
        )
    }

    func readLive(sessionId: String) async throws -> PierLiveResponse {
        let enc = encodeSegment(sessionId)
        return try await request(PierLiveResponse.self, path: "/api/sessions/\(enc)/live")
    }

    func readToolBody(sessionId: String, ref: PierToolBodyRef) async throws -> PierToolBodyResponse {
        let enc = encodeSegment(sessionId)
        let q = "turnId=\(encodeQuery(ref.turnId))&itemId=\(encodeQuery(ref.itemId))&revision=\(encodeQuery(ref.revision))"
        return try await request(PierToolBodyResponse.self, path: "/api/sessions/\(enc)/tool-body?\(q)")
    }

    func fetchImage(sessionId: String, imageKey: String, full: Bool = false) async throws -> Data {
        let enc = encodeSegment(sessionId)
        let keyEnc = encodeSegment(imageKey)
        let size = full ? "full" : "thumb"
        return try await performRaw(path: "/api/sessions/\(enc)/images/\(keyEnc)?size=\(size)")
    }

    func sendMessage(
        sessionId: String,
        text: String,
        images: [PierImageAttachmentPayload] = [],
        mentions: [PierMentionPayload] = [],
        settings: [String: Any]? = nil,
        delivery: [String: Any]? = nil
    ) async throws {
        let enc = encodeSegment(sessionId)
        var payload: [String: Any] = [
            "text": text,
            "requestId": UUID().uuidString
        ]
        if !images.isEmpty {
            payload["images"] = images.map { ["mediaType": $0.mediaType, "data": $0.data] }
        }
        if !mentions.isEmpty {
            payload["mentions"] = mentions.map { m -> [String: Any] in
                var dict: [String: Any] = [
                    "sessionId": m.sessionId,
                    "title": m.title,
                    "mode": m.mode
                ]
                if let a = m.agent { dict["agent"] = a }
                if let d = m.deviceName { dict["deviceName"] = d }
                if let c = m.cwd { dict["cwd"] = c }
                return dict
            }
        }
        if let delivery = delivery, !delivery.isEmpty {
            payload["delivery"] = delivery
        } else if let settings = settings, !settings.isEmpty {
            payload["settings"] = settings
        }
        try await requestVoid(path: "/api/sessions/\(enc)/messages", method: "POST", jsonBody: payload)
    }

    func createSession(
        agent: String,
        cwd: String,
        text: String,
        title: String? = nil,
        settings: [String: Any]? = nil
    ) async throws -> PierCreateSessionResponse {
        var payload: [String: Any] = [
            "agent": agent,
            "cwd": cwd,
            "text": text,
            "requestId": UUID().uuidString
        ]
        if let title = title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
            payload["title"] = title
        }
        if let settings = settings, !settings.isEmpty {
            payload["settings"] = settings
        }
        return try await request(
            PierCreateSessionResponse.self,
            path: "/api/sessions",
            method: "POST",
            jsonBody: payload,
            timeoutInterval: 95
        )
    }

    func createRemoteSession(
        deviceId: String,
        agent: String,
        cwd: String,
        text: String,
        title: String? = nil,
        settings: [String: Any]? = nil
    ) async throws -> PierCreateSessionResponse {
        var args: [String: Any] = [
            "deviceId": deviceId,
            "agent": agent,
            "cwd": cwd,
            "text": text,
            "requestId": UUID().uuidString,
            "pierMcp": "read-write"
        ]
        if let title = title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
            args["title"] = title
        }
        if let settings = settings, !settings.isEmpty {
            args["settings"] = settings
        }
        return try await request(
            PierCreateSessionResponse.self,
            path: "/api/agent-tools",
            method: "POST",
            jsonBody: ["tool": "workspace_session_create", "args": args]
        )
    }

    func interrupt(sessionId: String, turnId: String) async throws {
        let enc = encodeSegment(sessionId)
        try await requestVoid(
            path: "/api/sessions/\(enc)/interrupt",
            method: "POST",
            jsonBody: ["turnId": turnId, "requestId": UUID().uuidString]
        )
    }

    func inspectApprovals(sessionId: String) async throws -> [PierApproval] {
        let enc = encodeSegment(sessionId)
        return try await request([PierApproval].self, path: "/api/sessions/\(enc)/approvals/inspect", method: "POST")
    }

    func decideApproval(sessionId: String, key: String, decision: String) async throws {
        let enc = encodeSegment(sessionId)
        try await requestVoid(
            path: "/api/sessions/\(enc)/approvals/decision",
            method: "POST",
            jsonBody: ["key": key, "decision": decision, "requestId": UUID().uuidString]
        )
    }

    func answerQuestion(
        sessionId: String,
        key: String,
        action: String,
        answers: [String: [String]]? = nil
    ) async throws {
        let enc = encodeSegment(sessionId)
        var payload: [String: Any] = [
            "key": key,
            "action": action,
            "requestId": UUID().uuidString
        ]
        if let answers = answers {
            payload["answers"] = answers
        }
        try await requestVoid(path: "/api/sessions/\(enc)/questions/answer", method: "POST", jsonBody: payload)
    }

    func permissionModes(sessionId: String) async throws -> PierPermissionModesResponse {
        let enc = encodeSegment(sessionId)
        return try await request(PierPermissionModesResponse.self, path: "/api/sessions/\(enc)/permission-modes")
    }

    func setPermissionMode(sessionId: String, mode: String) async throws {
        let enc = encodeSegment(sessionId)
        try await requestVoid(
            path: "/api/sessions/\(enc)/permission-mode",
            method: "POST",
            jsonBody: ["mode": mode]
        )
    }

    func replyModels(sessionId: String) async throws -> PierModelsResponse {
        let enc = encodeSegment(sessionId)
        return try await request(PierModelsResponse.self, path: "/api/sessions/\(enc)/models")
    }

    func createCatalog(deviceId: String? = nil) async throws -> PierCreateCatalogResponse {
        let q = deviceId.map { "?deviceId=\(encodeQuery($0))" } ?? ""
        return try await request(PierCreateCatalogResponse.self, path: "/api/create/catalog\(q)")
    }

    func providerModels(providerId: String, deviceId: String? = nil) async throws -> PierModelsResponse {
        let enc = encodeSegment(providerId)
        let q = deviceId.map { "?deviceId=\(encodeQuery($0))" } ?? ""
        return try await request(PierModelsResponse.self, path: "/api/providers/\(enc)/models\(q)")
    }

    func createModels(agent: String, cwd: String?, deviceId: String? = nil) async throws -> PierModelsResponse {
        let enc = encodeSegment(agent)
        var parts: [String] = []
        if let cwd = cwd, !cwd.isEmpty { parts.append("cwd=\(encodeQuery(cwd))") }
        if let dev = deviceId, !dev.isEmpty { parts.append("deviceId=\(encodeQuery(dev))") }
        let q = parts.isEmpty ? "" : "?" + parts.joined(separator: "&")
        return try await request(PierModelsResponse.self, path: "/api/sources/\(enc)/create-models\(q)")
    }

    func sourcePermissionModes(agent: String, deviceId: String? = nil) async throws -> PierPermissionModesResponse {
        let enc = encodeSegment(agent)
        let q = deviceId.map { "?deviceId=\(encodeQuery($0))" } ?? ""
        return try await request(PierPermissionModesResponse.self, path: "/api/sources/\(enc)/permission-modes\(q)")
    }

    // MARK: - Devices, Runtimes, Directories, Daemon

    func devices() async throws -> PierDevicesResponse {
        try await request(PierDevicesResponse.self, path: "/api/devices")
    }

    func runtimes(deviceId: String? = nil) async throws -> [PierRuntime] {
        let q = deviceId.map { "?deviceId=\(encodeQuery($0))" } ?? ""
        let wrapper = try await request(PierRuntimesWrapper.self, path: "/api/runtimes\(q)")
        return wrapper.runtimes
    }

    func directories(path: String? = nil) async throws -> PierDirectoriesResponse {
        let q = path.map { "?path=\(encodeQuery($0))" } ?? ""
        return try await request(PierDirectoriesResponse.self, path: "/api/directories\(q)")
    }

    func daemonStatus() async throws -> PierDaemonStatusResponse {
        try await request(PierDaemonStatusResponse.self, path: "/api/daemon/status")
    }

    // MARK: - Agy Panel Plugin API (Side Questions, Sub-agents, Artifacts & Synced UI State)

    func readSyncedUIState() async throws -> PierPluginStateEnvelope {
        try await request(PierPluginStateEnvelope.self, path: "/api/plugins/agy-panel/state")
    }

    func writeSyncedUIState(pinnedSessions: [String: Double], updatedAtMs: Int64) async throws {
        let body: [String: Any] = [
            "pinnedSessions": pinnedSessions,
            "updatedAtMs": updatedAtMs
        ]
        try await requestVoid(path: "/api/plugins/agy-panel/state", method: "PUT", jsonBody: body)
    }

    func agyPanelOverview(sessionId: String) async throws -> AgyPanelOverview {
        let q = encodeQuery(sessionId)
        return try await request(
            AgyPanelOverview.self,
            path: "/api/plugins/agy-panel/overview?sessionId=\(q)"
        )
    }

    func agyPanelTranscript(
        sessionId: String,
        targetId: String,
        targetKind: String? = nil,
        limit: Int = 200
    ) async throws -> AgyTranscriptResponse {
        var parts = [
            "sessionId=\(encodeQuery(sessionId))",
            "targetId=\(encodeQuery(targetId))",
            "limit=\(max(1, min(limit, 500)))"
        ]
        if let kind = targetKind, !kind.isEmpty {
            parts.append("targetKind=\(encodeQuery(kind))")
        }
        return try await request(
            AgyTranscriptResponse.self,
            path: "/api/plugins/agy-panel/transcript?\(parts.joined(separator: "&"))"
        )
    }

    func agyPanelArtifact(sessionId: String, relPath: String) async throws -> AgyArtifactContentResponse {
        let q = "sessionId=\(encodeQuery(sessionId))&relPath=\(encodeQuery(relPath))"
        return try await request(
            AgyArtifactContentResponse.self,
            path: "/api/plugins/agy-panel/artifact?\(q)"
        )
    }

    func agyPanelReadFile(sessionId: String, path: String, baseDir: String? = nil) async throws -> AgyArtifactContentResponse {
        var q = "sessionId=\(encodeQuery(sessionId))&path=\(encodeQuery(path))"
        if let baseDir = baseDir?.trimmingCharacters(in: .whitespacesAndNewlines), !baseDir.isEmpty {
            q += "&baseDir=\(encodeQuery(baseDir))"
        }
        return try await request(
            AgyArtifactContentResponse.self,
            path: "/api/plugins/agy-panel/file?\(q)"
        )
    }

    func sendAgySideQuestion(
        sessionId: String,
        targetId: String,
        text: String,
        model: String? = nil
    ) async throws -> AgySendSideQuestionResponse {
        var payload: [String: Any] = [
            "sessionId": sessionId,
            "targetId": targetId,
            "text": text
        ]
        if let model = model?.trimmingCharacters(in: .whitespacesAndNewlines), !model.isEmpty {
            payload["model"] = model
        }
        return try await request(
            AgySendSideQuestionResponse.self,
            path: "/api/plugins/agy-panel/side-question/send",
            method: "POST",
            jsonBody: payload,
            timeoutInterval: 40
        )
    }

    func createAgySideChat(
        sessionId: String,
        title: String? = nil,
        quotedText: String? = nil,
        text: String,
        model: String? = nil
    ) async throws -> AgyCreateSideChatResponse {
        var payload: [String: Any] = [
            "sessionId": sessionId,
            "text": text
        ]
        if let title = title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
            payload["title"] = title
        }
        if let quotedText = quotedText?.trimmingCharacters(in: .whitespacesAndNewlines), !quotedText.isEmpty {
            payload["quotedText"] = quotedText
        }
        if let model = model?.trimmingCharacters(in: .whitespacesAndNewlines), !model.isEmpty {
            payload["model"] = model
        }
        return try await request(
            AgyCreateSideChatResponse.self,
            path: "/api/plugins/agy-panel/side-question/create",
            method: "POST",
            jsonBody: payload,
            timeoutInterval: 40
        )
    }

    // MARK: - Helpers

    private static let uriComponentAllowed = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.!~*'()"
    )

    private func encodeSegment(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: Self.uriComponentAllowed) ?? s
    }

    private func encodeQuery(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: Self.uriComponentAllowed) ?? s
    }
}
