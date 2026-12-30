import Foundation
import Security
import CryptoKit

final class PierTLSDelegate: NSObject, URLSessionDelegate {
    private let trustSelfSignedProvider: () -> Bool
    private let originProvider: () -> String

    init(originProvider: @escaping () -> String, trustSelfSignedProvider: @escaping () -> Bool) {
        self.originProvider = originProvider
        self.trustSelfSignedProvider = trustSelfSignedProvider
    }

    func handleServerTrust(
        challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust else {
            completionHandler(.performDefaultHandling, nil)
            return
        }

        if let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate], let leaf = chain.first {
            let summaries = chain.map { (SecCertificateCopySubjectSummary($0) as String?) ?? "?" }
            let der = SecCertificateCopyData(leaf) as Data
            let digest = SHA256.hash(data: der)
            let fp = digest.prefix(12).map { String(format: "%02X", $0) }.joined(separator: ":")
            let origin = originProvider()
            DispatchQueue.main.async {
                NodeStore.shared.recordCertificate(
                    summary: summaries.joined(separator: " → "),
                    fingerprint: fp,
                    forOrigin: origin
                )
            }
        }

        if trustSelfSignedProvider() {
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else {
            completionHandler(.performDefaultHandling, nil)
        }
    }

    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        handleServerTrust(challenge: challenge, completionHandler: completionHandler)
    }
}
