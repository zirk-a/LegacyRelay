import Foundation
import UIKit
import WebKit
#if !LEGACYRELAY_WEBKIT_ONLY
import GeckoView
#endif



enum RelayEngine: String, Codable {
    case webKit
    case gecko

    static var availableChoices: [RelayEngine] {
        #if LEGACYRELAY_WEBKIT_ONLY
        return [.webKit]
        #else
        return [.webKit, .gecko]
        #endif
    }
}

enum RelayBrowserProfile: String, Codable {
    case native
    // The raw value is stored in .mgsession archives read by other applications.
    case desktop = "chromeMacOS"
}

struct RelayProvider {
    let identifier: String
    let title: String
    let symbol: String
    let loginURL: URL
    let browserProfile: RelayBrowserProfile
    let engine: RelayEngine

    static let builtIns: [RelayProvider] = [
        RelayProvider(
            identifier: "instagram",
            title: "Instagram",
            symbol: "◎",
            loginURL: URL(string: "https://www.instagram.com/accounts/login/")!,
            browserProfile: .native,
            engine: .webKit
        ),
        RelayProvider(
            identifier: "snapchat",
            title: "Snapchat",
            symbol: "👻",
            loginURL: URL(string: "https://web.snapchat.com/")!,
            browserProfile: .desktop,
            engine: defaultSnapchatEngine
        )
    ]

    static var defaultSnapchatEngine: RelayEngine {
        #if LEGACYRELAY_WEBKIT_ONLY
        return .webKit
        #else
        return .gecko
        #endif
    }

    static var initialGeckoProviderIdentifier: String {
        return builtIns.first(where: { $0.engine == .gecko })?.identifier ?? "gecko-default"
    }

    static func custom(url: URL, profile: RelayBrowserProfile, engine: RelayEngine = .webKit) -> RelayProvider {
        let host = url.host?.lowercased() ?? "custom"
        let safeHost = host
            .replacingOccurrences(of: ".", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        return RelayProvider(
            identifier: "custom-" + safeHost,
            title: host,
            symbol: "+",
            loginURL: url,
            browserProfile: profile,
            engine: engine
        )
    }
}



private struct RelaySavedSite: Codable {
    let id: String
    var title: String
    var address: String
    var engine: RelayEngine?

    var provider: RelayProvider? {
        guard let url = URL(string: address), let host = url.host,
              !host.isEmpty else { return nil }
        return RelayProvider(identifier: "saved-" + id, title: title,
                             symbol: "🌐", loginURL: url,
                             browserProfile: .native, engine: engine ?? .webKit)
    }
}

struct RelaySessionCookie: Codable {
    let name: String
    let value: String
    let domain: String
    let path: String
    let secure: Bool
    let httpOnly: Bool
    let sessionOnly: Bool
    let expires: TimeInterval?
}

struct RelaySessionProfile: Codable {
    let type: String
    let userAgent: String
    let pageLanguage: String?
}

struct LegacyMagnistraSession: Codable {
    let format: String
    let version: Int
    let exportedAt: String
    let profile: RelaySessionProfile
    let cookies: [RelaySessionCookie]
}

struct LegacyRelayExportedSession: Codable {
    let format: String
    let version: Int
    let exportedAt: String
    let provider: String
    let providerTitle: String
    let browserProfile: String
    let profile: RelaySessionProfile
    let cookies: [RelaySessionCookie]
    var eelStorage: [String: String]? = nil
}

struct LegacyRelayPersistedSession: Codable {
    let version: Int
    let provider: String
    let browserProfile: String
    let observedUserAgent: String?
    let cookies: [RelaySessionCookie]
}



enum LegacyRelaySessionStore {
    private static func rootDirectory() -> URL? {
        guard let base = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first else {
            return nil
        }

        let root = base
            .appendingPathComponent("LegacyRelay", isDirectory: true)
            .appendingPathComponent("Sessions", isDirectory: true)

        do {
            try FileManager.default.createDirectory(
                at: root,
                withIntermediateDirectories: true,
                attributes: nil
            )
            return root
        } catch {
            return nil
        }
    }

    private static func safeName(_ value: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        return value.unicodeScalars
            .map { allowed.contains($0) ? String($0) : "_" }
            .joined()
    }

    private static func fileURL(for provider: String) -> URL? {
        return rootDirectory()?
            .appendingPathComponent(safeName(provider))
            .appendingPathExtension("json")
    }

    static func load(provider: String) -> LegacyRelayPersistedSession? {
        guard let url = fileURL(for: provider),
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(LegacyRelayPersistedSession.self, from: data),
              decoded.provider == provider else {
            return nil
        }
        return decoded
    }

    static func save(_ session: LegacyRelayPersistedSession) {
        guard let url = fileURL(for: session.provider),
              let data = try? JSONEncoder().encode(session) else {
            return
        }

        do {
            try data.write(to: url, options: .atomic)
            try? FileManager.default.setAttributes(
                [.protectionKey: FileProtectionType.complete],
                ofItemAtPath: url.path
            )
        } catch {
            return
        }
    }

    static func clear(provider: String) {
        guard let url = fileURL(for: provider) else { return }
        try? FileManager.default.removeItem(at: url)
    }
}



final class RelayHomeViewController: UIViewController {
    private var cachedControllers: [String: UIViewController] = [:]
    private var geckoPrewarmJITObserver: NSObjectProtocol?
    private let savedSitesKey = "LegacyRelay.SavedCustomSites.v1"
    private let defaultEnginesKey = "LegacyRelay.DefaultEngines.v1"
    private var defaultEngines: [String: RelayEngine] = [:]
    private var savedSites: [RelaySavedSite] = []
    private weak var savedSitesRow: UIStackView?

    deinit {
        if let observer = geckoPrewarmJITObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "LegacyRelay"
        view.backgroundColor = .systemBackground

        navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: "Settings",
            style: .plain,
            target: self,
            action: #selector(settingsTapped)
        )

        if let data = UserDefaults.standard.data(forKey: savedSitesKey),
           let loaded = try? JSONDecoder().decode([RelaySavedSite].self, from: data) {
            savedSites = loaded
        }
        if let data = UserDefaults.standard.data(forKey: defaultEnginesKey),
           let loaded = try? JSONDecoder().decode([String: RelayEngine].self, from: data) {
            defaultEngines = loaded
        }
        configureGrid()
    }

    @objc private func settingsTapped() {
        let controller =
            LegacyRelayAppSettingsViewController()

        navigationController?.pushViewController(
            controller,
            animated: true
        )
    }

    #if !LEGACYRELAY_WEBKIT_ONLY
    private func configureGeckoPrewarmObserver() {
        guard geckoPrewarmJITObserver == nil else { return }
        geckoPrewarmJITObserver = NotificationCenter.default.addObserver(
            forName: LegacyRelayJITStatus.notification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.startGeckoPrewarmIfNeeded()
        }
        startGeckoPrewarmIfNeeded()
    }

    private func startGeckoPrewarmIfNeeded() {
        guard LegacyRelayJITStatus.enabled else { return }
        guard let provider = RelayProvider.builtIns.first(
            where: { (defaultEngines[$0.identifier] ?? $0.engine) == .gecko }
        ) else { return }

        let defaultProvider = RelayProvider.initialGeckoProviderIdentifier
        guard LegacyRelayGeckoProfile.isActive(
            providerIdentifier: provider.identifier,
            default: defaultProvider
        ) else { return }

        let key = provider.identifier + "|" +
            provider.browserProfile.rawValue + "|" + provider.engine.rawValue
        guard cachedControllers[key] == nil else { return }

        
        
        let controller = LegacyRelayGeckoViewController(provider: provider)
        cachedControllers[key] = controller
        controller.loadViewIfNeeded()
        NSLog("LegacyRelay Gecko: offscreen JIT prewarm started")
    }

    #endif

