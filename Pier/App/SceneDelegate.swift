import UIKit

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(
        _ scene: UIScene,
        willConnectTo session: UISceneSession,
        options connectionOptions: UIScene.ConnectionOptions
    ) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let win = UIWindow(windowScene: windowScene)
        win.tintColor = PierTheme.accent
        win.overrideUserInterfaceStyle = NodeStore.shared.appearanceMode.interfaceStyle
        self.window = win

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleAppearanceChange),
            name: .pierAppearanceDidChange,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleAuthOrNodeChange),
            name: .pierAuthDidChange,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleAuthOrNodeChange),
            name: .pierNodeDidChange,
            object: nil
        )

        updateRootController(animated: false)
        win.makeKeyAndVisible()

        if let url = connectionOptions.urlContexts.first?.url {
            handleIncomingURL(url)
        }
    }

    func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        if let url = URLContexts.first?.url {
            handleIncomingURL(url)
        }
    }

    @objc private func handleAppearanceChange() {
        window?.overrideUserInterfaceStyle = NodeStore.shared.appearanceMode.interfaceStyle
    }

    @objc private func handleAuthOrNodeChange() {
        PierAPIClient.shared.clearCache()
        updateRootController(animated: true)
    }

    private func updateRootController(animated: Bool) {
        guard let win = window else { return }
        let hasToken = (NodeStore.shared.activeToken?.isEmpty == false)
        let target: UIViewController
        if hasToken {
            if win.rootViewController is MainTabBarController { return }
            target = MainTabBarController()
        } else {
            if let nav = win.rootViewController as? UINavigationController,
               nav.viewControllers.first is LoginViewController {
                return
            }
            let loginVC = LoginViewController()
            target = UINavigationController(rootViewController: loginVC)
        }

        if animated {
            UIView.transition(with: win, duration: 0.25, options: .transitionCrossDissolve) {
                win.rootViewController = target
            }
        } else {
            win.rootViewController = target
        }
    }

    private func handleIncomingURL(_ url: URL) {
        guard let parsed = AuthLinkParser.parse(url.absoluteString) else { return }
        Task { @MainActor in
            if let origin = parsed.origin {
                let node = NodeStore.shared.upsertNode(name: "", baseURL: origin, trustSelfSigned: true)
                NodeStore.shared.selectNode(id: node.id)
            }
            if let token = parsed.token, !token.isEmpty {
                NodeStore.shared.setToken(token)
            } else if let invite = parsed.invite, !invite.isEmpty {
                do {
                    let token = try await PierAPIClient.shared.redeemInvite(invite)
                    NodeStore.shared.setToken(token)
                } catch {
                    showAlert(title: "授权链接兑换失败", message: error.localizedDescription)
                }
            }
        }
    }

    private func showAlert(title: String, message: String) {
        guard let top = window?.rootViewController else { return }
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "知道了", style: .default))
        top.present(alert, animated: true)
    }
}
