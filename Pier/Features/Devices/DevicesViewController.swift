import UIKit

final class DevicesViewController: UIViewController {
    private let backdrop = PierBackdropView()
    private let tableView = UITableView(frame: .zero, style: .plain)
    private let refreshControl = UIRefreshControl()
    private let emptyView = PierEmptyStateView()

    private var hubInfo: PierDevicesResponse?
    private var devices: [PierDeviceRef] = []
    private var runtimes: [PierRuntime] = []

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "设备"
        navigationController?.navigationBar.prefersLargeTitles = true
        setupUI()
        loadData()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(loadData),
            name: .pierNodeDidChange,
            object: nil
        )
    }

    private func setupUI() {
        view.addSubview(backdrop)
        backdrop.translatesAutoresizingMaskIntoConstraints = false

        tableView.backgroundColor = .clear
        tableView.separatorStyle = .none
        tableView.dataSource = self
        tableView.delegate = self
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 84
        tableView.contentInset = UIEdgeInsets(top: 0, left: 0, bottom: 24, right: 0)
        tableView.register(DeviceGlassCardCell.self, forCellReuseIdentifier: DeviceGlassCardCell.reuseId)
        refreshControl.addTarget(self, action: #selector(loadData), for: .valueChanged)
        tableView.refreshControl = refreshControl
        tableView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(tableView)

        emptyView.isHidden = true
        emptyView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(emptyView)

        NSLayoutConstraint.activate([
            backdrop.topAnchor.constraint(equalTo: view.topAnchor),
            backdrop.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            backdrop.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            tableView.topAnchor.constraint(equalTo: view.topAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            emptyView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            emptyView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            emptyView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            emptyView.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
    }

    @objc private func loadData() {
        Task {
            do {
                async let devTask = PierAPIClient.shared.devices()
                async let rtTask = try? PierAPIClient.shared.runtimes()
                let devRes = try await devTask
                let rtRes = await rtTask ?? []
                await MainActor.run {
                    self.refreshControl.endRefreshing()
                    self.hubInfo = devRes
                    let hubEntry = PierDeviceRef(
                        id: devRes.id ?? "hub",
                        name: (devRes.name ?? NodeStore.shared.activeNode.name) + "（本机中控）",
                        online: true,
                        role: devRes.role ?? "hub",
                        host: nil,
                        origin: NodeStore.shared.activeNode.normalizedOrigin
                    )
                    self.devices = [hubEntry] + (devRes.devices ?? [])
                    self.runtimes = rtRes
                    self.emptyView.isHidden = true
                    self.tableView.reloadData()
                }
            } catch {
                await MainActor.run {
                    self.refreshControl.endRefreshing()
                    if let apiErr = error as? PierAPIError, apiErr.isUnauthorized {
                        NodeStore.shared.setToken(nil)
                        return
                    }
                    self.emptyView.isHidden = false
                    self.emptyView.configure(
                        symbol: "wifi.exclamationmark",
                        title: "无法获取设备列表",
                        message: error.localizedDescription,
                        buttonTitle: "重试"
                    ) { [weak self] in
                        self?.loadData()
                    }
                }
            }
        }
    }
}

extension DevicesViewController: UITableViewDataSource, UITableViewDelegate {
    func numberOfSections(in tableView: UITableView) -> Int { 2 }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        section == 0 ? devices.count : runtimes.count
    }

    func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        let wrap = UIView()
        let lbl = UILabel()
        lbl.font = .systemFont(ofSize: 13, weight: .semibold)
        lbl.textColor = PierTheme.textSecondary
        if section == 0 {
            let hubName = hubInfo?.name ?? NodeStore.shared.activeNode.name
            lbl.text = "工作区设备 · \(hubName)"
        } else {
            lbl.text = "可用 Agent 运行时"
        }
        lbl.translatesAutoresizingMaskIntoConstraints = false
        wrap.addSubview(lbl)
        NSLayoutConstraint.activate([
            lbl.leadingAnchor.constraint(equalTo: wrap.leadingAnchor, constant: 20),
            lbl.trailingAnchor.constraint(equalTo: wrap.trailingAnchor, constant: -20),
            lbl.topAnchor.constraint(equalTo: wrap.topAnchor, constant: 12),
            lbl.bottomAnchor.constraint(equalTo: wrap.bottomAnchor, constant: -4)
        ])
        return wrap
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: DeviceGlassCardCell.reuseId, for: indexPath) as! DeviceGlassCardCell
        if indexPath.section == 0 {
            let d = devices[indexPath.row]
            let online = d.online != false
            cell.configure(
                title: d.name ?? d.id ?? "未命名设备",
                subtitle: d.origin ?? d.host ?? d.id ?? "",
                badgeText: online ? "在线" : "离线",
                badgeColor: online ? PierTheme.codexGreen : PierTheme.textTertiary,
                dotColor: online ? PierTheme.codexGreen : PierTheme.textTertiary
            )
        } else {
            let r = runtimes[indexPath.row]
            let brand = PierTheme.brandColor(for: r.id)
            cell.configure(
                title: r.displayName,
                subtitle: "ID: \(r.id)",
                badgeText: r.canCreate == false ? "只读" : "可建会话",
                badgeColor: brand,
                dotColor: nil,
                logo: PierBrandLogo.image(forAgent: r.id, size: 22)
            )
        }
        return cell
    }
}