    private func configureGrid() {
        let container = UIStackView()
        container.axis = .vertical
        container.spacing = 12
        container.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(container)

        let defaultsLabel = UILabel()
        defaultsLabel.text = "DEFAULT SITES"
        defaultsLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        defaultsLabel.textColor = .secondaryLabel
        container.addArrangedSubview(defaultsLabel)

        let row = UIStackView()
        row.axis = .horizontal
        row.distribution = .fill
        row.alignment = .fill
        row.spacing = 14
        for (index, provider) in RelayProvider.builtIns.enumerated() {
            let tile = ProviderTile(provider: provider)
            tile.tag = index
            tile.addTarget(self, action: #selector(providerTapped(_:)),
                           for: .touchUpInside)
            let press = UILongPressGestureRecognizer(target: self,
                                                     action: #selector(defaultSiteLongPressed(_:)))
            press.minimumPressDuration = 0.5
            tile.addGestureRecognizer(press)
            tile.widthAnchor.constraint(equalToConstant: ProviderTile.bookmarkWidth).isActive = true
            tile.heightAnchor.constraint(equalToConstant: ProviderTile.bookmarkHeight).isActive = true
            row.addArrangedSubview(tile)
        }
        let spacer = UIView()
        spacer.isUserInteractionEnabled = false
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        row.addArrangedSubview(spacer)
        container.addArrangedSubview(row)
        row.heightAnchor.constraint(equalToConstant: ProviderTile.bookmarkHeight).isActive = true

        let customHeader = UILabel()
        customHeader.text = "CUSTOM SITES"
        customHeader.font = .systemFont(ofSize: 12, weight: .semibold)
        customHeader.textColor = .secondaryLabel
        container.setCustomSpacing(22, after: row)
        container.addArrangedSubview(customHeader)

        let scroll = UIScrollView()
        scroll.showsHorizontalScrollIndicator = false
        scroll.alwaysBounceHorizontal = true
        scroll.delaysContentTouches = false
        container.addArrangedSubview(scroll)
        scroll.heightAnchor.constraint(equalToConstant: ProviderTile.bookmarkHeight).isActive = true
        let savedRow = UIStackView()
        savedRow.axis = .horizontal
        savedRow.alignment = .fill
        savedRow.spacing = 12
        savedRow.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(savedRow)
        NSLayoutConstraint.activate([
            savedRow.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            savedRow.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            savedRow.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            savedRow.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            savedRow.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor)
        ])
        savedSitesRow = savedRow
        refreshSavedSites()
        NSLayoutConstraint.activate([
            container.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 20),
            container.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 16),
            container.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16)
        ])
    }

    private func refreshSavedSites() {
        guard let row = savedSitesRow else { return }
        row.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (index, site) in savedSites.enumerated() {
            guard let provider = site.provider else { continue }
            let tile = ProviderTile(provider: provider)
            tile.tag = index
            tile.addTarget(self, action: #selector(savedSiteTapped(_:)), for: .touchUpInside)
            let press = UILongPressGestureRecognizer(target: self,
                                                     action: #selector(savedSiteLongPressed(_:)))
            press.minimumPressDuration = 0.5
            tile.addGestureRecognizer(press)
            tile.widthAnchor.constraint(equalToConstant: ProviderTile.bookmarkWidth).isActive = true
            tile.heightAnchor.constraint(equalToConstant: ProviderTile.bookmarkHeight).isActive = true
            row.addArrangedSubview(tile)
        }
        let add = ProviderTile(title: "Add Custom", symbol: "+")
        add.widthAnchor.constraint(equalToConstant: ProviderTile.bookmarkWidth).isActive = true
        add.heightAnchor.constraint(equalToConstant: ProviderTile.bookmarkHeight).isActive = true
        add.addTarget(self, action: #selector(customTapped), for: .touchUpInside)
        row.addArrangedSubview(add)
    }

    private func persistSavedSites() {
        guard let data = try? JSONEncoder().encode(savedSites) else { return }
        UserDefaults.standard.set(data, forKey: savedSitesKey)
        refreshSavedSites()
    }

    @objc private func savedSiteTapped(_ sender: UIControl) {
        guard savedSites.indices.contains(sender.tag),
              let provider = savedSites[sender.tag].provider else { return }
        #if LEGACYRELAY_WEBKIT_ONLY
        open(RelayProvider(identifier: provider.identifier,
                           title: provider.title, symbol: provider.symbol,
                           loginURL: provider.loginURL,
                           browserProfile: provider.browserProfile, engine: .webKit))
        #else
        let index = sender.tag
        let selectedID = savedSites[index].id
        if savedSites[index].engine == nil {
            chooseEngine(for: provider, source: sender) { [weak self] engine in
                guard let self = self,
                      self.savedSites.indices.contains(index),
                      self.savedSites[index].id == selectedID else { return }
                self.savedSites[index].engine = engine
                self.persistSavedSites()
                self.open(self.providerWithEngine(provider, engine))
            }
            return
        }
        open(provider)
        #endif
    }

    private func providerWithEngine(_ provider: RelayProvider, _ engine: RelayEngine) -> RelayProvider {
        return RelayProvider(identifier: provider.identifier, title: provider.title,
                             symbol: provider.symbol, loginURL: provider.loginURL,
                             browserProfile: provider.browserProfile, engine: engine)
    }

    #if !LEGACYRELAY_WEBKIT_ONLY
    private func chooseEngine(for provider: RelayProvider, source: UIView,
                              completion: @escaping (RelayEngine) -> Void) {
        let sheet = UIAlertController(title: "Choose Browser Engine",
                                      message: "Choose the browser for " + provider.title + ". You can change it later.",
                                      preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: "Gecko", style: .default) { _ in completion(.gecko) })
        sheet.addAction(UIAlertAction(title: "WebKit", style: .default) { _ in completion(.webKit) })
        sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        if let pop = sheet.popoverPresentationController {
            pop.sourceView = source
            pop.sourceRect = source.bounds
        }
        present(sheet, animated: true)
    }
    #endif

    @objc private func savedSiteLongPressed(_ sender: UILongPressGestureRecognizer) {
        guard sender.state == .began,
              let tile = sender.view,
              savedSites.indices.contains(tile.tag) else { return }
        let index = tile.tag
        let site = savedSites[index]
        let sheet = UIAlertController(title: site.title, message: nil,
                                      preferredStyle: .actionSheet)
        #if !LEGACYRELAY_WEBKIT_ONLY
        for engine in RelayEngine.availableChoices {
            let label = engine == .webKit ? "Use WebKit" : "Use Gecko"
            sheet.addAction(UIAlertAction(title: label, style: .default) { [weak self] _ in
                guard let self = self else { return }
                self.savedSites[index].engine = engine
                self.cachedControllers = self.cachedControllers.filter {
                    !$0.key.hasPrefix("saved-" + site.id + "|")
                }
                self.persistSavedSites()
            })
        }
        #endif
        sheet.addAction(UIAlertAction(title: "Edit", style: .default) { [weak self] _ in
            self?.editSite(at: index)
        })
        sheet.addAction(UIAlertAction(title: "Delete", style: .destructive) { [weak self] _ in
            self?.confirmDeleteSite(at: index)
        })
        sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        if let pop = sheet.popoverPresentationController {
            pop.sourceView = tile
            pop.sourceRect = tile.bounds
        }
        present(sheet, animated: true)
    }

    @objc private func defaultSiteLongPressed(_ sender: UILongPressGestureRecognizer) {
        guard sender.state == .began,
              let tile = sender.view,
              RelayProvider.builtIns.indices.contains(tile.tag) else { return }
        let provider = RelayProvider.builtIns[tile.tag]
        let sheet = UIAlertController(title: provider.title, message: nil,
                                      preferredStyle: .actionSheet)
        #if !LEGACYRELAY_WEBKIT_ONLY
        for engine in RelayEngine.availableChoices {
            let label = engine == .webKit ? "Use WebKit" : "Use Gecko"
            sheet.addAction(UIAlertAction(title: label, style: .default) { [weak self] _ in
                guard let self = self else { return }
                self.defaultEngines[provider.identifier] = engine
                if let data = try? JSONEncoder().encode(self.defaultEngines) {
                    UserDefaults.standard.set(data, forKey: self.defaultEnginesKey)
                }
                self.cachedControllers = self.cachedControllers.filter {
                    !$0.key.hasPrefix(provider.identifier + "|")
                }
            })
        }
        #endif
        sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        if let pop = sheet.popoverPresentationController {
            pop.sourceView = tile
            pop.sourceRect = tile.bounds
        }
        present(sheet, animated: true)
    }

    private func confirmDeleteSite(at index: Int) {
        guard savedSites.indices.contains(index) else { return }
        let site = savedSites[index]
        let alert = UIAlertController(title: "Delete " + site.title + "?",
                                      message: "Only the shortcut will be removed. Browser data is not deleted.",
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Delete", style: .destructive) { [weak self] _ in
            guard let self = self,
                  let current = self.savedSites.firstIndex(where: { $0.id == site.id }) else { return }
            self.savedSites.remove(at: current)
            self.cachedControllers = self.cachedControllers.filter {
                !$0.key.hasPrefix("saved-" + site.id + "|")
            }
            self.persistSavedSites()
        })
        present(alert, animated: true)
    }

    private func editSite(at index: Int?) {
        let existing: RelaySavedSite?
        if let index = index, savedSites.indices.contains(index) {
            existing = savedSites[index]
        } else { existing = nil }
        let alert = UIAlertController(title: existing == nil ? "Add Custom Site" : "Edit Custom Site",
                                      message: "Enter a name and website URL.", preferredStyle: .alert)
        alert.addTextField { field in
            field.placeholder = "Site name"
            field.text = existing?.title
            field.autocorrectionType = .no
        }
        alert.addTextField { field in
            field.placeholder = "https://example.com"
            field.text = existing?.address
            field.keyboardType = .URL
            field.autocapitalizationType = .none
            field.autocorrectionType = .no
        }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Save", style: .default) { [weak self, weak alert] _ in
                guard let self = self else { return }
                let name = alert?.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                var address = alert?.textFields?.last?.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if !address.contains("://") { address = "https://" + address }
                guard !name.isEmpty, name.count <= 80,
                      let url = URL(string: address), let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
                      (components.scheme == "https" || components.scheme == "http"),
                      components.host != nil, components.user == nil, components.password == nil else {
                    self.showInvalidURL()
                    return
                }
                if let existing = existing,
                   let oldIndex = self.savedSites.firstIndex(where: { $0.id == existing.id }) {
                    self.savedSites[oldIndex] = RelaySavedSite(id: existing.id, title: name,
                                                              address: address, engine: existing.engine)
                    self.cachedControllers = self.cachedControllers.filter {
                        !$0.key.hasPrefix("saved-" + existing.id + "|")
                    }
                } else {
                    self.savedSites.append(RelaySavedSite(id: UUID().uuidString,
                                                         title: name, address: address, engine: nil))
                }
                self.persistSavedSites()
            })
        present(alert, animated: true)
    }

    @objc private func providerTapped(_ sender: UIControl) {
        guard sender.tag >= 0,
              sender.tag < RelayProvider.builtIns.count else {
            return
        }
        let provider = RelayProvider.builtIns[sender.tag]
        #if LEGACYRELAY_WEBKIT_ONLY
        let selected: RelayEngine = .webKit
        #else
        guard let selected = defaultEngines[provider.identifier] else {
            chooseEngine(for: provider, source: sender) { [weak self] engine in
                guard let self = self else { return }
                self.defaultEngines[provider.identifier] = engine
                if let data = try? JSONEncoder().encode(self.defaultEngines) {
                    UserDefaults.standard.set(data, forKey: self.defaultEnginesKey)
                }
                self.open(self.providerWithEngine(provider, engine))
            }
            return
        }
        #endif
        open(providerWithEngine(provider, selected))
    }

    @objc private func customTapped() {
        editSite(at: nil)
    }

    private func showInvalidURL() {
        let alert = UIAlertController(title: "Invalid URL", message: "Enter a valid web address.", preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }

    private func open(_ provider: RelayProvider) {
        guard Thread.isMainThread,
              let safeNavigation = navigationController,
              safeNavigation.topViewController === self,
              safeNavigation.transitionCoordinator == nil else { return }

        let key = provider.identifier + "|" + provider.browserProfile.rawValue + "|" + provider.engine.rawValue
        let controller: UIViewController
        if let cached = cachedControllers[key] {
            controller = cached
        } else {
            #if !LEGACYRELAY_WEBKIT_ONLY
            if provider.engine == .gecko {
                controller = LegacyRelayGeckoViewController(provider: provider)
            } else {
                controller = ProviderSessionViewController(provider: provider)
            }
            #else
            controller = ProviderSessionViewController(provider: provider)
            #endif
            cachedControllers[key] = controller
        }
        #if !LEGACYRELAY_WEBKIT_ONLY
        if let gecko = controller as? LegacyRelayGeckoViewController {
            gecko.beginProviderNavigationWhenReady()
        }
        #endif
        safeNavigation.legacyRelayPushProviderIfSafe(controller, animated: true)
    }
}

