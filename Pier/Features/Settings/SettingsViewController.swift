import UIKit

final class SettingsViewController: UIViewController {
    private let backdrop = PierBackdropView()
    private let tableView = UITableView(frame: .zero, style: .insetGrouped)
    private var daemonStatus: PierDaemonStatusResponse?

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "设置"
        navigationController?.navigationBar.prefersLargeTitles = true
        setupUI()
        loadDaemonStatus()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(reloadAll),
            name: .pierNodeDidChange,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(reloadAll),
            name: .pierAppearanceDidChange,
            object: nil
        )
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        tableView.reloadData()
    }

    private func setupUI() {
        view.addSubview(backdrop)
        backdrop.translatesAutoresizingMaskIntoConstraints = false

        tableView.backgroundColor = .clear
        tableView.contentInset = UIEdgeInsets(top: 0, left: 0, bottom: 28, right: 0)
        tableView.dataSource = self
        tableView.delegate = self
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "cell")
        tableView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(tableView)

        NSLayoutConstraint.activate([
            backdrop.topAnchor.constraint(equalTo: view.topAnchor),
            backdrop.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            backdrop.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            tableView.topAnchor.constraint(equalTo: view.topAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
    }

    @objc private func reloadAll() {
        tableView.reloadData()
        loadDaemonStatus()
    }

    private func loadDaemonStatus() {
        Task {
            let status = try? await PierAPIClient.shared.daemonStatus()
            await MainActor.run {
                self.daemonStatus = status
                self.tableView.reloadData()
            }
        }
    }

    private func openNodeEditor(node: PierServerNode?) {
        let editor = NodeEditorViewController(node: node) { [weak self] saved in
            if node == nil {
                NodeStore.shared.selectNode(id: saved.id)
            }
            self?.tableView.reloadData()
        }
        present(UINavigationController(rootViewController: editor), animated: true)
    }

    private func promptImportAuthLink() {
        let alert = UIAlertController(
            title: "导入授权链接",
            message: "粘贴 pier open 生成的链接（含 #invite= 或 #token=）。",
            preferredStyle: .alert
        )
        alert.addTextField { tf in
            tf.placeholder = "https://pier.local:4477/#invite=..."
            tf.autocapitalizationType = .none
            tf.autocorrectionType = .no
        }
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "导入", style: .default) { [weak self] _ in
            let raw = (alert.textFields?.first?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard let parsed = AuthLinkParser.parse(raw) else { return }
            Task {
                if let origin = parsed.origin {
                    let node = NodeStore.shared.upsertNode(name: "", baseURL: origin, trustSelfSigned: true)
                    NodeStore.shared.selectNode(id: node.id)
                }
                if let token = parsed.token, !token.isEmpty {
                    NodeStore.shared.setToken(token)
                } else if let invite = parsed.invite, !invite.isEmpty {
                    do {
                        let tok = try await PierAPIClient.shared.redeemInvite(invite)
                        NodeStore.shared.setToken(tok)
                    } catch {
                        await MainActor.run { self?.showMessage(error.localizedDescription) }
                    }
                }
            }
        })
        present(alert, animated: true)
    }

    private func showAppearancePicker() {
        let sheet = UIAlertController(title: "外观模式", message: nil, preferredStyle: .actionSheet)
        for mode in PierAppearanceMode.allCases {
            let mark = mode == NodeStore.shared.appearanceMode ? " ✓" : ""
            sheet.addAction(UIAlertAction(title: "\(mode.displayTitle)\(mark)", style: .default) { _ in
                NodeStore.shared.appearanceMode = mode
            })
        }
        sheet.addAction(UIAlertAction(title: "取消", style: .cancel))
        present(sheet, animated: true)
    }

    private func showMessage(_ text: String) {
        let a = UIAlertController(title: nil, message: text, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "好", style: .default))
        present(a, animated: true)
    }
}

extension SettingsViewController: UITableViewDataSource, UITableViewDelegate {
    func numberOfSections(in tableView: UITableView) -> Int { 4 }

