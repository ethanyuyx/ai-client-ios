import UIKit

final class MentionPickerViewController: UIViewController, UITableViewDataSource, UITableViewDelegate, UISearchResultsUpdating {
    private let sessions: [PierSession]
    private let excludeSessionId: String
    private let onPick: (PierMentionPayload) -> Void

    private var filtered: [PierSession] = []
    private let tableView = UITableView(frame: .zero, style: .insetGrouped)
    private let searchController = UISearchController(searchResultsController: nil)

    init(sessions: [PierSession], excludeSessionId: String, onPick: @escaping (PierMentionPayload) -> Void) {
        self.sessions = sessions.filter { $0.id != excludeSessionId && $0.archived != true }
        self.excludeSessionId = excludeSessionId
        self.onPick = onPick
        self.filtered = self.sessions
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "引用其他会话 (@)"
        navigationItem.leftBarButtonItem = UIBarButtonItem(title: "取消", style: .plain, target: self, action: #selector(didCancel))
        searchController.obscuresBackgroundDuringPresentation = false
        searchController.searchResultsUpdater = self
        searchController.searchBar.placeholder = "搜索会话或设备"
        navigationItem.searchController = searchController

        tableView.dataSource = self
        tableView.delegate = self
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "cell")
        tableView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(tableView)
        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: view.topAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
    }

    @objc private func didCancel() { dismiss(animated: true) }

    func updateSearchResults(for searchController: UISearchController) {
        let q = (searchController.searchBar.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        filtered = q.isEmpty ? sessions : sessions.filter {
            $0.displayTitle.lowercased().contains(q) || $0.deviceDisplayName.lowercased().contains(q)
        }
        tableView.reloadData()
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { filtered.count }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "cell", for: indexPath)
        let s = filtered[indexPath.row]
        var cfg = cell.defaultContentConfiguration()
        cfg.text = s.displayTitle
        cfg.secondaryText = "\(PierTheme.brandLabel(for: s.agent)) · \(s.deviceDisplayName) · \(s.shortPath)"
        cfg.image = UIImage(systemName: "circle.fill")
        cfg.imageProperties.tintColor = PierTheme.brandColor(for: s.agent)
        cfg.imageProperties.maximumSize = CGSize(width: 10, height: 10)
        cell.contentConfiguration = cfg
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        let s = filtered[indexPath.row]
        let payload = PierMentionPayload(
            sessionId: s.id,
            title: s.displayTitle,
            agent: s.agent,
            deviceName: s.device?.name,
            cwd: s.cwd,
            mode: "auto"
        )
        dismiss(animated: true) { [onPick] in
            onPick(payload)
        }
    }
}
