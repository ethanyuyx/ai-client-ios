import Foundation

enum PierSSEState: Equatable {
    case disconnected
    case connecting
    case connected
}

final class PierSSEClient: NSObject, URLSessionDataDelegate {
    var onPierEvent: ((PierSSEEvent) -> Void)?
    var onCatalogRevision: ((Int) -> Void)?
    var onReady: ((Bool) -> Void)?
    var onStateChange: ((PierSSEState) -> Void)?
    var onUnauthorized: (() -> Void)?

    private let sessionId: String?
    private var urlSession: URLSession?
    private var dataTask: URLSessionDataTask?
    private var isStopped = true
    private var retryCount = 0
    private var lastEventId: String?
    private var lineBuffer = Data()

    private var currentEventName: String?
    private var currentEventId: String?
    private var currentDataLines: [String] = []

    private var tlsDelegate: PierTLSDelegate!

    init(sessionId: String? = nil) {
        self.sessionId = sessionId
        super.init()
        self.tlsDelegate = PierTLSDelegate(
            originProvider: { NodeStore.shared.activeNode.normalizedOrigin },
            trustSelfSignedProvider: { NodeStore.shared.activeNode.trustSelfSigned }
        )
    }

    func start() {
        isStopped = false
        retryCount = 0
        connect()
    }

    func stop() {
        isStopped = true
        dataTask?.cancel()
        dataTask = nil
        urlSession?.invalidateAndCancel()
        urlSession = nil
        notifyState(.disconnected)
    }

    private func connect() {
        guard !isStopped else { return }
        let node = NodeStore.shared.activeNode
        guard let token = NodeStore.shared.activeToken, !token.isEmpty else {
            notifyState(.disconnected)
            return
        }

        var path = "/api/events"
        if let sid = sessionId, !sid.isEmpty {
            let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.!~*'()")
            let encoded = sid.addingPercentEncoding(withAllowedCharacters: allowed) ?? sid
            path += "?session=\(encoded)"
        }
        guard let url = URL(string: node.normalizedOrigin + path) else { return }

        dataTask?.cancel()
        urlSession?.invalidateAndCancel()
        lineBuffer.removeAll()
        resetEventState()

        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 300
        config.timeoutIntervalForResource = 0
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        let s = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        urlSession = s

        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue(node.normalizedOrigin, forHTTPHeaderField: "Origin")
        req.setValue(node.normalizedOrigin + "/", forHTTPHeaderField: "Referer")
        if let lastId = lastEventId, !lastId.isEmpty {
            req.setValue(lastId, forHTTPHeaderField: "Last-Event-ID")
        }

        notifyState(.connecting)
        let task = s.dataTask(with: req)
        dataTask = task
        task.resume()
    }

    private func scheduleReconnect() {
        guard !isStopped else { return }
        notifyState(.disconnected)
        retryCount += 1
        let delay = min(pow(1.8, Double(retryCount - 1)), 15.0)
        DispatchQueue.global().asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.connect()
        }
    }

    private func notifyState(_ state: PierSSEState) {
        DispatchQueue.main.async { [weak self] in
            self?.onStateChange?(state)
        }
    }

    private func resetEventState() {
        currentEventName = nil
        currentEventId = nil
        currentDataLines.removeAll()
    }

    private func processLine(_ rawLine: String) {
        let line = rawLine.hasSuffix("\r") ? String(rawLine.dropLast()) : rawLine
        if line.isEmpty {
            dispatchCurrentEvent()
            return
        }
        if line.hasPrefix(":") { return }

        let field: String
        let value: String
        if let colon = line.firstIndex(of: ":") {
            field = String(line[..<colon])
            let after = line.index(after: colon)
            if after < line.endIndex && line[after] == " " {
                value = String(line[line.index(after: after)...])
            } else {
                value = String(line[after...])
            }
        } else {
            field = line
            value = ""
        }

        switch field {
        case "event":
            currentEventName = value
        case "data":
            currentDataLines.append(value)
        case "id":
            if !value.contains("\0") {
                currentEventId = value
                lastEventId = value
            }
        default:
            break
        }
    }

    private func dispatchCurrentEvent() {
        defer { resetEventState() }
        let eventName = currentEventName ?? "message"
        let payload = currentDataLines.joined(separator: "\n")
        if payload.isEmpty && eventName != "ready" && eventName != "reset" && eventName != "heartbeat" {
            return
        }

        switch eventName {
        case "pier":
            if let data = payload.data(using: .utf8),
               let ev = try? JSONDecoder().decode(PierSSEEvent.self, from: data) {
                DispatchQueue.main.async { [weak self] in
                    self?.onPierEvent?(ev)
                }
            }
        case "catalog":
            if let data = payload.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let rev = obj["revision"] as? Int {
                DispatchQueue.main.async { [weak self] in
                    self?.onCatalogRevision?(rev)
                }
            }
        case "ready", "reset":
            let isReset = (eventName == "reset")
            DispatchQueue.main.async { [weak self] in
                self?.onReady?(isReset)
            }
        default:
            break
        }
    }

    // MARK: - URLSessionDelegate / URLSessionDataDelegate

    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        tlsDelegate.handleServerTrust(challenge: challenge, completionHandler: completionHandler)
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        guard let http = response as? HTTPURLResponse else {
            completionHandler(.cancel)
            return
        }
        if http.statusCode == 401 || http.statusCode == 403 {
            completionHandler(.cancel)
            isStopped = true
            notifyState(.disconnected)
            DispatchQueue.main.async { [weak self] in
                self?.onUnauthorized?()
            }
            return
        }
        if (200...299).contains(http.statusCode) {
            retryCount = 0
            notifyState(.connected)
            completionHandler(.allow)
        } else {
            completionHandler(.cancel)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lineBuffer.append(data)
        while let nl = lineBuffer.firstIndex(of: 0x0A) {
            let lineData = lineBuffer.subdata(in: lineBuffer.startIndex..<nl)
            lineBuffer.removeSubrange(lineBuffer.startIndex...nl)
            if let line = String(data: lineData, encoding: .utf8) {
                processLine(line)
            }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard !isStopped else { return }
        if let err = error as NSError?, err.code == NSURLErrorCancelled { return }
        scheduleReconnect()
    }
}