    func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        switch section {
        case 0: return "服务器节点"
        case 1: return "当前节点 TLS 证书与状态"
        case 2: return "外观与偏好"
        case 3: return "账号与会话凭证"
        default: return nil
        }
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch section {
        case 0: return NodeStore.shared.nodes.count + 1
        case 1: return 3
        case 2: return 1
        case 3: return 2
        default: return 0
        }
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "cell", for: indexPath)
        cell.backgroundColor = PierTheme.cardElevatedFill
        cell.accessoryType = .none
        var cfg = cell.defaultContentConfiguration()

        switch indexPath.section {
        case 0:
            let nodes = NodeStore.shared.nodes
            if indexPath.row < nodes.count {
                let node = nodes[indexPath.row]
                let isActive = node.id == NodeStore.shared.activeNodeId
                cfg.text = node.name
                cfg.secondaryText = node.normalizedOrigin
                cfg.secondaryTextProperties.color = PierTheme.textSecondary
                cfg.secondaryTextProperties.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
                cell.accessoryType = isActive ? .checkmark : .detailButton
            } else {
                cfg.text = "新增服务器节点…"
                cfg.textProperties.color = PierTheme.accent
                cfg.image = UIImage(systemName: "plus.circle.fill")
                cfg.imageProperties.tintColor = PierTheme.accent
            }

        case 1:
            let node = NodeStore.shared.activeNode
            if indexPath.row == 0 {
                cfg.text = "自动信任本地 CA 证书"
                cfg.secondaryText = node.trustSelfSigned ? "已开启" : "已关闭"
                cfg.secondaryTextProperties.color = node.trustSelfSigned ? PierTheme.codexGreen : PierTheme.textSecondary
            } else if indexPath.row == 1 {
                cfg.text = "最近验证证书"
                if let summary = node.lastCertSummary {
                    let fp = node.lastCertFingerprint.map { "\nSHA-256: \($0)" } ?? ""
                    cfg.secondaryText = summary + fp
                } else {
                    cfg.secondaryText = "尚未记录（发起请求后自动记录）"
                }
                cfg.secondaryTextProperties.color = PierTheme.textSecondary
                cfg.secondaryTextProperties.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
            } else {
                cfg.text = "服务端状态"
                if let d = daemonStatus {
                    let host = d.deviceName.map { " · \($0)" } ?? ""
                    cfg.secondaryText = "在线 · v\(d.version ?? "?")\(host)"
                    cfg.secondaryTextProperties.color = PierTheme.codexGreen
                } else {
                    cfg.secondaryText = "点击重新检测"
                    cfg.secondaryTextProperties.color = PierTheme.textSecondary
                }
            }

        case 2:
            cfg.text = "外观主题"
            cfg.secondaryText = NodeStore.shared.appearanceMode.displayTitle
            cfg.secondaryTextProperties.color = PierTheme.textSecondary
            cell.accessoryType = .disclosureIndicator

        case 3:
            if indexPath.row == 0 {
                cfg.text = "导入 pier open 授权链接"
                cfg.textProperties.color = PierTheme.accent
                cfg.image = UIImage(systemName: "link")
                cfg.imageProperties.tintColor = PierTheme.accent
            } else {
                cfg.text = "退出当前节点登录"
                cfg.textProperties.color = PierTheme.dangerRed
                cfg.image = UIImage(systemName: "rectangle.portrait.and.arrow.right")
                cfg.imageProperties.tintColor = PierTheme.dangerRed
            }

        default:
            break
        }

        cell.contentConfiguration = cfg
        return cell
    }

    func tableView(_ tableView: UITableView, accessoryButtonTappedForRowWith indexPath: IndexPath) {
        guard indexPath.section == 0, indexPath.row < NodeStore.shared.nodes.count else { return }
        openNodeEditor(node: NodeStore.shared.nodes[indexPath.row])
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        switch indexPath.section {
        case 0:
            let nodes = NodeStore.shared.nodes
            if indexPath.row < nodes.count {
                let node = nodes[indexPath.row]
                if node.id == NodeStore.shared.activeNodeId {
                    openNodeEditor(node: node)
                } else {
                    NodeStore.shared.selectNode(id: node.id)
                }
            } else {
                openNodeEditor(node: nil)
            }
        case 1:
            if indexPath.row == 0 {
                let node = NodeStore.shared.activeNode
                _ = NodeStore.shared.upsertNode(
                    id: node.id,
                    name: node.name,
                    baseURL: node.baseURL,
                    trustSelfSigned: !node.trustSelfSigned
                )
                tableView.reloadData()
            } else if indexPath.row == 2 {
                loadDaemonStatus()
            }
        case 2:
            showAppearancePicker()
        case 3:
            if indexPath.row == 0 {
                promptImportAuthLink()
            } else {
                let confirm = UIAlertController(title: "退出当前节点？", message: "将清除该节点保存在钥匙串的登录凭证。", preferredStyle: .alert)
                confirm.addAction(UIAlertAction(title: "取消", style: .cancel))
                confirm.addAction(UIAlertAction(title: "退出", style: .destructive) { _ in
                    NodeStore.shared.setToken(nil)
                })
                present(confirm, animated: true)
            }
        default:
            break
        }
    }

    func tableView(_ tableView: UITableView, canEditRowAt indexPath: IndexPath) -> Bool {
        indexPath.section == 0 && indexPath.row < NodeStore.shared.nodes.count && NodeStore.shared.nodes.count > 1
    }

    func tableView(_ tableView: UITableView, commit editingStyle: UITableViewCell.EditingStyle, forRowAt indexPath: IndexPath) {
        if editingStyle == .delete, indexPath.section == 0, indexPath.row < NodeStore.shared.nodes.count {
            let node = NodeStore.shared.nodes[indexPath.row]
            NodeStore.shared.deleteNode(id: node.id)
            tableView.reloadData()
        }
    }
}
