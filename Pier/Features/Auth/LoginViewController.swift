import UIKit

final class LoginViewController: UIViewController, UITextFieldDelegate {
    private let backdrop = PierBackdropView()
    private let scrollView = UIScrollView()
    private let contentStack = UIStackView()

    private let nodeCard = GlassCardView(style: .standard, cornerRadius: 18)
    private let nodeNameLabel = UILabel()
    private let nodeURLLabel = UILabel()
    private let switchNodeButton = UIButton(type: .system)

    private let loginCard = GlassCardView(style: .elevated, cornerRadius: 22)
    private let passwordField = UITextField()
    private let loginButton = UIButton(type: .system)
    private let authLinkButton = UIButton(type: .system)
    private let statusLabel = UILabel()
    private let spinner = UIActivityIndicatorView(style: .medium)

    private var isSubmitting = false

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.title = ""
        navigationController?.setNavigationBarHidden(true, animated: false)
        setupUI()
        refreshNodeDisplay()
        checkServerStatus()

        let tap = UITapGestureRecognizer(target: self, action: #selector(dismissKeyboard))
        tap.cancelsTouchesInView = false
        view.addGestureRecognizer(tap)
    }

    private func setupUI() {
        view.addSubview(backdrop)
        backdrop.translatesAutoresizingMaskIntoConstraints = false

        scrollView.alwaysBounceVertical = true
        scrollView.keyboardDismissMode = .interactive
        view.addSubview(scrollView)
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        contentStack.axis = .vertical
        contentStack.spacing = 18
        scrollView.addSubview(contentStack)
        contentStack.translatesAutoresizingMaskIntoConstraints = false

        // Brand Header
        let brandStack = UIStackView()
        brandStack.axis = .vertical
        brandStack.alignment = .center
        brandStack.spacing = 8

        let iconBg = GlassCardView(style: .elevated, cornerRadius: 22)
        iconBg.translatesAutoresizingMaskIntoConstraints = false
        let iconImg = UIImageView(image: UIImage(systemName: "hexagon.fill"))
        iconImg.tintColor = PierTheme.accent
        iconImg.contentMode = .scaleAspectFit
        iconImg.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 30, weight: .medium)
        iconImg.translatesAutoresizingMaskIntoConstraints = false
        iconBg.addSubview(iconImg)

        let titleLabel = UILabel()
        titleLabel.text = "AI Pier"
        titleLabel.font = .systemFont(ofSize: 28, weight: .bold)
        titleLabel.textColor = PierTheme.textPrimary

        let subLabel = UILabel()
        subLabel.text = "多设备 Agent 指挥作战工作台"
        subLabel.font = .systemFont(ofSize: 14, weight: .regular)
        subLabel.textColor = PierTheme.textSecondary

        brandStack.addArrangedSubview(iconBg)
        brandStack.addArrangedSubview(titleLabel)
        brandStack.addArrangedSubview(subLabel)
        brandStack.setCustomSpacing(14, after: iconBg)

        // Node Selector Card
        nodeNameLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        nodeNameLabel.textColor = PierTheme.textPrimary

        nodeURLLabel.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        nodeURLLabel.textColor = PierTheme.textSecondary
        nodeURLLabel.lineBreakMode = .byTruncatingMiddle

