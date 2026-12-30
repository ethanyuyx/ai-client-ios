import UIKit

/// File-First mobile Diff reviewer sheet (inspired by Codex / Cursor / Omnara best practices).
final class DiffViewerViewController: UIViewController, UITableViewDataSource, UITableViewDelegate {
    private let changes: [PierFileChange]
    private var expandedIndices = Set<Int>()

    private let backdrop = PierBackdropView()
    private let tableView = UITableView(frame: .zero, style: .plain)

    init(changes: [PierFileChange]) {
        self.changes = changes
        if changes.count == 1 {
            self.expandedIndices.insert(0)
        }
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "变更文件（\(changes.count)）"
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "完成", style: .done, target: self, action: #selector(didClose))

        view.addSubview(backdrop)
        backdrop.translatesAutoresizingMaskIntoConstraints = false

        tableView.backgroundColor = .clear
        tableView.separatorStyle = .none
        tableView.dataSource = self
        tableView.delegate = self
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 76
        tableView.contentInset = UIEdgeInsets(top: 8, left: 0, bottom: 24, right: 0)
        tableView.register(DiffFileCell.self, forCellReuseIdentifier: DiffFileCell.reuseId)
        tableView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(tableView)

        NSLayoutConstraint.activate([
            backdrop.topAnchor.constraint(equalTo: view.topAnchor),
            backdrop.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            backdrop.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            tableView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
    }

    @objc private func didClose() { dismiss(animated: true) }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { changes.count }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: DiffFileCell.reuseId, for: indexPath) as! DiffFileCell
        cell.configure(change: changes[indexPath.row], expanded: expandedIndices.contains(indexPath.row))
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        if expandedIndices.contains(indexPath.row) {
            expandedIndices.remove(indexPath.row)
        } else {
            expandedIndices.insert(indexPath.row)
        }
        tableView.reloadRows(at: [indexPath], with: .automatic)
    }

    static func countDiffLines(_ diff: String?) -> (added: Int, removed: Int) {
        guard let diff = diff, !diff.isEmpty else { return (0, 0) }
        var a = 0, r = 0
        for line in diff.components(separatedBy: "\n") {
            if line.hasPrefix("+") && !line.hasPrefix("+++") { a += 1 }
            else if line.hasPrefix("-") && !line.hasPrefix("---") { r += 1 }
        }
        return (a, r)
    }
}

private final class DiffFileCell: UITableViewCell {
    static let reuseId = "DiffFileCell"

    private let card = GlassCardView(style: .standard, cornerRadius: 16, interactive: true)
    private let pathLabel = UILabel()
    private let statLabel = UILabel()
    private let chevron = UIImageView()
    private let diffTextView = UITextView()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        contentView.backgroundColor = .clear
        selectionStyle = .none

        card.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(card)

        pathLabel.font = .monospacedSystemFont(ofSize: 13, weight: .semibold)
        pathLabel.textColor = PierTheme.textPrimary
        pathLabel.numberOfLines = 1
        pathLabel.lineBreakMode = .byTruncatingMiddle

        statLabel.font = .monospacedSystemFont(ofSize: 12, weight: .semibold)
        statLabel.setContentHuggingPriority(.required, for: .horizontal)
        statLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        chevron.tintColor = PierTheme.textTertiary
        chevron.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        chevron.setContentHuggingPriority(.required, for: .horizontal)

        let topRow = UIStackView(arrangedSubviews: [pathLabel, statLabel, chevron])
        topRow.axis = .horizontal
        topRow.alignment = .center
        topRow.spacing = 8

        diffTextView.backgroundColor = PierTheme.codeBlockFill
        diffTextView.layer.cornerRadius = 11
        diffTextView.layer.cornerCurve = .continuous
        diffTextView.isEditable = false
        diffTextView.isScrollEnabled = false
        diffTextView.textContainerInset = UIEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)

        let stack = UIStackView(arrangedSubviews: [topRow, diffTextView])
        stack.axis = .vertical
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)

        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 5),
            card.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -5),
            card.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 14),
            card.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -14),

            stack.topAnchor.constraint(equalTo: card.glassContentView.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: card.glassContentView.bottomAnchor, constant: -12),
            stack.leadingAnchor.constraint(equalTo: card.glassContentView.leadingAnchor, constant: 13),
            stack.trailingAnchor.constraint(equalTo: card.glassContentView.trailingAnchor, constant: -13)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(change: PierFileChange, expanded: Bool) {
        pathLabel.text = change.path ?? "未命名文件"
        let stats = DiffViewerViewController.countDiffLines(change.diff)
        let statAttr = NSMutableAttributedString()
        if stats.added > 0 {
            statAttr.append(NSAttributedString(string: "+\(stats.added) ", attributes: [.foregroundColor: PierTheme.codexGreen]))
        }
        if stats.removed > 0 {
            statAttr.append(NSAttributedString(string: "-\(stats.removed)", attributes: [.foregroundColor: PierTheme.dangerRed]))
        }
        if statAttr.length == 0 {
            statAttr.append(NSAttributedString(string: change.kind ?? "修改", attributes: [.foregroundColor: PierTheme.textSecondary]))
        }
        statLabel.attributedText = statAttr
        chevron.image = UIImage(systemName: expanded ? "chevron.down" : "chevron.right")

        if expanded, let diff = change.diff, !diff.isEmpty {
            diffTextView.attributedText = renderDiff(diff)
            diffTextView.isHidden = false
        } else {
            diffTextView.isHidden = true
        }
    }

    private func renderDiff(_ diff: String) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let font = UIFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
        let lines = diff.components(separatedBy: "\n")
        for (idx, line) in lines.enumerated() {
            var attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: PierTheme.textPrimary]
            if line.hasPrefix("+") && !line.hasPrefix("+++") {
                attrs[.foregroundColor] = PierTheme.codexGreen
                attrs[.backgroundColor] = PierTheme.codexGreen.withAlphaComponent(0.14)
            } else if line.hasPrefix("-") && !line.hasPrefix("---") {
                attrs[.foregroundColor] = PierTheme.dangerRed
                attrs[.backgroundColor] = PierTheme.dangerRed.withAlphaComponent(0.14)
            } else if line.hasPrefix("@@") {
                attrs[.foregroundColor] = PierTheme.accent
            }
            out.append(NSAttributedString(string: line + (idx == lines.count - 1 ? "" : "\n"), attributes: attrs))
        }
        return out
    }
}
