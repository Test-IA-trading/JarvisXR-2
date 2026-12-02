import UIKit

final class JarvisPCMissionViewController: UITableViewController {
    private struct Mission {
        let id: String
        let state: String
        let kind: String
        let step: Int
        let report: String
        let updated: String

        var active: Bool { ["queued", "running", "cancelling"].contains(state) }

        var label: String {
            switch state {
            case "queued": return "En attente"
            case "running": return "Étapes vérifiées : \(step) sur 3"
            case "cancelling": return "Arrêt en cours"
            case "cancelled": return "Arrêtée"
            case "completed": return "Terminée"
            case "failed": return "Échec"
            case "interrupted": return "Interrompue"
            default: return state
            }
        }

        init?(_ item: [String: Any]) {
            guard let id = item["id"] as? String, let state = item["state"] as? String else { return nil }
            self.id = id
            self.state = state
            kind = item["kind"] as? String ?? "diagnostic"
            step = item["step"] as? Int ?? 0
            report = item["report"] as? String ?? ""
            let date = (item["updated"] as? String).flatMap { ISO8601DateFormatter().date(from: $0) }
            updated = date?.formatted(date: .abbreviated, time: .shortened) ?? ""
        }
    }

    private let link = JarvisPCLink.shared
    private var entries: [Mission] = []
    private var timer: Timer?
    private var requestPending = false
    private var stopped = false
    private var connected = false
    private var pendingStartID: String?
    private var errorText: String?

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Missions du PC"
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "mission")
        tableView.rowHeight = UITableView.automaticDimension
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "Diagnostic", style: .plain, target: self, action: #selector(startMission))
        navigationItem.leftItemsSupplementBackButton = true
        updateControls()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in self?.refresh() }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        timer?.invalidate()
        timer = nil
    }

    private func updateControls() {
        if stopped && navigationItem.leftBarButtonItem == nil {
            navigationItem.leftBarButtonItem = UIBarButtonItem(title: "Réautoriser", style: .plain, target: self, action: #selector(resumeMissions))
        } else if !stopped {
            navigationItem.leftBarButtonItem = nil
        }
        navigationItem.leftBarButtonItem?.isEnabled = connected && !requestPending && !JarvisEmergencyStop.shared.isEngaged
        navigationItem.rightBarButtonItem?.title = pendingStartID == nil ? "Diagnostic" : "Réessayer"
        navigationItem.rightBarButtonItem?.isEnabled = connected && !stopped && !requestPending && !JarvisEmergencyStop.shared.isEngaged
    }

    private func refresh(operation: String? = nil, id: String? = nil) {
        guard !requestPending, UIApplication.shared.applicationState == .active else { return }
        requestPending = true
        updateControls()
        link.missions(operation: operation, id: id) { [weak self] result in
            guard let self else { return }
            self.requestPending = false
            switch result {
            case .success(let value):
                self.connected = true
                if let error = value["error"] as? String {
                    self.errorText = error
                    if operation == "start" { self.pendingStartID = nil }
                } else {
                    if operation != nil { self.errorText = nil }
                    if operation == "start" { self.pendingStartID = nil }
                    self.stopped = value["stopped"] as? Bool ?? false
                    self.entries = (value["missions"] as? [[String: Any]] ?? []).compactMap(Mission.init)
                    if self.entries.contains(where: { $0.id == self.pendingStartID?.lowercased() }) { self.pendingStartID = nil }
                    if operation == nil, self.errorText?.hasPrefix("Liaison") == true { self.errorText = nil }
                }
            case .failure:
                self.connected = false
                self.errorText = self.link.hasSecureMissionAddress
                    ? "Liaison indisponible. Les derniers états affichés peuvent avoir changé."
                    : "Saisissez l’adresse HTTPS de Tailscale Serve dans les réglages de Jarvis PC."
            }
            self.updateControls()
            self.tableView.reloadData()
        }
    }

    @objc private func startMission() {
        guard !JarvisEmergencyStop.shared.isEngaged else { return }
        let id = pendingStartID ?? UUID().uuidString
        pendingStartID = id
        refresh(operation: "start", id: id)
    }

    @objc private func resumeMissions() {
        guard stopped, !JarvisEmergencyStop.shared.isEngaged else { return }
        refresh(operation: "resume")
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        errorText ?? (stopped ? "Missions arrêtées sur le PC" : nil)
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { entries.count }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let entry = entries[indexPath.row]
        let cell = tableView.dequeueReusableCell(withIdentifier: "mission", for: indexPath)
        var content = UIListContentConfiguration.subtitleCell()
        let title = entry.kind == "validation" ? "Tests JarvisXR" : "Diagnostic Git"
        content.text = "\(title) • \(entry.label)"
        content.secondaryText = [entry.updated, entry.report, entry.active ? "Touchez pour arrêter" : ""]
            .filter { !$0.isEmpty }.joined(separator: "\n")
        content.secondaryTextProperties.numberOfLines = 0
        cell.contentConfiguration = content
        cell.selectionStyle = entry.active ? .default : .none
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let entry = entries[indexPath.row]
        guard entry.active else { return }
        refresh(operation: "cancel", id: entry.id)
    }
}