        var swCfg = UIButton.Configuration.glass()
        swCfg.title = "切换节点"
        swCfg.baseForegroundColor = PierTheme.accent
        swCfg.cornerStyle = .capsule
        swCfg.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12)
        switchNodeButton.configuration = swCfg
        switchNodeButton.addTarget(self, action: #selector(didTapSwitchNode), for: .touchUpInside)

        let nodeInfoStack = UIStackView(arrangedSubviews: [nodeNameLabel, nodeURLLabel])
        nodeInfoStack.axis = .vertical
        nodeInfoStack.spacing = 3

        let nodeRow = UIStackView(arrangedSubviews: [nodeInfoStack, switchNodeButton])
        nodeRow.axis = .horizontal
        nodeRow.alignment = .center
        nodeRow.spacing = 12
        nodeRow.translatesAutoresizingMaskIntoConstraints = false
        nodeCard.addSubview(nodeRow)

        // Login Form Card
        let formTitle = UILabel()
        formTitle.text = "登录工作区"
        formTitle.font = .systemFont(ofSize: 18, weight: .semibold)
        formTitle.textColor = PierTheme.textPrimary

        let formHint = UILabel()
        formHint.text = "输入工作区密码，或直接粘贴终端 pier open 生成的授权链接。"
        formHint.font = .systemFont(ofSize: 13)
        formHint.textColor = PierTheme.textSecondary
        formHint.numberOfLines = 0

        passwordField.placeholder = "工作区密码"
        passwordField.isSecureTextEntry = true
        passwordField.returnKeyType = .go
        passwordField.clearButtonMode = .whileEditing
        passwordField.delegate = self
        passwordField.font = .systemFont(ofSize: 15)
        passwordField.textColor = PierTheme.textPrimary
        passwordField.backgroundColor = PierTheme.chipFill
        passwordField.layer.cornerRadius = 12
        passwordField.layer.cornerCurve = .continuous
        passwordField.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 14, height: 1))
        passwordField.leftViewMode = .always
        passwordField.translatesAutoresizingMaskIntoConstraints = false

        var loginCfg = UIButton.Configuration.prominentGlass()
        loginCfg.title = "登录"
        loginCfg.baseBackgroundColor = PierTheme.accent
        loginCfg.baseForegroundColor = .white
        loginCfg.cornerStyle = .capsule
        loginCfg.contentInsets = NSDirectionalEdgeInsets(top: 13, leading: 16, bottom: 13, trailing: 16)
        loginButton.configuration = loginCfg
        loginButton.addTarget(self, action: #selector(didTapLogin), for: .touchUpInside)

        var linkCfg = UIButton.Configuration.glass()
        linkCfg.title = "使用授权链接 / Token 登录"
        linkCfg.image = UIImage(systemName: "link")
        linkCfg.imagePadding = 6
        linkCfg.baseForegroundColor = PierTheme.accent
        linkCfg.cornerStyle = .capsule
        linkCfg.contentInsets = NSDirectionalEdgeInsets(top: 11, leading: 14, bottom: 11, trailing: 14)
        authLinkButton.configuration = linkCfg
        authLinkButton.addTarget(self, action: #selector(didTapAuthLink), for: .touchUpInside)

        statusLabel.font = .systemFont(ofSize: 12.5)
        statusLabel.textColor = PierTheme.textSecondary
        statusLabel.numberOfLines = 0
        statusLabel.textAlignment = .center

        spinner.hidesWhenStopped = true

        let statusRow = UIStackView(arrangedSubviews: [spinner, statusLabel])
        statusRow.axis = .horizontal
        statusRow.alignment = .center
        statusRow.spacing = 8

        let formStack = UIStackView(arrangedSubviews: [
            formTitle,
            formHint,
            passwordField,
            loginButton,
            authLinkButton,
            statusRow
        ])
        formStack.axis = .vertical
        formStack.spacing = 12
        formStack.setCustomSpacing(16, after: formHint)
        formStack.translatesAutoresizingMaskIntoConstraints = false
        loginCard.addSubview(formStack)

        let footerNote = UILabel()
        footerNote.text = "已开启本节点自签名本地 CA 自动信任，所有请求直连你手机的 VPN 网络。"
        footerNote.font = .systemFont(ofSize: 12)
        footerNote.textColor = PierTheme.textTertiary
        footerNote.textAlignment = .center
        footerNote.numberOfLines = 0

        contentStack.addArrangedSubview(brandStack)
        contentStack.addArrangedSubview(nodeCard)
        contentStack.addArrangedSubview(loginCard)
        contentStack.addArrangedSubview(footerNote)
        contentStack.setCustomSpacing(26, after: brandStack)

        NSLayoutConstraint.activate([
            backdrop.topAnchor.constraint(equalTo: view.topAnchor),
            backdrop.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            backdrop.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            scrollView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            contentStack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 42),
            contentStack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -32),
            contentStack.leadingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.leadingAnchor, constant: 20),
            contentStack.trailingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.trailingAnchor, constant: -20),

            iconBg.widthAnchor.constraint(equalToConstant: 72),
            iconBg.heightAnchor.constraint(equalToConstant: 72),
            iconImg.centerXAnchor.constraint(equalTo: iconBg.glassContentView.centerXAnchor),
            iconImg.centerYAnchor.constraint(equalTo: iconBg.glassContentView.centerYAnchor),

            nodeRow.topAnchor.constraint(equalTo: nodeCard.glassContentView.topAnchor, constant: 14),
            nodeRow.bottomAnchor.constraint(equalTo: nodeCard.glassContentView.bottomAnchor, constant: -14),
            nodeRow.leadingAnchor.constraint(equalTo: nodeCard.glassContentView.leadingAnchor, constant: 16),
            nodeRow.trailingAnchor.constraint(equalTo: nodeCard.glassContentView.trailingAnchor, constant: -14),

            passwordField.heightAnchor.constraint(equalToConstant: 46),

            formStack.topAnchor.constraint(equalTo: loginCard.glassContentView.topAnchor, constant: 20),
            formStack.bottomAnchor.constraint(equalTo: loginCard.glassContentView.bottomAnchor, constant: -20),
            formStack.leadingAnchor.constraint(equalTo: loginCard.glassContentView.leadingAnchor, constant: 18),
            formStack.trailingAnchor.constraint(equalTo: loginCard.glassContentView.trailingAnchor, constant: -18)
        ])
    }

    private func refreshNodeDisplay() {
        let node = NodeStore.shared.activeNode
        nodeNameLabel.text = node.name
        nodeURLLabel.text = node.normalizedOrigin
    }

    private func checkServerStatus() {
        setBusy(true, message: "正在检测节点连通性…")
        Task {
            do {
                let pwdEnabled = try await PierAPIClient.shared.checkPasswordStatus()
                await MainActor.run {
                    self.setBusy(false, message: pwdEnabled ? "节点在线，已开启密码登录。" : "节点在线，请使用授权链接登录。")
                    self.statusLabel.textColor = PierTheme.codexGreen
                }
            } catch {
                await MainActor.run {
                    self.setBusy(false, message: error.localizedDescription)
                    self.statusLabel.textColor = PierTheme.approvalAmber
                }
            }
        }
    }

    private func setBusy(_ busy: Bool, message: String? = nil) {
        isSubmitting = busy
        loginButton.isEnabled = !busy
        authLinkButton.isEnabled = !busy
        if busy { spinner.startAnimating() } else { spinner.stopAnimating() }
        if let msg = message {
            statusLabel.text = msg
            statusLabel.textColor = PierTheme.textSecondary
        }
    }

    @objc private func dismissKeyboard() {
        view.endEditing(true)
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        didTapLogin()
        return true
    }

    @objc private func didTapLogin() {
        guard !isSubmitting else { return }
        let pwd = (passwordField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !pwd.isEmpty else {
            statusLabel.text = "请输入工作区密码。"
            statusLabel.textColor = PierTheme.dangerRed
            return
        }
        view.endEditing(true)
        setBusy(true, message: "正在验证工作区密码…")
        Task {
            do {
                let token = try await PierAPIClient.shared.loginWithPassword(pwd)
                await MainActor.run {
                    self.passwordField.text = ""
                    self.setBusy(false, message: "登录成功。")
                    NodeStore.shared.setToken(token)
                }
            } catch {
                await MainActor.run {
                    self.setBusy(false, message: error.localizedDescription)
                    self.statusLabel.textColor = PierTheme.dangerRed
                }
            }
        }
    }

    @objc private func didTapAuthLink() {
        let alert = UIAlertController(
            title: "导入授权链接或 Token",
            message: "粘贴 pier open 生成的完整链接（含 #invite= 或 #token=），或直接粘贴 Bearer Token。",
            preferredStyle: .alert
        )
        alert.addTextField { tf in
            tf.placeholder = "https://pier.local:4477/#invite=..."
            tf.autocapitalizationType = .none
            tf.autocorrectionType = .no
            if let clip = UIPasteboard.general.string,
               clip.contains("invite=") || clip.contains("token=") || clip.hasPrefix("http") {
                tf.text = clip
            }
        }
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "确认导入", style: .default) { [weak self] _ in
            let raw = (alert.textFields?.first?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            self?.processAuthInput(raw)
        })
        present(alert, animated: true)
    }

    private func processAuthInput(_ raw: String) {
        guard !raw.isEmpty else { return }
        if let parsed = AuthLinkParser.parse(raw) {
            if let origin = parsed.origin {
                let node = NodeStore.shared.upsertNode(name: "", baseURL: origin, trustSelfSigned: true)
                NodeStore.shared.selectNode(id: node.id)
                refreshNodeDisplay()
            }
            if let token = parsed.token, !token.isEmpty {
                NodeStore.shared.setToken(token)
                return
            }
            if let invite = parsed.invite, !invite.isEmpty {
                setBusy(true, message: "正在兑换授权链接…")
                Task {
                    do {
                        let token = try await PierAPIClient.shared.redeemInvite(invite)
                        await MainActor.run {
                            self.setBusy(false, message: "兑换成功。")
                            NodeStore.shared.setToken(token)
                        }
                    } catch {
                        await MainActor.run {
                            self.setBusy(false, message: error.localizedDescription)
                            self.statusLabel.textColor = PierTheme.dangerRed
                        }
                    }
                }
                return
            }
            checkServerStatus()
        } else {
            // Treat as raw bearer token
            NodeStore.shared.setToken(raw)
        }
    }

    @objc private func didTapSwitchNode() {
        let sheet = UIAlertController(title: "选择或新增节点", message: nil, preferredStyle: .actionSheet)
        for node in NodeStore.shared.nodes {
            let mark = node.id == NodeStore.shared.activeNodeId ? " ✓" : ""
            sheet.addAction(UIAlertAction(title: "\(node.name)\(mark)  (\(node.normalizedOrigin))", style: .default) { [weak self] _ in
                NodeStore.shared.selectNode(id: node.id)
                self?.refreshNodeDisplay()
                self?.checkServerStatus()
            })
        }
        sheet.addAction(UIAlertAction(title: "新增服务器节点…", style: .default) { [weak self] _ in
            let editor = NodeEditorViewController(node: nil) { [weak self] saved in
                NodeStore.shared.selectNode(id: saved.id)
                self?.refreshNodeDisplay()
                self?.checkServerStatus()
            }
            self?.present(UINavigationController(rootViewController: editor), animated: true)
        })
        sheet.addAction(UIAlertAction(title: "取消", style: .cancel))
        present(sheet, animated: true)
    }
}
