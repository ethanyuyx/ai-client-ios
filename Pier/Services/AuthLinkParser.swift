import Foundation

struct ParsedPierLink {
    let origin: String?
    let invite: String?
    let token: String?
    let sessionId: String?
}

enum AuthLinkParser {
    static func parse(_ raw: String) -> ParsedPierLink? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // Handle bare token or raw URL
        guard let url = URL(string: trimmed) else { return nil }
        let scheme = (url.scheme ?? "").lowercased()

        var origin: String?
        if scheme == "https" || scheme == "http" {
            if let host = url.host {
                let portPart = url.port.map { ":\($0)" } ?? ""
                origin = "\(scheme)://\(host)\(portPart)"
            }
        }

        var params: [String: String] = [:]
        if let comps = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            for item in comps.queryItems ?? [] {
                if let v = item.value, !v.isEmpty { params[item.name] = v }
            }
            if let frag = comps.fragment, !frag.isEmpty {
                var fragComps = URLComponents()
                fragComps.query = frag
                for item in fragComps.queryItems ?? [] {
                    if let v = item.value, !v.isEmpty { params[item.name] = v }
                }
            }
        }

        // Support pier://open?origin=https://...&invite=... or pier://open?url=...
        if scheme == "pier" {
            if let nested = params["url"] ?? params["origin"] ?? params["hub"] {
                if let nestedParsed = parse(nested) {
                    return ParsedPierLink(
                        origin: nestedParsed.origin ?? origin,
                        invite: params["invite"] ?? nestedParsed.invite,
                        token: params["token"] ?? nestedParsed.token,
                        sessionId: params["session"] ?? nestedParsed.sessionId
                    )
                }
                origin = nested
            }
        }

        let invite = params["invite"]
        let token = params["token"]
        let sessionId = params["session"]
        guard origin != nil || invite != nil || token != nil || sessionId != nil else { return nil }
        return ParsedPierLink(origin: origin, invite: invite, token: token, sessionId: sessionId)
    }
}
