import UIKit

struct PendingSessionCreation {
    let agent: String
    let cwd: String
    let prompt: String
    let title: String?
    let provider: String?
    let model: String?
    let modelDisplayName: String?
    let effort: String?
    let effortDisplayName: String?
    let permissionMode: String?

    var settings: [String: Any] {
        var s: [String: Any] = [:]
        if let provider, !provider.isEmpty { s["provider"] = provider }
        if let model, !model.isEmpty { s["model"] = model }
        if let effort, !effort.isEmpty { s["effort"] = effort }
        if let permissionMode, !permissionMode.isEmpty { s["permissionMode"] = permissionMode }
        return s
    }

    var displayTitle: String {
        let t = (title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty { return t }
        let firstLine = prompt.split(whereSeparator: \.isNewline).first.map(String.init) ?? prompt
        return firstLine.count > 40 ? String(firstLine.prefix(40)) + "…" : firstLine
    }
}

final class NewSessionViewController: UIViewController {
    private let onSubmit: (PendingSessionCreation) -> Void

    private let backdrop = PierBackdropView()
    private let scrollView = UIScrollView()
    private let stack = UIStackView()

    private let harnessStack = UIStackView()
    private var harnessButtons: [(id: String, button: UIButton)] = []
    private let providerButton = UIButton(type: .system)
    private let modelButton = UIButton(type: .system)
    private let effortButton = UIButton(type: .system)
    private let cwdField = UITextField()
    private let dirChipsScroll = UIScrollView()
    private let dirChipsStack = UIStackView()
    private let titleField = UITextField()
    private let promptTextView = UITextView()
    private let promptPlaceholder = UILabel()
    private let statusLabel = UILabel()

    private var catalog: PierCreateCatalogResponse?
    private var runtimes: [PierRuntime] = []
    private var suggestedDirs: [PierDirectoryEntry] = []

    private var selectedAgentId: String
    private var selectedChannel: PierCreateChannel?
    private var availableModels: [PierModelOption] = []
    private var selectedModel: PierModelOption?
    private var selectedEffort: String?
    private var userTouchedModel = false
    private var userTouchedEffort = false
    /// Automatically resolved to full-access / bypassPermissions (no manual picker cluttering the form).
    private var autoBypassPermissionId: String?