final class ProviderTile: UIControl {
    static let bookmarkWidth: CGFloat = 72
    static let bookmarkHeight: CGFloat = 88
    private static let artworkSide: CGFloat = 58

    private let iconLabel = UILabel()
    private let coverView = UIImageView()
    private let nameLabel = UILabel()

    convenience init(provider: RelayProvider) {
        self.init(title: provider.title, symbol: provider.symbol)
        let resource: String?
        switch provider.identifier {
        case "instagram": resource = "LegacyInstagramCover.PNG"
        case "snapchat": resource = "LegacySnapchatCover.JPG"
        default: resource = nil
        }
        guard let resource = resource, let image = UIImage(named: resource) else { return }
        if provider.identifier == "snapchat", let bitmap = image.cgImage {
            let side = CGFloat(min(bitmap.width, bitmap.height))
            let inset = side * 0.075
            let region = CGRect(x: inset, y: inset,
                                width: CGFloat(bitmap.width) - 2 * inset,
                                height: CGFloat(bitmap.height) - 2 * inset).integral
            if let cropped = bitmap.cropping(to: region) {
                coverView.image = UIImage(cgImage: cropped,
                                          scale: image.scale,
                                          orientation: image.imageOrientation)
            } else {
                coverView.image = image
            }
        } else {
            coverView.image = image
        }
        coverView.isHidden = false
        iconLabel.isHidden = true
    }

