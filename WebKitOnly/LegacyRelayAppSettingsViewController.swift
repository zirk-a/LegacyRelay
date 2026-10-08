import UIKit

final class LegacyRelayAppSettingsViewController: UITableViewController {
    init() {
        super.init(style: .insetGrouped)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "LegacyRelay Settings"
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return 1
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "Info") ??
            UITableViewCell(style: .value1, reuseIdentifier: "Info")
        cell.textLabel?.text = "Browser Engine"
        cell.detailTextLabel?.text = "WebKit"
        cell.selectionStyle = .none
        return cell
    }
}