    init(onSubmit: @escaping (PendingSessionCreation) -> Void) {
        self.onSubmit = onSubmit
        let saved = NodeStore.shared.createSessionPrefs()
        self.selectedAgentId = saved.lastAgentId ?? "codex"
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "新建会话"
        navigationItem.leftBarButtonItem = UIBarButtonItem(title: "取消", style: .plain, target: self, action: #selector(didTapCancel))
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "创建", style: .done, target: self, action: #selector(didTapCreate))
        setupUI()
        let saved = NodeStore.shared.createSessionPrefs()
        if let savedCwd = saved.lastCwd, !savedCwd.isEmpty {
            cwdField.text = savedCwd
        }
        loadCatalogAndDirectories()
    }

    private func setupUI() {
        view.addSubview(backdrop)
        backdrop.translatesAutoresizingMaskIntoConstraints = false

        scrollView.keyboardDismissMode = .interactive
        view.addSubview(scrollView)
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        stack.axis = .vertical
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(stack)

        let card = UIView()
        card.backgroundColor = PierTheme.cardElevatedFill
        card.layer.cornerRadius = 22
        card.layer.cornerCurve = .continuous
        card.layer.borderWidth = 0.5
        card.layer.borderColor = PierTheme.hairlineSeparator.cgColor
        let inner = UIStackView()
        inner.axis = .vertical
        inner.spacing = 11
        inner.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(inner)

        let agentLabel = makeFieldLabel("Agent Harness（默认完全放行权限）")
        harnessStack.axis = .horizontal
        harnessStack.distribution = .fillEqually
        harnessStack.spacing = 8
        rebuildHarnessButtons(runtimes: [
            PierRuntime(id: "codex", label: "Codex", canCreate: true, canFork: true, canListModels: true, supportsPierMcp: true, boundCwd: nil, supportedWireApis: nil),
            PierRuntime(id: "claude", label: "Claude", canCreate: true, canFork: true, canListModels: true, supportsPierMcp: true, boundCwd: nil, supportedWireApis: nil)
        ])

        styleGlassPickerButton(providerButton, title: "通道：加载中…", icon: PierBrandLogo.image(forAgent: selectedAgentId, size: 16))
        styleGlassPickerButton(modelButton, title: "模型：加载中…", icon: PierBrandLogo.image(forAgent: selectedAgentId, size: 16))
        styleGlassPickerButton(effortButton, title: "推理：默认", icon: UIImage(systemName: "slider.horizontal.3"))

        let modelRow = UIStackView(arrangedSubviews: [modelButton, effortButton])
        modelRow.axis = .horizontal
        modelRow.distribution = .fillEqually
        modelRow.spacing = 8

        let cwdLabel = makeFieldLabel("工作目录（cwd）")
        configureField(cwdField, placeholder: "/Users/...")
        cwdField.autocapitalizationType = .none
        cwdField.autocorrectionType = .no

        dirChipsScroll.showsHorizontalScrollIndicator = false
        dirChipsScroll.translatesAutoresizingMaskIntoConstraints = false
        dirChipsStack.axis = .horizontal
        dirChipsStack.spacing = 6
        dirChipsStack.translatesAutoresizingMaskIntoConstraints = false
        dirChipsScroll.addSubview(dirChipsStack)

        let titleLabel = makeFieldLabel("会话标题（可选）")
        configureField(titleField, placeholder: "留空则自动生成")

        let promptLabel = makeFieldLabel("首条指令")
        promptTextView.font = .systemFont(ofSize: 15)
        promptTextView.textColor = PierTheme.textPrimary
        promptTextView.backgroundColor = PierTheme.chipFill
        promptTextView.layer.cornerRadius = 14
        promptTextView.layer.cornerCurve = .continuous
        promptTextView.textContainerInset = UIEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
        promptTextView.delegate = self
        promptTextView.translatesAutoresizingMaskIntoConstraints = false

        promptPlaceholder.text = "输入首条任务指令…"
        promptPlaceholder.font = .systemFont(ofSize: 15)
        promptPlaceholder.textColor = PierTheme.textTertiary
        promptPlaceholder.translatesAutoresizingMaskIntoConstraints = false
        promptTextView.addSubview(promptPlaceholder)

        statusLabel.font = .systemFont(ofSize: 12.5)
        statusLabel.textColor = PierTheme.textSecondary
        statusLabel.numberOfLines = 0

        [
            agentLabel, harnessStack,
            makeFieldLabel("通道与模型"),
            providerButton, modelRow,
            cwdLabel, cwdField, dirChipsScroll,
            titleLabel, titleField,
            promptLabel, promptTextView,
            statusLabel
        ].forEach { inner.addArrangedSubview($0) }

        stack.addArrangedSubview(card)

        NSLayoutConstraint.activate([
            backdrop.topAnchor.constraint(equalTo: view.topAnchor),
            backdrop.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            backdrop.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            scrollView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            stack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 14),
            stack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -24),
            stack.leadingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.trailingAnchor, constant: -16),

            inner.topAnchor.constraint(equalTo: card.topAnchor, constant: 18),
            inner.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -18),
            inner.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 16),
            inner.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -16),

            cwdField.heightAnchor.constraint(equalToConstant: 42),
            titleField.heightAnchor.constraint(equalToConstant: 42),
            dirChipsScroll.heightAnchor.constraint(equalToConstant: 34),
            dirChipsStack.topAnchor.constraint(equalTo: dirChipsScroll.contentLayoutGuide.topAnchor),
            dirChipsStack.bottomAnchor.constraint(equalTo: dirChipsScroll.contentLayoutGuide.bottomAnchor),
            dirChipsStack.leadingAnchor.constraint(equalTo: dirChipsScroll.contentLayoutGuide.leadingAnchor),
            dirChipsStack.trailingAnchor.constraint(equalTo: dirChipsScroll.contentLayoutGuide.trailingAnchor),
            dirChipsStack.heightAnchor.constraint(equalTo: dirChipsScroll.frameLayoutGuide.heightAnchor),

            promptTextView.heightAnchor.constraint(equalToConstant: 120),
            promptPlaceholder.topAnchor.constraint(equalTo: promptTextView.topAnchor, constant: 10),
            promptPlaceholder.leadingAnchor.constraint(equalTo: promptTextView.leadingAnchor, constant: 15)
        ])
    }

    private func makeFieldLabel(_ text: String) -> UILabel {
        let l = UILabel()
        l.text = text
        l.font = .systemFont(ofSize: 12.5, weight: .semibold)
        l.textColor = PierTheme.textSecondary
        return l
    }

    private func styleGlassPickerButton(_ btn: UIButton, title: String, icon: UIImage? = nil) {
        var cfg = UIButton.Configuration.glass()
        cfg.title = title
        cfg.image = icon
        cfg.imagePadding = 7
        cfg.baseForegroundColor = PierTheme.textPrimary
        cfg.cornerStyle = .medium
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12)
        cfg.titleLineBreakMode = .byTruncatingTail
        cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { inc in
            var out = inc
            out.font = .systemFont(ofSize: 13, weight: .medium)
            return out
        }
        btn.configuration = cfg
        btn.contentHorizontalAlignment = .leading
    }

    private func setButtonTitle(_ btn: UIButton, _ title: String, icon: UIImage? = nil) {
        var cfg = btn.configuration
        cfg?.title = title
        if let icon = icon {
            cfg?.image = icon
        }
        btn.configuration = cfg
    }

    private func rebuildHarnessButtons(runtimes list: [PierRuntime]) {
        harnessStack.arrangedSubviews.forEach {
            harnessStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        harnessButtons.removeAll()
        for r in list {
            let btn = UIButton(type: .system)
            let shortName: String
            switch r.id.lowercased() {
            case "claude": shortName = "Claude"
            case "codex": shortName = "Codex"
            case "agy-app": shortName = "Agy"
            default: shortName = r.displayName
            }
            var cfg = UIButton.Configuration.filled()
            cfg.title = shortName
            cfg.image = PierBrandLogo.image(forAgent: r.id, size: 16)
            cfg.imagePadding = 6
            cfg.cornerStyle = .capsule
            cfg.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 10, bottom: 8, trailing: 10)
            cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { inc in
                var out = inc
                out.font = .systemFont(ofSize: 13, weight: .semibold)
                return out
            }
            btn.configuration = cfg
            let rid = r.id
            btn.addAction(UIAction { [weak self] _ in
                guard let self = self, self.selectedAgentId != rid else { return }
                self.selectedAgentId = rid
                NodeStore.shared.updateCreateSessionPrefs { $0.lastAgentId = rid }
                self.updateHarnessSelectionAppearance()
                self.selectChannelForCurrentAgent()
            }, for: .touchUpInside)
            harnessStack.addArrangedSubview(btn)
            harnessButtons.append((rid, btn))
        }
        updateHarnessSelectionAppearance()
    }

    private func updateHarnessSelectionAppearance() {
        for item in harnessButtons {
            let selected = (item.id == selectedAgentId)
            var cfg = item.button.configuration
            cfg?.baseBackgroundColor = selected ? PierTheme.accentSoft : PierTheme.chipFill
            cfg?.baseForegroundColor = selected ? PierTheme.textPrimary : PierTheme.textSecondary
            item.button.configuration = cfg
            item.button.layer.cornerRadius = 17
            item.button.layer.borderWidth = selected ? 1.0 : 0
            item.button.layer.borderColor = selected ? PierTheme.accent.withAlphaComponent(0.6).cgColor : UIColor.clear.cgColor
        }
    }

    private func configureField(_ tf: UITextField, placeholder: String) {
        tf.placeholder = placeholder
        tf.font = .systemFont(ofSize: 14.5)
        tf.textColor = PierTheme.textPrimary
        tf.backgroundColor = PierTheme.chipFill
        tf.layer.cornerRadius = 12
        tf.layer.cornerCurve = .continuous
        tf.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 12, height: 1))
        tf.leftViewMode = .always
        tf.clearButtonMode = .whileEditing
        tf.translatesAutoresizingMaskIntoConstraints = false
    }

    private static func channelPrefKey(agent: String, providerId: String?) -> String {
        "\(agent)::\(providerId ?? "native")"
    }

    private static func modelEffortPrefKey(channelKey: String, modelId: String) -> String {
        "\(channelKey)::\(modelId)"
    }

    private func persistCurrentSelection(includeCwd: Bool = false) {
        let agent = selectedAgentId
        let providerId = selectedChannel?.providerId
        let modelId = selectedModel?.id
        let effortId = selectedEffort
        let cwd = (cwdField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let chKey = Self.channelPrefKey(agent: agent, providerId: providerId)

        NodeStore.shared.updateCreateSessionPrefs { prefs in
            prefs.lastAgentId = agent
            if let pid = providerId, !pid.isEmpty {
                prefs.lastProviderByAgent[agent] = pid
            }
            if let mid = modelId, !mid.isEmpty {
                prefs.lastModelByChannel[chKey] = mid
                if let eff = effortId, !eff.isEmpty {
                    var byModel = prefs.lastEffortByModel ?? [:]
                    byModel[Self.modelEffortPrefKey(channelKey: chKey, modelId: mid)] = eff
                    prefs.lastEffortByModel = byModel
                }
            }
            if let eff = effortId, !eff.isEmpty {
                prefs.lastEffortByChannel[chKey] = eff
            }
            if includeCwd && !cwd.isEmpty {
                prefs.lastCwd = cwd
            }
        }
    }

    // MARK: - Catalog & Options Loading

    private func loadCatalogAndDirectories() {
        Task {
            async let catTask = try? PierAPIClient.shared.createCatalog()
            async let dirsTask = try? PierAPIClient.shared.directories()
            let loadedCat = await catTask
            let loadedDirs = await dirsTask

            await MainActor.run {
                let prefs = NodeStore.shared.createSessionPrefs()
                self.catalog = loadedCat
                let creatable = (loadedCat?.runtimes ?? []).filter { $0.canCreate != false }
                if !creatable.isEmpty {
                    self.runtimes = Array(creatable.prefix(4))
                    if let savedAgent = prefs.lastAgentId,
                       self.runtimes.contains(where: { $0.id == savedAgent }) {
                        self.selectedAgentId = savedAgent
                    } else if !self.runtimes.contains(where: { $0.id == self.selectedAgentId }) {
                        self.selectedAgentId = self.runtimes[0].id
                    }
                    self.rebuildHarnessButtons(runtimes: self.runtimes)
                }

                let list = (loadedDirs?.suggested?.isEmpty == false ? loadedDirs?.suggested : loadedDirs?.entries) ?? []
                self.suggestedDirs = list
                if self.cwdField.text?.isEmpty != false {
                    if let savedCwd = prefs.lastCwd, !savedCwd.isEmpty {
                        self.cwdField.text = savedCwd
                    } else {
                        self.cwdField.text = loadedDirs?.current ?? loadedDirs?.home ?? list.first?.path ?? ""
                    }
                }
                self.rebuildDirChips()
                self.selectChannelForCurrentAgent()
            }
        }
    }

    private func channelsForCurrentAgent() -> [PierCreateChannel] {
        (catalog?.channels ?? []).filter { $0.agent == selectedAgentId && $0.canCreate != false }
    }

    private func selectChannelForCurrentAgent() {
        let channels = channelsForCurrentAgent()
        let prefs = NodeStore.shared.createSessionPrefs()
        if let savedProvider = prefs.lastProviderByAgent[selectedAgentId],
           let matched = channels.first(where: { $0.providerId == savedProvider }) {
            selectedChannel = matched
        } else {
            selectedChannel = channels.first(where: { $0.isDefaultGateway == true }) ?? channels.first
        }
        userTouchedModel = false
        userTouchedEffort = false
        selectedModel = nil
        selectedEffort = nil
        autoBypassPermissionId = nil
        updatePickerTitles()
        loadModelsAndAutoBypassForCurrentSelection()
    }

    private func loadModelsAndAutoBypassForCurrentSelection() {
        let agent = selectedAgentId
        let channel = selectedChannel
        let channelProviderId = channel?.providerId
        let cwd = (cwdField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        if !userTouchedModel {
            setButtonTitle(modelButton, "模型：加载中…")
        }
        if !userTouchedEffort {
            setButtonTitle(effortButton, "推理：默认")
        }

        Task {
            async let modelsTask: PierModelsResponse? = {
                if let ch = channel, ch.isProxy {
                    return try? await PierAPIClient.shared.providerModels(providerId: ch.providerId)
                } else {
                    return try? await PierAPIClient.shared.createModels(agent: agent, cwd: cwd.isEmpty ? nil : cwd)
                }
            }()
            async let permsTask = try? PierAPIClient.shared.sourcePermissionModes(agent: agent)

            let modelsRes = await modelsTask
            let permsRes = await permsTask

            await MainActor.run {
                guard self.selectedAgentId == agent,
                      self.selectedChannel?.providerId == channelProviderId else { return }
                let list = modelsRes?.models ?? []
                self.availableModels = list

                let prefs = NodeStore.shared.createSessionPrefs()
                let chKey = Self.channelPrefKey(agent: agent, providerId: channelProviderId)
                let savedModelId = prefs.lastModelByChannel[chKey]
                let savedChannelEffort = prefs.lastEffortByChannel[chKey]

                if !self.userTouchedModel || !list.contains(where: { $0.id == self.selectedModel?.id }) {
                    if let savedModelId, let matched = list.first(where: { $0.id == savedModelId }) {
                        self.selectedModel = matched
                    } else {
                        let preferredId = modelsRes?.current?.model ?? channel?.defaultModel
                        self.selectedModel = list.first(where: { $0.id == preferredId })
                            ?? list.first(where: { $0.isDefault == true })
                            ?? list.first
                    }
                } else if let curId = self.selectedModel?.id,
                          let refreshed = list.first(where: { $0.id == curId }) {
                    self.selectedModel = refreshed
                }

                if let activeModel = self.selectedModel {
                    if self.userTouchedEffort {
                        self.selectedEffort = activeModel.resolveEffort(preferred: self.selectedEffort)
                    } else {
                        let modelKey = Self.modelEffortPrefKey(channelKey: chKey, modelId: activeModel.id)
                        let savedModelEffort = prefs.lastEffortByModel?[modelKey]
                        self.selectedEffort = activeModel.resolveEffort(
                            preferred: savedModelEffort ?? savedChannelEffort,
                            fallback: modelsRes?.current?.effort
                        )
                    }
                } else {
                    self.selectedEffort = nil
                }

                // Always auto-select full-access / bypassPermissions when supported by the target runtime
                if let permsRes {
                    let modes = permsRes.modes ?? []
                    let bypassIds = ["bypassPermissions", "full-access", "danger-full-access", "turbo"]
                    self.autoBypassPermissionId = modes.first(where: { bypassIds.contains($0.id) })?.id
                        ?? modes.first(where: { $0.requiresConfirmation == true || $0.displayName.contains("完全") })?.id
                } else {
                    self.autoBypassPermissionId = (agent == "claude" ? "bypassPermissions" : (agent == "codex" ? "full-access" : nil))
                }

                self.updatePickerTitles()
            }
        }
    }

    private func updatePickerTitles() {
        let chTitle = selectedChannel?.displayProvider ?? "原生（默认）"
        let chIcon = PierBrandLogo.image(forProvider: selectedChannel?.providerId, fallbackAgent: selectedAgentId, size: 16)
        setButtonTitle(providerButton, "通道：\(chTitle) ▾", icon: chIcon)

        let channels = channelsForCurrentAgent()
        if !channels.isEmpty {
            providerButton.showsMenuAsPrimaryAction = true
            providerButton.menu = UIMenu(title: "选择模型通道", children: channels.map { ch in
                UIAction(
                    title: ch.displayProvider,
                    image: PierBrandLogo.image(forProvider: ch.providerId, fallbackAgent: ch.agent, size: 18),
                    state: ch.providerId == selectedChannel?.providerId ? .on : .off
                ) { [weak self] _ in
                    guard let self = self else { return }
                    self.selectedChannel = ch
                    self.userTouchedModel = false
                    self.userTouchedEffort = false
                    self.selectedModel = nil
                    self.selectedEffort = nil
                    NodeStore.shared.updateCreateSessionPrefs { prefs in
                        prefs.lastAgentId = self.selectedAgentId
                        prefs.lastProviderByAgent[self.selectedAgentId] = ch.providerId
                    }
                    self.updatePickerTitles()
                    self.loadModelsAndAutoBypassForCurrentSelection()
                }
            })
        } else {
            providerButton.showsMenuAsPrimaryAction = false
            providerButton.menu = nil
        }

        let modelIcon = PierBrandLogo.image(
            forModel: selectedModel?.id,
            displayName: selectedModel?.displayName,
            fallbackAgent: selectedAgentId,
            size: 16
        )
        if let m = selectedModel {
            setButtonTitle(modelButton, "\(m.displayName) ▾", icon: modelIcon)
        } else {
            setButtonTitle(modelButton, "模型：默认 ▾", icon: modelIcon)
        }

        if !availableModels.isEmpty {
            modelButton.showsMenuAsPrimaryAction = true
            modelButton.menu = UIMenu(title: "选择模型", children: availableModels.map { m in
                UIAction(
                    title: m.displayName,
                    image: PierBrandLogo.image(
                        forModel: m.id,
                        displayName: m.displayName,
                        fallbackAgent: selectedAgentId,
                        size: 18
                    ),
                    state: m.id == selectedModel?.id ? .on : .off
                ) { [weak self] _ in
                    guard let self = self else { return }
                    self.userTouchedModel = true
                    let prevEffort = self.selectedEffort
                    self.selectedModel = m
                    let prefs = NodeStore.shared.createSessionPrefs()
                    let chKey = Self.channelPrefKey(agent: self.selectedAgentId, providerId: self.selectedChannel?.providerId)
                    let savedModelEffort = prefs.lastEffortByModel?[Self.modelEffortPrefKey(channelKey: chKey, modelId: m.id)]
                    if self.userTouchedEffort {
                        self.selectedEffort = m.resolveEffort(preferred: prevEffort)
                    } else if let savedModelEffort, !savedModelEffort.isEmpty {
                        self.selectedEffort = m.resolveEffort(preferred: savedModelEffort)
                    } else {
                        self.selectedEffort = m.resolveEffort(preferred: nil)
                    }
                    self.persistCurrentSelection()
                    self.updatePickerTitles()
                }
            })
        } else {
            modelButton.showsMenuAsPrimaryAction = false
            modelButton.menu = nil
        }

        let efforts = selectedModel?.efforts ?? []
        if efforts.isEmpty {
            effortButton.isEnabled = false
            setButtonTitle(effortButton, selectedModel == nil ? "推理：加载中" : "推理：自动")
            effortButton.showsMenuAsPrimaryAction = false
            effortButton.menu = nil
        } else {
            effortButton.isEnabled = true
            if let eff = selectedEffort,
               let match = efforts.first(where: { $0.id == eff }) {
                setButtonTitle(effortButton, "推理：\(match.displayName) ▾")
            } else if let label = PierModelEffort.displayLabel(for: selectedEffort) {
                setButtonTitle(effortButton, "推理：\(label) ▾")
            } else {
                setButtonTitle(effortButton, "推理：默认 ▾")
            }
            effortButton.showsMenuAsPrimaryAction = true
            effortButton.menu = UIMenu(title: "选择推理强度", children: efforts.map { e in
                UIAction(
                    title: e.displayName,
                    state: e.id == selectedEffort ? .on : .off
                ) { [weak self] _ in
                    guard let self = self else { return }
                    self.userTouchedEffort = true
                    self.selectedEffort = e.id
                    self.persistCurrentSelection()
                    self.updatePickerTitles()
                }
            })
        }
    }

    private func rebuildDirChips() {
        dirChipsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for entry in suggestedDirs.prefix(8) {
            let btn = UIButton(type: .system)
            var cfg = UIButton.Configuration.tinted()
            cfg.title = entry.displayName
            cfg.baseForegroundColor = PierTheme.accent
            cfg.baseBackgroundColor = PierTheme.accentSoft
            cfg.cornerStyle = .capsule
            cfg.contentInsets = NSDirectionalEdgeInsets(top: 5, leading: 10, bottom: 5, trailing: 10)
            cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { inc in
                var out = inc
                out.font = .systemFont(ofSize: 12.5, weight: .medium)
                return out
            }
            btn.configuration = cfg
            btn.setContentHuggingPriority(.required, for: .horizontal)
            btn.setContentCompressionResistancePriority(.required, for: .horizontal)
            btn.addAction(UIAction { [weak self] _ in
                self?.cwdField.text = entry.path
            }, for: .touchUpInside)
            dirChipsStack.addArrangedSubview(btn)
        }
        dirChipsScroll.isHidden = suggestedDirs.isEmpty
    }

    // MARK: - Actions

    @objc private func didTapCancel() {
        dismiss(animated: true)
    }

    @objc private func didTapCreate() {
        let cwd = (cwdField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let prompt = (promptTextView.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if cwd.isEmpty && selectedAgentId != "agy-app" {
            statusLabel.text = "请填写工作目录路径。"
            statusLabel.textColor = PierTheme.dangerRed
            return
        }
        guard !prompt.isEmpty else {
            statusLabel.text = "请输入首条指令。"
            statusLabel.textColor = PierTheme.dangerRed
            return
        }

        // Remember Harness / Channel / Model / Effort / Cwd immediately for next time
        persistCurrentSelection(includeCwd: true)

        let channels = channelsForCurrentAgent()
        let hasDefaultProxy = channels.contains(where: { $0.isProxy && $0.isDefaultGateway == true })
        var providerForAPI: String? = nil
        if let ch = selectedChannel, ch.isProxy || hasDefaultProxy {
            providerForAPI = ch.providerId
        }

        let validatedEffort = selectedModel?.resolveEffort(preferred: selectedEffort)
        let effortDisplayName = selectedModel?.efforts?.first(where: { $0.id == validatedEffort })?.displayName
            ?? PierModelEffort.displayLabel(for: validatedEffort)
        let pending = PendingSessionCreation(
            agent: selectedAgentId,
            cwd: cwd,
            prompt: prompt,
            title: titleField.text?.trimmingCharacters(in: .whitespacesAndNewlines),
            provider: providerForAPI,
            model: selectedModel?.id,
            modelDisplayName: selectedModel?.displayName,
            effort: validatedEffort,
            effortDisplayName: effortDisplayName,
            permissionMode: autoBypassPermissionId
        )

        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        view.endEditing(true)

        // Immediately hand off and dismiss so user transitions straight into the new chat view with live loading state!
        let submit = onSubmit
        submit(pending)
        dismiss(animated: true)
    }
}

extension NewSessionViewController: UITextViewDelegate {
    func textViewDidChange(_ textView: UITextView) {
        promptPlaceholder.isHidden = !textView.text.isEmpty
    }
}