    init(title: String, symbol: String) {
        super.init(frame: .zero)
        backgroundColor = .clear
        isUserInteractionEnabled = true
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = title

        iconLabel.text = symbol
        iconLabel.font = .systemFont(ofSize: 30, weight: .medium)
        iconLabel.textColor = .label
        iconLabel.textAlignment = .center
        iconLabel.backgroundColor = .secondarySystemBackground
        iconLabel.layer.cornerRadius = 13
        iconLabel.layer.masksToBounds = true
        iconLabel.adjustsFontSizeToFitWidth = true
        iconLabel.minimumScaleFactor = 0.65
        iconLabel.isUserInteractionEnabled = false
        iconLabel.translatesAutoresizingMaskIntoConstraints = false

        coverView.contentMode = .scaleAspectFill
        coverView.clipsToBounds = true
        coverView.layer.cornerRadius = 13
        coverView.layer.cornerCurve = .continuous
        coverView.isHidden = true
        coverView.isUserInteractionEnabled = false
        coverView.translatesAutoresizingMaskIntoConstraints = false

        nameLabel.text = title
        nameLabel.font = .systemFont(ofSize: 12, weight: .medium)
        nameLabel.textAlignment = .center
        nameLabel.textColor = .label
        nameLabel.adjustsFontSizeToFitWidth = true
        nameLabel.minimumScaleFactor = 0.65
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.numberOfLines = 1
        nameLabel.isUserInteractionEnabled = false
        nameLabel.translatesAutoresizingMaskIntoConstraints = false

        addSubview(iconLabel)
        addSubview(coverView)
        addSubview(nameLabel)
        NSLayoutConstraint.activate([
            iconLabel.topAnchor.constraint(equalTo: topAnchor, constant: 3),
            iconLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            iconLabel.widthAnchor.constraint(equalToConstant: Self.artworkSide),
            iconLabel.heightAnchor.constraint(equalToConstant: Self.artworkSide),

            coverView.topAnchor.constraint(equalTo: topAnchor, constant: 3),
            coverView.centerXAnchor.constraint(equalTo: centerXAnchor),
            coverView.widthAnchor.constraint(equalToConstant: Self.artworkSide),
            coverView.heightAnchor.constraint(equalToConstant: Self.artworkSide),

            nameLabel.topAnchor.constraint(equalTo: coverView.bottomAnchor, constant: 4),
            nameLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            nameLabel.trailingAnchor.constraint(equalTo: trailingAnchor),
            nameLabel.heightAnchor.constraint(equalToConstant: 21)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isHighlighted: Bool {
        didSet { alpha = isHighlighted ? 0.55 : 1.0 }
    }
}

// Common browser runtime used by every WebKit bookmark selecting Safari macOS 26.
// Does not depend on provider URL/hostname or interfere with its session protocol.
private enum LegacyRelayDesktopRuntime {
    static let width: CGFloat = 1280
    static let height: CGFloat = 900

    static func configure(_ config: WKWebViewConfiguration, script: String) {
        config.defaultWebpagePreferences.preferredContentMode = .desktop
        config.ignoresViewportScaleLimits = true
        config.userContentController.addUserScript(WKUserScript(
            source: script, injectionTime: .atDocumentStart, forMainFrameOnly: false))
    }

    static func layout(host: UIScrollView, canvas: UIView, zoom: String) {
        let visible = host.bounds.size
        guard visible.width > 1 && visible.height > 1 else { return }
        let scale: CGFloat
        switch zoom {
        case "fit-width": scale = min(1, visible.width / width)
        case "actual-size": scale = 1
        default: scale = min(1, visible.height / height)
        }
        if abs(canvas.bounds.width - width) > 0.5 ||
           abs(canvas.bounds.height - height) > 0.5 {
            canvas.bounds = CGRect(x: 0, y: 0, width: width, height: height)
        }
        if abs(canvas.transform.a - scale) > 0.0005 ||
           abs(canvas.transform.d - scale) > 0.0005 {
            canvas.transform = CGAffineTransform(scaleX: scale, y: scale)
        }
        canvas.layer.position = .zero
        let content = CGSize(width: ceil(width * scale), height: ceil(height * scale))
        if host.contentSize != content { host.contentSize = content }
        host.alwaysBounceHorizontal = content.width > visible.width
        host.alwaysBounceVertical = content.height > visible.height
        host.showsHorizontalScrollIndicator = content.width > visible.width
        host.showsVerticalScrollIndicator = content.height > visible.height
        let x = min(max(CGFloat(0), host.contentOffset.x), max(CGFloat(0), content.width - visible.width))
        let y = min(max(CGFloat(0), host.contentOffset.y), max(CGFloat(0), content.height - visible.height))
        if abs(x - host.contentOffset.x) > 0.5 || abs(y - host.contentOffset.y) > 0.5 {
            host.setContentOffset(CGPoint(x: x, y: y), animated: false)
        }
    }
}

final class ProviderSessionViewController:
    UIViewController,
    WKNavigationDelegate,
    WKUIDelegate,
    UIDocumentPickerDelegate {

    private let provider: RelayProvider
    private var webView: WKWebView!
    // Shared by all bookmarks using the Safari macOS desktop profile.
    private var safariDesktopHost: UIScrollView?
    private var safariDesktopCanvas: UIView?
    private var importedUserAgent: String?

    // Safari 26 desktop identity: frozen 10_15_7 token per WebKit documentation.
    private let safariMacOS26UserAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) " +
        "AppleWebKit/605.1.15 (KHTML, like Gecko) " +
        "Version/26.2 Safari/605.1.15"

    init(provider: RelayProvider) {
        self.provider = provider
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }


    override func viewDidLoad() {
        super.viewDidLoad()
        title = provider.title
        view.backgroundColor = .systemBackground
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: "•••",
            style: .plain,
            target: self,
            action: #selector(moreTapped)
        )
        rebuildWebView(restorePersistedSession: true)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateSafariDesktopCanvas()
    }

    private var desktopZoomPreferenceKey: String {
        return "LegacyRelay.Desktop.Zoom." + provider.identifier
    }

    private var desktopZoomPreference: String {
        return UserDefaults.standard.string(forKey: desktopZoomPreferenceKey) ?? "fit-height"
    }

    // Keep the desktop surface stable while the visible device bounds change.
    private func updateSafariDesktopCanvas() {
        guard shouldUseSafariMacOS26,
              let host = safariDesktopHost,
              let canvas = safariDesktopCanvas else { return }
        LegacyRelayDesktopRuntime.layout(host: host, canvas: canvas,
                                          zoom: desktopZoomPreference)
    }

    // Persistent WebKit storage; site data is scoped by origin.
    // Available in the iOS 15.5 SDK shipped with Xcode 13.4.1.
    private func desktopSafariStore() -> WKWebsiteDataStore {
        return WKWebsiteDataStore.default()
    }

    private var pendingSnapEELStorage: [String: String]?

    private func rebuildWebView(restorePersistedSession: Bool) {
        webView?.removeFromSuperview()
        safariDesktopHost?.removeFromSuperview()
        safariDesktopHost = nil
        safariDesktopCanvas = nil

        let configuration = WKWebViewConfiguration()
        let usePersistentStore = shouldUseSafariMacOS26 ||
            provider.identifier == "instagram" || provider.identifier == "snapchat"
        configuration.websiteDataStore = usePersistentStore
            ? WKWebsiteDataStore.default() : WKWebsiteDataStore.nonPersistent()
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = true

        // App-Bound is opt-in at RELEASE PACKAGING, not part of public builds.
        // Only enable it when the FINAL signed app's Info.plist actually lists this default site.
        #if LEGACYRELAY_WEBKIT_ONLY
        if #available(iOS 14.0, *) {
            let allowed = Bundle.main.object(forInfoDictionaryKey: "WKAppBoundDomains") as? [String] ?? []
            let builtInDomain: String?
            switch provider.identifier {
            case "snapchat": builtInDomain = "snapchat.com"
            case "instagram": builtInDomain = "instagram.com"
            default: builtInDomain = nil
            }
            if let domain = builtInDomain, allowed.contains(domain) {
                configuration.limitsNavigationsToAppBoundDomains = true
            }
        }
        #endif

        if shouldUseSafariMacOS26 {
            LegacyRelayDesktopRuntime.configure(
                configuration, script: Self.safariMacOS26CompatibilityJavaScript)
        }

        if LegacyRelaySnapEELStorage.applies(to: provider),
           let pending = pendingSnapEELStorage {
            if let script = try? LegacyRelaySnapEELStorage.installScript(pending) {
                configuration.userContentController.addUserScript(
                    WKUserScript(source: script, injectionTime: .atDocumentStart,
                                 forMainFrameOnly: true))
            }
            pendingSnapEELStorage = nil
        }

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = provider.identifier != "instagram"
        webView.translatesAutoresizingMaskIntoConstraints = false
        if shouldUseSafariMacOS26 {
            webView.scrollView.contentInsetAdjustmentBehavior = .never
        }

        if shouldUseSafariMacOS26 {
            webView.customUserAgent = safariMacOS26UserAgent
        } else if let customUserAgent = customWebKitUserAgent {
            webView.customUserAgent = customUserAgent
        } else if webKitUserAgentPreference == nil,
                  provider.identifier != "instagram",
                  let importedUserAgent = importedUserAgent,
                  !importedUserAgent.isEmpty {
            webView.customUserAgent = importedUserAgent
        }

        self.webView = webView
        if shouldUseSafariMacOS26 {
            // Use a fixed UIKit surface with adjustable zoom and panning.
            let host = UIScrollView()
            host.contentInsetAdjustmentBehavior = .never
            host.isDirectionalLockEnabled = true
            host.delaysContentTouches = false
            host.alwaysBounceVertical = false
            host.alwaysBounceHorizontal = true
            host.showsHorizontalScrollIndicator = true
            host.showsVerticalScrollIndicator = false
            host.backgroundColor = .systemBackground
            host.clipsToBounds = true
            host.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(host)
            NSLayoutConstraint.activate([
                host.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
                host.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                host.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                host.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor)
            ])

            let canvas = UIView(frame: CGRect(x: 0, y: 0, width: 1280, height: 900))
            canvas.backgroundColor = .systemBackground
            canvas.layer.anchorPoint = CGPoint(x: 0, y: 0)
            canvas.layer.position = CGPoint(x: 0, y: 0)
            host.addSubview(canvas)
            canvas.addSubview(webView)
            NSLayoutConstraint.activate([
                webView.topAnchor.constraint(equalTo: canvas.topAnchor),
                webView.leadingAnchor.constraint(equalTo: canvas.leadingAnchor),
                webView.trailingAnchor.constraint(equalTo: canvas.trailingAnchor),
                webView.bottomAnchor.constraint(equalTo: canvas.bottomAnchor)
            ])
            safariDesktopHost = host
            safariDesktopCanvas = canvas
            view.setNeedsLayout()
            view.layoutIfNeeded()
            updateSafariDesktopCanvas()
        } else {
            view.addSubview(webView)
            NSLayoutConstraint.activate([
                webView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
                webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                webView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                webView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor)
            ])
        }

        if restorePersistedSession,
           let saved = LegacyRelaySessionStore.load(provider: provider.identifier) {
            if webKitUserAgentPreference == nil && provider.identifier != "instagram" {
                importedUserAgent = saved.observedUserAgent
                if let userAgent = saved.observedUserAgent,
                   !userAgent.isEmpty {
                    webView.customUserAgent = userAgent
                }
            } else if shouldUseSafariMacOS26 {
                importedUserAgent = safariMacOS26UserAgent
                webView.customUserAgent = safariMacOS26UserAgent
            } else if let customUserAgent = customWebKitUserAgent {
                importedUserAgent = customUserAgent
                webView.customUserAgent = customUserAgent
            } else {
                importedUserAgent = nil
                webView.customUserAgent = nil
            }
            installCookies(saved.cookies) { [weak self] _ in
                self?.loadLogin()
            }
        } else {
            loadLogin()
        }
    }

    private func loadLogin() {
        webView.load(URLRequest(url: provider.loginURL))
    }

    private var allowsCookieExport: Bool {
        #if LEGACYRELAY_WEBKIT_ONLY
        return RelayProvider.builtIns.contains { $0.identifier == provider.identifier }
        #else
        return true
        #endif
    }

    @objc private func moreTapped() {
        let sheet = UIAlertController(title: provider.title, message: webKitUserAgentTitle, preferredStyle: .actionSheet)

        if allowsCookieExport {
            sheet.addAction(UIAlertAction(title: "Export Session", style: .default) { [weak self] _ in
                self?.exportSession()
            })
            sheet.addAction(UIAlertAction(title: "Send to Device", style: .default) { [weak self] _ in
                self?.exportSession(sendToDevice: true)
            })
        }
        sheet.addAction(UIAlertAction(title: "Import Session", style: .default) { [weak self] _ in
            self?.importSessionPicker()
        })
        sheet.addAction(UIAlertAction(title: "User-Agent…", style: .default) { [weak self] _ in
            self?.showWebKitUserAgentPicker()
        })
        if shouldUseSafariMacOS26 {
            sheet.addAction(UIAlertAction(title: "Desktop Zoom…", style: .default) { [weak self] _ in
                self?.showDesktopZoomPicker()
            })
        }
        sheet.addAction(UIAlertAction(title: "Reload Login Page", style: .default) { [weak self] _ in
            self?.loadLogin()
        })
        sheet.addAction(UIAlertAction(title: "Clear Session", style: .destructive) { [weak self] _ in
            self?.confirmClearSession()
        })
        sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel))

        if let popover = sheet.popoverPresentationController {
            popover.barButtonItem = navigationItem.rightBarButtonItem
        }
        present(sheet, animated: true)
    }

    private var webKitUserAgentPreferenceKey: String {
        return "LegacyRelay.WebKit.UserAgent." + provider.identifier
    }

    private var customUserAgentKey: String {
        return "LegacyRelay.WebKit.CustomUserAgent." + provider.identifier
    }

    // Explicit choice, or the default of a desktop-only site such as Snapchat Web.
    // Unknown values, including the removed Chrome preset, fall back to the default.
    private var webKitUserAgentPreference: String? {
        let stored = UserDefaults.standard.string(forKey: webKitUserAgentPreferenceKey)
        if stored == "native" || stored == "safari-macos26" { return stored }
        if stored == "custom", savedCustomUserAgent != nil { return stored }
        return provider.browserProfile == .desktop ? "safari-macos26" : nil
    }

    private var savedCustomUserAgent: String? {
        return Self.validUserAgent(
            UserDefaults.standard.string(forKey: customUserAgentKey) ?? "")
    }

    private var customWebKitUserAgent: String? {
        return webKitUserAgentPreference == "custom" ? savedCustomUserAgent : nil
    }

    private var webKitUserAgentTitle: String {
        if shouldUseSafariMacOS26 { return "Safari macOS 26 (Desktop)" }
        if let custom = customWebKitUserAgent { return custom }
        if let session = webView?.customUserAgent, !session.isEmpty { return session }
        return "Native WebKit"
    }

    // Single-line printable ASCII only: the value becomes an HTTP header.
    private static func validUserAgent(_ text: String) -> String? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.utf8.count <= 512,
              value.utf8.allSatisfy({ $0 >= 0x20 && $0 <= 0x7e }) else { return nil }
        return value
    }

    private var shouldUseSafariMacOS26: Bool {
        return webKitUserAgentPreference == "safari-macos26"
    }

    private func showDesktopZoomPicker() {
        guard shouldUseSafariMacOS26 else { return }
        let sheet = UIAlertController(title: "Desktop Zoom", message: "Desktop canvas 1280 × 900",
                                      preferredStyle: .actionSheet)
        let choices = [("Fit Height (default)", "fit-height"),
                       ("Fit Width", "fit-width"),
                       ("100% Desktop Size", "actual-size")]
        for (title, value) in choices {
            sheet.addAction(UIAlertAction(title: title, style: .default) { [weak self] _ in
                guard let self = self else { return }
                UserDefaults.standard.set(value, forKey: self.desktopZoomPreferenceKey)
                self.updateSafariDesktopCanvas()
            })
        }
        sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        if let popover = sheet.popoverPresentationController {
            popover.barButtonItem = navigationItem.rightBarButtonItem
        }
        present(sheet, animated: true)
    }

    private func showWebKitUserAgentPicker() {
        let sheet = UIAlertController(
            title: "User-Agent",
            message: webKitUserAgentTitle,
            preferredStyle: .actionSheet
        )

        sheet.addAction(UIAlertAction(
            title: "Native WebKit",
            style: .default
        ) { [weak self] _ in
            self?.setWebKitUserAgentPreference("native")
        })

        sheet.addAction(UIAlertAction(
            title: "Safari macOS 26 (Desktop)",
            style: .default
        ) { [weak self] _ in
            self?.setWebKitUserAgentPreference("safari-macos26")
        })

        sheet.addAction(UIAlertAction(
            title: "Custom…",
            style: .default
        ) { [weak self] _ in
            self?.showCustomUserAgentEditor()
        })

        sheet.addAction(UIAlertAction(
            title: "Cancel",
            style: .cancel
        ))

        if let popover = sheet.popoverPresentationController {
            popover.barButtonItem = navigationItem.rightBarButtonItem
        }

        present(sheet, animated: true)
    }

    private func showCustomUserAgentEditor(draft: String? = nil) {
        let alert = UIAlertController(
            title: "Custom User-Agent",
            message: "Used only by this bookmark. Some websites may stop working or ask you to log in again.",
            preferredStyle: .alert
        )
        let initial = draft ?? savedCustomUserAgent ?? webView?.customUserAgent
        alert.addTextField { field in
            field.placeholder = "Mozilla/5.0 …"
            field.text = initial
            field.clearButtonMode = .whileEditing
            field.autocapitalizationType = .none
            field.autocorrectionType = .no
            field.spellCheckingType = .no
            field.smartQuotesType = .no
            field.smartDashesType = .no
            field.keyboardType = .asciiCapable
        }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Save", style: .default) { [weak self, weak alert] _ in
            guard let self = self else { return }
            let text = alert?.textFields?.first?.text ?? ""
            guard let value = Self.validUserAgent(text) else {
                self.showInvalidUserAgent(draft: text)
                return
            }
            UserDefaults.standard.set(value, forKey: self.customUserAgentKey)
            self.setWebKitUserAgentPreference("custom")
        })
        present(alert, animated: true)
    }

    private func showInvalidUserAgent(draft: String) {
        let alert = UIAlertController(
            title: "Invalid User-Agent",
            message: "Enter one line of up to 512 standard characters, without accents or emoji.",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Edit", style: .default) { [weak self] _ in
            self?.showCustomUserAgentEditor(draft: draft)
        })
        present(alert, animated: true)
    }

    private func setWebKitUserAgentPreference(_ value: String) {
        UserDefaults.standard.set(
            value,
            forKey: webKitUserAgentPreferenceKey
        )
        UserDefaults.standard.synchronize()

        importedUserAgent = nil
        rebuildWebView(restorePersistedSession: true)
    }

    private func confirmClearSession() {
        let alert = UIAlertController(
            title: "Clear \(provider.title)?",
            message: shouldUseSafariMacOS26 ? "Clears this bookmark session and saved website data for its domain. Other bookmarks on that domain may be affected." : "Only this provider's LegacyRelay session will be removed.",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Clear", style: .destructive) { [weak self] _ in
            guard let self = self else { return }
            LegacyRelaySessionStore.clear(provider: self.provider.identifier)
            self.importedUserAgent = nil
            if self.provider.identifier == "instagram" {
                let store = WKWebsiteDataStore.default()
                let types = WKWebsiteDataStore.allWebsiteDataTypes()
                store.fetchDataRecords(ofTypes: types) { [weak self] records in
                    let instagramRecords = records.filter { record in
                        let domain = record.displayName.lowercased()
                        return domain == "instagram.com" || domain.hasSuffix(".instagram.com")
                    }
                    store.removeData(ofTypes: types, for: instagramRecords) { [weak self] in
                        DispatchQueue.main.async {
                            self?.rebuildWebView(restorePersistedSession: false)
                        }
                    }
                }
            } else if self.provider.identifier == "snapchat" {
                let store = self.desktopSafariStore()
                let types = WKWebsiteDataStore.allWebsiteDataTypes()
                store.fetchDataRecords(ofTypes: types) { [weak self] records in
                    let snapchatRecords = records.filter { record in
                        let domain = record.displayName.lowercased()
                        return domain == "snapchat.com" || domain.hasSuffix(".snapchat.com") ||
                               domain == "snapkit.com" || domain.hasSuffix(".snapkit.com")
                    }
                    store.removeData(ofTypes: types, for: snapchatRecords) { [weak self] in
                        DispatchQueue.main.async {
                            self?.rebuildWebView(restorePersistedSession: false)
                        }
                    }
                }
            } else if self.shouldUseSafariMacOS26 {
                let store = self.desktopSafariStore()
                let types = WKWebsiteDataStore.allWebsiteDataTypes()
                let originalHost = self.provider.loginURL.host?.lowercased() ?? ""
                let siteHost = originalHost.hasPrefix("www.")
                    ? String(originalHost.dropFirst(4)) : originalHost
                guard !siteHost.isEmpty else {
                    self.rebuildWebView(restorePersistedSession: false)
                    return
                }
                store.fetchDataRecords(ofTypes: types) { [weak self] records in
                    let siteRecords = records.filter { record in
                        let domain = record.displayName.lowercased()
                        return domain == siteHost || domain.hasSuffix("." + siteHost)
                    }
                    store.removeData(ofTypes: types, for: siteRecords) { [weak self] in
                        DispatchQueue.main.async {
                            self?.rebuildWebView(restorePersistedSession: false)
                        }
                    }
                }
            } else {
                self.rebuildWebView(restorePersistedSession: false)
            }
        })
        present(alert, animated: true)
    }

    private func importSessionPicker() {
        let picker = UIDocumentPickerViewController(documentTypes: ["public.data"], in: .import)
        picker.delegate = self
        picker.allowsMultipleSelection = false
        present(picker, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { return }
        importSession(from: url)
    }

    private func importSession(from url: URL) {
        do {
            #if !LEGACYRELAY_WEBKIT_ONLY
            if provider.identifier == "snapchat" {
                let reader = try FileHandle(forReadingFrom: url)
                let signature = reader.readData(ofLength: 29)
                reader.closeFile()
                if signature == Data("LEGACYRELAY_GECKO_SESSION_V1\n".utf8) {
                    try LegacyRelayGeckoSessionArchive.stageImport(
                        archiveURL: url, providerIdentifier: provider.identifier
                    )
                    showMessage(title: "Session Imported", message: "Close and reopen LegacyRelay to activate the Gecko profile.")
                    return
                }
            }
            #endif
            let data = try Data(contentsOf: url)
            guard data.count <= 8 * 1024 * 1024 + 4197 else {
                showMessage(title: "Import Failed", message: "The session file is too large.")
                return
            }
            if LegacyRelayProtectedSession.isProtected(data) {
                LegacyRelayProtectedSession.unlock(data, for: provider, from: self) { [weak self] payload in
                    self?.importSessionData(payload, authenticatedV2: true)
                }
            } else {
                let alert = UIAlertController(title: "Unprotected Session",
                                              message: "This older session file is not encrypted. Import it only if you trust its source.",
                                              preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
                alert.addAction(UIAlertAction(title: "Import", style: .default) { [weak self] _ in
                    self?.importSessionData(data, authenticatedV2: false)
                })
                present(alert, animated: true)
            }
        } catch {
            showMessage(title: "Import Failed", message: error.localizedDescription)
        }
    }

    private func importSessionData(_ data: Data, authenticatedV2: Bool) {
        guard !data.isEmpty, data.count <= 8 * 1024 * 1024 else {
            showMessage(title: "Import Failed", message: "Invalid session size.")
            return
        }
            if let generic = try? JSONDecoder().decode(LegacyRelayExportedSession.self, from: data),
               generic.format == "legacyrelay-session-v1",
               generic.version == 1 {
                guard generic.provider == provider.identifier ||
                      (authenticatedV2 && provider.identifier.hasPrefix("saved-")) else {
                    showMessage(
                        title: "Wrong Provider",
                        message: "This session belongs to \(generic.providerTitle), not \(provider.title)."
                    )
                    return
                }
                let host = provider.loginURL.host?.lowercased() ?? ""
                guard !host.isEmpty, !generic.cookies.isEmpty,
                      generic.cookies.count <= 5000,
                      generic.cookies.allSatisfy({ cookie in
                          let domain = cookie.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
                          // Match the exact Snapchat cookie domain policy used on export.
                          let matchesSite: Bool
                          if LegacyRelaySnapEELStorage.applies(to: provider) {
                              matchesSite = domain == "snapchat.com" || domain.hasSuffix(".snapchat.com") ||
                                            domain == "snapkit.com" || domain.hasSuffix(".snapkit.com")
                          } else {
                              matchesSite = host == domain || host.hasSuffix("." + domain)
                          }
                          return domain.split(separator: ".").count >= 2 &&
                                 matchesSite &&
                                 !cookie.name.isEmpty && cookie.name.count <= 1024 &&
                                 cookie.value.count <= 65536 &&
                                 !cookie.name.contains("\n") && !cookie.name.contains(";")
                      }) else {
                    showMessage(title: "Import Failed", message: "Session cookies do not match this website.")
                    return
                }
                if LegacyRelaySnapEELStorage.applies(to: provider) {
                    do {
                        let records = try LegacyRelaySnapEELStorage.validate(generic.eelStorage ?? [:])
                        guard authenticatedV2 || records.isEmpty else {
                            showMessage(title: "Import Failed", message: "This Snapchat session requires an encrypted session file.")
                            return
                        }
                        pendingSnapEELStorage = records
                    } catch {
                        showMessage(title: "Import Failed", message: "The Snapchat session contains invalid data.")
                        return
                    }
                }
                importedUserAgent = generic.profile.userAgent.isEmpty ? nil : generic.profile.userAgent
                let persisted = LegacyRelayPersistedSession(
                    version: 1,
                    provider: provider.identifier,
                    browserProfile: generic.browserProfile,
                    observedUserAgent: generic.profile.userAgent,
                    cookies: generic.cookies
                )
                LegacyRelaySessionStore.save(persisted)
                rebuildWebView(restorePersistedSession: true)
                return
            }

            if provider.identifier == "instagram",
               let magnistra = try? JSONDecoder().decode(LegacyMagnistraSession.self, from: data),
               magnistra.format == "magnistra-session-v1",
               magnistra.version == 1 {
                importedUserAgent = magnistra.profile.userAgent
                let persisted = LegacyRelayPersistedSession(
                    version: 1,
                    provider: provider.identifier,
                    browserProfile: provider.browserProfile.rawValue,
                    observedUserAgent: magnistra.profile.userAgent,
                    cookies: magnistra.cookies
                )
                LegacyRelaySessionStore.save(persisted)
                rebuildWebView(restorePersistedSession: true)
                return
            }

            showMessage(title: "Import Failed", message: "The selected file is not a valid session for this provider.")
    }

    private func exportSession(sendToDevice: Bool = false) {
        guard allowsCookieExport else { return }
        readObservedBrowserState { [weak self] userAgent, language in
            guard let self = self else { return }
            self.readCookies { [weak self] cookies in
                guard let self = self else { return }
                guard cookies.contains(where: self.relevantCookie) else {
                    self.showMessage(
                        title: "No Session",
                        message: "No cookies are available for \(self.provider.title). Log in first."
                    )
                    return
                }

                let encoded = cookies.filter(self.relevantCookie).map(self.encodeCookie)
                let profileType: String
                if self.provider.identifier == "instagram" {
                    profileType = "native"
                } else {
                    profileType = self.provider.browserProfile.rawValue
                }
                let profile = RelaySessionProfile(
                    type: profileType,
                    userAgent: userAgent,
                    pageLanguage: language
                )

                if self.provider.identifier == "instagram" {
                    let document = LegacyMagnistraSession(
                        format: "magnistra-session-v1",
                        version: 1,
                        exportedAt: ISO8601DateFormatter().string(from: Date()),
                        profile: profile,
                        cookies: encoded
                    )
                    self.writeAndShare(
                        document,
                        fileName: "MagnistraSession.mgsession", sendToDevice: sendToDevice
                    )
                } else {
                    let isSnap = LegacyRelaySnapEELStorage.applies(to: self.provider)
                    let share: ([String: String]?) -> Void = { eelStorage in
                        var document = LegacyRelayExportedSession(
                            format: "legacyrelay-session-v1", version: 1,
                            exportedAt: ISO8601DateFormatter().string(from: Date()),
                            provider: isSnap ? "snapchat" : self.provider.identifier,
                            providerTitle: isSnap ? "Snapchat" : self.provider.title,
                            browserProfile: self.provider.browserProfile.rawValue,
                            profile: profile, cookies: encoded)
                        document.eelStorage = eelStorage
                        self.writeAndShare(document,
                            fileName: isSnap ? "snapchat.mgsession" : "custom.mgsession",
                            sendToDevice: sendToDevice)
                    }
                    if isSnap {
                        self.readSnapEELStorage { result in
                            switch result {
                            case .success(let records): share(records)
                            case .failure:
                                self.showMessage(title: "Export Failed",
                                    message: "Could not access Snapchat session data. Reload Snapchat Web and try again.")
                            }
                        }
                    } else { share(nil) }
                }
            }
        }
    }

    private func readSnapEELStorage(
        completion: @escaping (Result<[String: String], Error>) -> Void
    ) {
        // Snapchat Web's authenticated application may run on www.snapchat.com/web.
        let snapHost = webView.url?.host?.lowercased()
        guard webView.url?.scheme?.lowercased() == "https",
              (snapHost == "web.snapchat.com" || snapHost == "www.snapchat.com") else {
            completion(.failure(NSError(domain: "LegacyRelay.SnapEEL", code: 2)))
            return
        }
        webView.evaluateJavaScript(LegacyRelaySnapEELStorage.readScript) { value, error in
            do {
                if let error = error { throw error }
                completion(.success(try LegacyRelaySnapEELStorage.decodeReadResult(value)))
            } catch { completion(.failure(error)) }
        }
    }

    private func writeAndShare<T: Encodable>(_ document: T, fileName: String,
                                              sendToDevice: Bool = false) {
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let data = try encoder.encode(document)
            if sendToDevice {
                LegacyRelayProtectedSession.exportForTransfer(data, for: provider,
                    fileName: fileName, from: self) { [weak self] url in
                    guard let self = self else {
                        LegacyRelayProtectedSession.cleanupTransferFile(url)
                        return
                    }
                    LegacyRelayMGXTransferViewController.showOptions(from: self,
                        anchor: self.navigationItem.rightBarButtonItem, fileURL: url)
                }
            } else {
                LegacyRelayProtectedSession.export(data, for: provider, fileName: fileName, from: self)
            }
        } catch {
            showMessage(title: "Export Failed", message: error.localizedDescription)
        }
    }

    private func persistCurrentCookies() {
        // App-Bound restricts WKHTTPCookieStore for custom non-App-Bound WebViews.
        // Do not replace a previously saved session with an inaccessible empty cookie list.
        guard allowsCookieExport else { return }
        readCookies { [weak self] cookies in
            guard let self = self else { return }
            let encoded = cookies.filter(self.relevantCookie).map(self.encodeCookie)
            self.readObservedBrowserState { [weak self] userAgent, _ in
                guard let self = self else { return }
                LegacyRelaySessionStore.save(
                    LegacyRelayPersistedSession(
                        version: 1,
                        provider: self.provider.identifier,
                        browserProfile: self.provider.browserProfile.rawValue,
                        observedUserAgent: userAgent,
                        cookies: encoded
                    )
                )
            }
        }
    }

    private func readCookies(completion: @escaping ([HTTPCookie]) -> Void) {
        webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { cookies in
            DispatchQueue.main.async {
                completion(cookies)
            }
        }
    }

    private func installCookies(_ cookies: [RelaySessionCookie], completion: @escaping (Int) -> Void) {
        guard !cookies.isEmpty else {
            completion(0)
            return
        }

        let store = webView.configuration.websiteDataStore.httpCookieStore
        let group = DispatchGroup()
        let lock = NSLock()
        var installed = 0

        for cookie in cookies {
            guard let native = makeCookie(from: cookie) else { continue }
            group.enter()
            store.setCookie(native) {
                lock.lock()
                installed += 1
                lock.unlock()
                group.leave()
            }
        }

        group.notify(queue: .main) {
            completion(installed)
        }
    }

    private func readObservedBrowserState(completion: @escaping (String, String?) -> Void) {
        let browser = webView!
        let script = "JSON.stringify({userAgent: navigator.userAgent, language: navigator.language})"
        browser.evaluateJavaScript(script) { value, _ in
            var language: String?
            if let raw = value as? String, let data = raw.data(using: .utf8),
               let decoded = try? JSONSerialization.jsonObject(with: data, options: []),
               let state = decoded as? [String: Any] {
                language = state["language"] as? String
                if let observed = state["userAgent"] as? String,
                   !observed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    completion(observed, language)
                    return
                }
            }
            browser.evaluateJavaScript("typeof navigator.userAgent === 'string' ? navigator.userAgent : ''") { value, _ in
                if let observed = value as? String,
                   !observed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    completion(observed, language)
                    return
                }
                // This is the identity already applied to this exact WKWebView,
                // not a fabricated replacement or a UA from another bookmark.
                completion(browser.customUserAgent ?? "", language)
            }
        }
    }

    private func relevantCookie(_ cookie: HTTPCookie) -> Bool {
        let domain = cookie.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        if LegacyRelaySnapEELStorage.applies(to: provider) {
            return domain == "snapchat.com" || domain.hasSuffix(".snapchat.com") ||
                   domain == "snapkit.com" || domain.hasSuffix(".snapkit.com")
        }
        let host = provider.loginURL.host?.lowercased() ?? ""
        return !host.isEmpty && (domain == host || host.hasSuffix("." + domain))
    }

    private func encodeCookie(_ cookie: HTTPCookie) -> RelaySessionCookie {
        let httpOnlyKey = HTTPCookiePropertyKey(rawValue: "HttpOnly")
        let httpOnly = cookie.properties?[httpOnlyKey] != nil
        return RelaySessionCookie(
            name: cookie.name,
            value: cookie.value,
            domain: cookie.domain,
            path: cookie.path,
            secure: cookie.isSecure,
            httpOnly: httpOnly,
            sessionOnly: cookie.isSessionOnly,
            expires: cookie.expiresDate?.timeIntervalSince1970
        )
    }

    private func makeCookie(from cookie: RelaySessionCookie) -> HTTPCookie? {
        var properties: [HTTPCookiePropertyKey: Any] = [
            .name: cookie.name,
            .value: cookie.value,
            .domain: cookie.domain,
            .path: cookie.path
        ]
        if cookie.secure {
            properties[.secure] = "TRUE"
        }
        if cookie.httpOnly {
            properties[HTTPCookiePropertyKey(rawValue: "HttpOnly")] = "TRUE"
        }
        if let expires = cookie.expires, !cookie.sessionOnly {
            properties[.expires] = Date(timeIntervalSince1970: expires)
        }
        return HTTPCookie(properties: properties)
    }

    

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        persistCurrentCookies()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if provider.identifier == "instagram" {
            let issue = error as NSError
            NSLog("LegacyRelay Instagram WK: provisional navigation failed domain=%@ code=%ld host=%@",
                  issue.domain, issue.code, webView.url?.host ?? "unknown")
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if provider.identifier == "instagram" {
            let issue = error as NSError
            NSLog("LegacyRelay Instagram WK: navigation failed domain=%@ code=%ld host=%@",
                  issue.domain, issue.code, webView.url?.host ?? "unknown")
        }
    }

    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if navigationAction.targetFrame == nil {
            webView.load(navigationAction.request)
        }
        return nil
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        guard let url = navigationAction.request.url,
              let scheme = url.scheme?.lowercased() else {
            decisionHandler(.allow)
            return
        }

        if scheme == "http" || scheme == "https" || scheme == "about" || scheme == "data" || scheme == "blob" {
            decisionHandler(.allow)
            return
        }

        if UIApplication.shared.canOpenURL(url) {
            UIApplication.shared.open(url, options: [:], completionHandler: nil)
            decisionHandler(.cancel)
        } else {
            decisionHandler(.allow)
        }
    }

    private func showMessage(title: String, message: String) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }

    

    // WKWebView still runs iOS WebKit, not actual macOS Safari.
    private static let safariMacOS26CompatibilityJavaScript = #"""
    (function () {
      var ua = 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.2 Safari/605.1.15';
      function override(name, value) {
        try {
          Object.defineProperty(navigator, name, {
            configurable: true, get: function () { return value; }
          });
        } catch (_) {}
      }
      override('userAgent', ua);
      override('appVersion', ua.replace(/^Mozilla\//, ''));
      override('platform', 'MacIntel');
      override('vendor', 'Apple Computer, Inc.');
      override('maxTouchPoints', 0);


      // Keep DOM-facing desktop metrics coherent with the configured canvas.
      // These are JavaScript getters, not a claim of native WebKit equivalence.
      (function () {
        var width = 1280, height = 900;
        function getter(target, name, value) {
          if (!target) return false;
          try {
            Object.defineProperty(target, name, {
              configurable: true, enumerable: true,
              get: function () { return value; }
            });
            return target[name] === value;
          } catch (_) { return false; }
        }
        var metrics = {width: width, height: height,
                       availWidth: width, availHeight: height};
        var scr = window.screen;
        Object.keys(metrics).forEach(function (name) {
          if (!getter(scr, name, metrics[name])) {
            getter(Object.getPrototypeOf(scr), name, metrics[name]);
          }
        });
        getter(window, 'outerWidth', width);
        getter(window, 'outerHeight', height);

        // Mac has no native touchscreen. Remove exposed constructor bindings
        // where WebKit permits it, without blocking actual input events.
        function removeConfigurable(target, name) {
          try {
            var d = target && Object.getOwnPropertyDescriptor(target, name);
            if (d && d.configurable) delete target[name];
          } catch (_) {}
        }
        ['Touch', 'TouchEvent', 'TouchList'].forEach(function (name) {
          removeConfigurable(window, name);
          removeConfigurable(Object.getPrototypeOf(window), name);
        });
        removeConfigurable(window, 'ontouchstart');
        removeConfigurable(Object.getPrototypeOf(window), 'ontouchstart');
      })();

      // R6/R7 proved the login requires a desktop layout on this iPhone.
      // Bootstrap once without resetting Snapchat's own DOM throughout load.
      if (window.top === window) {
        var desktopWidth = 'width=1280';
        var observer = null;
        function setDesktopViewport() {
          var head = document.head;
          if (!head) return false;
          var meta = head.querySelector('meta[name="viewport"]');
          if (!meta) {
            meta = document.createElement('meta');
            meta.setAttribute('name', 'viewport');
            head.insertBefore(meta, head.firstChild);
          }
          if (meta.getAttribute('content') !== desktopWidth) {
            meta.setAttribute('content', desktopWidth);
          }
          if (observer) { observer.disconnect(); observer = null; }
          return true;
        }
        if (!setDesktopViewport() && typeof MutationObserver !== 'undefined') {
          observer = new MutationObserver(function () { setDesktopViewport(); });
          observer.observe(document.documentElement || document, { childList: true, subtree: true });
        }
        document.addEventListener('DOMContentLoaded', function () {
          setDesktopViewport();
          if (observer) { observer.disconnect(); observer = null; }
        }, { once: true });
      }
    })();
    """#


}

private extension UINavigationController {
    func legacyRelayPushProviderIfSafe(_ controller: UIViewController, animated: Bool) {
        guard Thread.isMainThread,
              transitionCoordinator == nil,
              topViewController !== controller,
              !viewControllers.contains(where: { $0 === controller }) else { return }
        pushViewController(controller, animated: animated)
    }
}