private final class DeviceGlassCardCell: UITableViewCell {
    static let reuseId = "DeviceGlassCardCell"

    private let card = GlassCardView(style: .standard, cornerRadius: 16)
    private let dot = UIView()
    private let logoView = UIImageView()
    private let titleLabel = UILabel()
    private let subLabel = UILabel()
    private let badge = PierChipLabel()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        contentView.backgroundColor = .clear
        selectionStyle = .none

        card.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(card)

        dot.layer.cornerRadius = 5
        dot.translatesAutoresizingMaskIntoConstraints = false

        logoView.contentMode = .scaleAspectFit
        logoView.isHidden = true
        logoView.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.font = .systemFont(ofSize: 15.5, weight: .semibold)
        titleLabel.textColor = PierTheme.textPrimary

        subLabel.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        subLabel.textColor = PierTheme.textSecondary
        subLabel.lineBreakMode = .byTruncatingMiddle

        let textStack = UIStackView(arrangedSubviews: [titleLabel, subLabel])
        textStack.axis = .vertical
        textStack.spacing = 3

        let row = UIStackView(arrangedSubviews: [dot, logoView, textStack, UIView(), badge])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 12
        row.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(row)

        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 4),
            card.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -4),
            card.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            card.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),

            dot.widthAnchor.constraint(equalToConstant: 10),
            dot.heightAnchor.constraint(equalToConstant: 10),
            logoView.widthAnchor.constraint(equalToConstant: 22),
            logoView.heightAnchor.constraint(equalToConstant: 22),

            row.topAnchor.constraint(equalTo: card.glassContentView.topAnchor, constant: 13),
            row.bottomAnchor.constraint(equalTo: card.glassContentView.bottomAnchor, constant: -13),
            row.leadingAnchor.constraint(equalTo: card.glassContentView.leadingAnchor, constant: 14),
            row.trailingAnchor.constraint(equalTo: card.glassContentView.trailingAnchor, constant: -14)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(title: String, subtitle: String, badgeText: String, badgeColor: UIColor, dotColor: UIColor?, logo: UIImage? = nil) {
        if let logo = logo {
            logoView.image = logo
            logoView.isHidden = false
            dot.isHidden = true
        } else {
            logoView.isHidden = true
            dot.isHidden = false
            dot.backgroundColor = dotColor ?? PierTheme.codexGreen
        }
        titleLabel.text = title
        subLabel.text = subtitle
        subLabel.isHidden = subtitle.isEmpty
        badge.configure(text: badgeText, textColor: badgeColor, backgroundColor: badgeColor.withAlphaComponent(0.14))
    }
}
