import UIKit

final class NodeEditorViewController: UIViewController {
    private let existingNode: PierServerNode?
    private let onSaved: (PierServerNode) -> Void

    private let backdrop = PierBackdropView()
    private let nameField = UITextField()
    private let urlField = UITextField()
    private let trustSwitch = UISwitch()
    private let testButton = UIButton(type: .system)
    private let resultLabel = UILabel()

    init(node: PierServerNode?, onSaved: @escaping (PierServerNode) -> Void) {
        self.existingNode = node
        self.onSaved = onSaved
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = existingNode == nil ? "新增服务器节点" : "编辑服务器节点"
        navigationItem.leftBarButtonItem = UIBarButtonItem(title: "取消", style: .plain, target: self, action: #selector(didCancel))
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "保存", style: .done, target: self, action: #selector(didSave))
        setupUI()
    }

    private func setupUI() {
        view.addSubview(backdrop)
        backdrop.translatesAutoresizingMaskIntoConstraints = false

        let card = GlassCardView(style: .standard, cornerRadius: 20)
        card.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(card)

        styleField(nameField, placeholder: "节点名称（例如：主力开发机）")
        nameField.text = existingNode?.name ?? ""

        styleField(urlField, placeholder: "https://pier.local:4477")
        urlField.text = existingNode?.baseURL ?? "https://"
        urlField.autocapitalizationType = .none
        urlField.autocorrectionType = .no
        urlField.keyboardType = .URL

        trustSwitch.isOn = existingNode?.trustSelfSigned ?? true
        trustSwitch.onTintColor = PierTheme.accent

        let trustLabel = UILabel()
        trustLabel.text = "自动信任自签名 / 本地 CA 证书"
        trustLabel.font = .systemFont(ofSize: 14.5)
        trustLabel.textColor = PierTheme.textPrimary

        let trustRow = UIStackView(arrangedSubviews: [trustLabel, UIView(), trustSwitch])
        trustRow.axis = .horizontal
        trustRow.alignment = .center

        var cfg = UIButton.Configuration.glass()
        cfg.title = "测试节点连通性"
        cfg.baseForegroundColor = PierTheme.accent
        cfg.cornerStyle = .capsule
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 14, bottom: 10, trailing: 14)
        testButton.configuration = cfg
        testButton.addTarget(self, action: #selector(didTapTest), for: .touchUpInside)

        resultLabel.font = .systemFont(ofSize: 13)
        resultLabel.textColor = PierTheme.textSecondary
        resultLabel.numberOfLines = 0

        let stack = UIStackView(arrangedSubviews: [
            makeLabel("节点名称"), nameField,
            makeLabel("服务地址"), urlField,
            trustRow,
            testButton,
            resultLabel
        ])
        stack.axis = .vertical
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)

        NSLayoutConstraint.activate([
            backdrop.topAnchor.constraint(equalTo: view.topAnchor),
            backdrop.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            backdrop.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            card.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 18),
            card.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            card.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),

            stack.topAnchor.constraint(equalTo: card.glassContentView.topAnchor, constant: 18),
            stack.bottomAnchor.constraint(equalTo: card.glassContentView.bottomAnchor, constant: -18),
            stack.leadingAnchor.constraint(equalTo: card.glassContentView.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: card.glassContentView.trailingAnchor, constant: -16),

            nameField.heightAnchor.constraint(equalToConstant: 44),
            urlField.heightAnchor.constraint(equalToConstant: 44)
        ])
    }

    private func makeLabel(_ t: String) -> UILabel {
        let l = UILabel()
        l.text = t
        l.font = .systemFont(ofSize: 13, weight: .semibold)
        l.textColor = PierTheme.textSecondary
        return l
    }

    private func styleField(_ tf: UITextField, placeholder: String) {
        tf.placeholder = placeholder
        tf.font = .systemFont(ofSize: 14.5)
        tf.textColor = PierTheme.textPrimary
        tf.backgroundColor = PierTheme.chipFill
        tf.layer.cornerRadius = 11
        tf.layer.cornerCurve = .continuous
        tf.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 12, height: 1))
        tf.leftViewMode = .always
        tf.clearButtonMode = .whileEditing
        tf.translatesAutoresizingMaskIntoConstraints = false
    }

    @objc private func didCancel() { dismiss(animated: true) }

    @objc private func didTapTest() {
        let raw = (urlField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard let u = URL(string: raw), u.scheme == "https" || u.scheme == "http", u.host != nil else {
            resultLabel.text = "请输入完整的 http:// 或 https:// 地址。"
            resultLabel.textColor = PierTheme.dangerRed
            return
        }
        resultLabel.text = "正在测试连接…"
        resultLabel.textColor = PierTheme.textSecondary
        let probeNode = PierServerNode(
            id: "probe",
            name: "probe",
            baseURL: raw,
            trustSelfSigned: trustSwitch.isOn,
            lastCertSummary: nil,
            lastCertFingerprint: nil
        )
        let client = PierAPIClient(node: probeNode, token: nil)
        Task {
            do {
                _ = try await client.testConnection()
                await MainActor.run {
                    self.resultLabel.text = "连接成功，节点可达。"
                    self.resultLabel.textColor = PierTheme.codexGreen
                }
            } catch {
                await MainActor.run {
                    self.resultLabel.text = "连接失败：\(error.localizedDescription)"
                    self.resultLabel.textColor = PierTheme.dangerRed
                }
            }
        }
    }

    @objc private func didSave() {
        let raw = (urlField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard let u = URL(string: raw), u.scheme == "https" || u.scheme == "http", u.host != nil else {
            resultLabel.text = "请输入有效的服务地址。"
            resultLabel.textColor = PierTheme.dangerRed
            return
        }
        let name = (nameField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let saved = NodeStore.shared.upsertNode(
            id: existingNode?.id,
            name: name.isEmpty ? (u.host ?? "Pier 节点") : name,
            baseURL: raw,
            trustSelfSigned: trustSwitch.isOn
        )
        dismiss(animated: true) { [onSaved] in
            onSaved(saved)
        }
    }
}
