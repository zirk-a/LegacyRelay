import Foundation
import UIKit
import GeckoView






final class LegacyRelayGeckoAddonPopupViewController: UIViewController {
    private let popupURL: String
    private let onDismiss: () -> Void
    private let geckoView = GeckoView(frame: .zero)
    private let popupSession: GeckoSession

    init(
        url: String,
        onDismiss: @escaping () -> Void
    ) {
        self.popupURL = url
        self.onDismiss = onDismiss

        
        
        let mode = WebsiteModeSetting(
            userAgentOverride: nil,
            platformOverride: nil,
            appVersionOverride: nil,
            oscpuOverride: nil,
            buildIDOverride: nil,
            userAgentMode: 0,
            viewportMode: 0
        )

        let settings = GeckoSessionSettings(
            websiteMode: mode,
            pageZoom: .default,
            language: .default
        )

        self.popupSession = GeckoSession(
            settings: settings,
            isPrivateMode: false,
            isAddonPopup: true
        )

        super.init(
            nibName: nil,
            bundle: nil
        )
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        title = "User-Agent Switcher"
        view.backgroundColor = .systemBackground

        navigationItem.rightBarButtonItem = UIBarButtonItem(
            barButtonSystemItem: .done,
            target: self,
            action: #selector(doneTapped)
        )

        geckoView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(geckoView)

        NSLayoutConstraint.activate([
            geckoView.topAnchor.constraint(
                equalTo: view.safeAreaLayoutGuide.topAnchor
            ),
            geckoView.leadingAnchor.constraint(
                equalTo: view.leadingAnchor
            ),
            geckoView.trailingAnchor.constraint(
                equalTo: view.trailingAnchor
            ),
            geckoView.bottomAnchor.constraint(
                equalTo: view.safeAreaLayoutGuide.bottomAnchor
            )
        ])

        popupSession.open()
        popupSession.setActive(true)
        popupSession.setFocused(true)
        geckoView.session = popupSession
        popupSession.load(popupURL)
    }

    @objc private func doneTapped() {
        dismiss(
            animated: true,
            completion: onDismiss
        )
    }
}

// Reports a page process closed by iOS or by a crash. Held by its controller.
private final class LegacyRelayGeckoContentObserver: ContentDelegate {
    weak var owner: LegacyRelayGeckoViewController?

    func onCrash(session: GeckoSession) {
        owner?.contentProcessEnded(session, reason: "crash")
    }

    func onKill(session: GeckoSession) {
        owner?.contentProcessEnded(session, reason: "closed by iOS")
    }
}

final class LegacyRelayGeckoViewController: UIViewController, UIDocumentPickerDelegate, AddonMessageDelegate {

    private let cookieSessionBridgeID =
        "legacyrelay-cookie-session-v4@local"
    private let cookieSessionBridgeNativeApp =
        "legacyrelay_cookie_session"
    private var cookieSessionPendingAction: String?
    private var cookieSessionPendingCookies: [[String: Any]]?
    private var cookieSessionPendingEELStorage: [String: String]?




    private let provider: RelayProvider
    private let geckoView = GeckoView(frame: .zero)
    private var session: GeckoSession
    private let contentObserver = LegacyRelayGeckoContentObserver()
    private var contentProcessLost = false
    private var recentRecoveries: [Date] = []
    private var backgroundedAt: Date?

    private var userAgentSwitcherAddon: Addon?
    private var addonInstallInFlight = false
    private var initialAddonAttemptCompleted = false
    private var addonCheckSequence = 0
    private var addonCheckSkippedByUser = false
    private var addonRefreshPending = false
    private var addonCooldownPending = false
    private var initialProviderLoaded = false
    private var initialProviderNavigationRequested = false
    private var initialJITObserver: NSObjectProtocol?
    private var geckoDidStart = false
    private var geckoResetInFlight = false
    private var clearGeneration = 0
    private var addonPopupPending = false
    private var skipJITForThisLaunch = false
    private var jitFailurePromptShown = false
    private var jitGeneration = 0
    private var tabStartupGeneration = 0
    private let startupPanel = UIView()
    private let startupSpinner = UIActivityIndicatorView(style: .large)
    private let startupLabel = UILabel()
    private let skipAddonCheckButton = UIButton(type: .system)


    private enum LegacyRelayImportPurpose {
        case session
        case pairingFile
    }

    private var importPurpose: LegacyRelayImportPurpose = .session

    private let userAgentSwitcherID = "user-agent-switcher@ninetailed.ninja"

    private func bundledUserAgentSwitcherURL() throws -> URL {
        guard let url = Bundle.main.url(
            forResource: "uaswitcher-1.4.102",
            withExtension: "xpi"
        ) else {
            throw NSError(
                domain: "LegacyRelay.Addons",
                code: 404,
                userInfo: [NSLocalizedDescriptionKey: "Bundled User-Agent Switcher XPI is missing."]
            )
        }
        return url
    }

    private static func makeContentSession() -> GeckoSession {
        
        
        let reynardDefaultMode = WebsiteModeSetting(
            userAgentOverride: nil,
            platformOverride: nil,
            appVersionOverride: nil,
            oscpuOverride: nil,
            buildIDOverride: nil,
            userAgentMode: 1,
            viewportMode: 1
        )

        let settings = GeckoSessionSettings(
            websiteMode: reynardDefaultMode,
            pageZoom: .default,
            language: .default
        )

        return GeckoSession(
            settings: settings,
            isPrivateMode: false,
            isAddonPopup: false
        )
    }

    init(provider: RelayProvider) {
        self.provider = provider
        self.session = Self.makeContentSession()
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

        if let menuButton = navigationItem.rightBarButtonItem {
            let initializeButton = UIBarButtonItem(
                barButtonSystemItem: .refresh,
                target: self,
                action: #selector(initializeBrowserPreservingSession)
            )
            initializeButton.accessibilityLabel = "Initialize Browser"
            navigationItem.rightBarButtonItems = [menuButton, initializeButton]
        }

        geckoView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(geckoView)

        NSLayoutConstraint.activate([
            geckoView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            geckoView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            geckoView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            geckoView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor)
        ])

        configureStartupPanel()
        updateStartup("Starting Gecko…")
        LegacyRelayGeckoAddonManager.shared.activate()
        initialAddonAttemptCompleted = false

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(applicationDidBecomeActive),
            name: UIApplication.didBecomeActiveNotification,
            object: nil
        )

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(applicationWillResignActive),
            name: UIApplication.willResignActiveNotification,
            object: nil
        )

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(applicationDidEnterBackground),
            name: UIApplication.didEnterBackgroundNotification,
            object: nil
        )

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(applicationWillEnterForeground),
            name: UIApplication.willEnterForegroundNotification,
            object: nil
        )

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(userAgentApplyFinished),
            name: LegacyRelayUAApplyGate.didFinish,
            object: nil
        )

        initialJITObserver = NotificationCenter.default.addObserver(
            forName: LegacyRelayJITStatus.notification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.handleJITUpdate()
        }

    }

    override func viewDidAppear(_ animated: Bool) {
        if provider.identifier.lowercased() == "snapchat",
           let notice = UserDefaults.standard.string(
                forKey: "LegacyRelay.Gecko.ImportNotice"
           ) {
            UserDefaults.standard.removeObject(
                forKey: "LegacyRelay.Gecko.ImportNotice"
            )
            showSessionNotice(notice)
        }

        super.viewDidAppear(animated)
        legacyRelayShowSnapImportResultOnce()

        if geckoDidStart {
            session.setActive(true)
            session.setFocused(true)
            session.setAddonTabActive(true)
            recoverContentProcessIfNeeded()
            if addonRefreshPending && !geckoResetInFlight && !LegacyRelayUAApplyGate.isApplying {
                addonRefreshPending = false
                recreateContentSession()
            }
        }
        DispatchQueue.main.async { [weak self] in
            self?.startGeckoAfterAppearance()
        }
    }

    private func startGeckoAfterAppearance() {
        guard !geckoDidStart, viewIfLoaded?.window != nil else { return }
        geckoDidStart = true
        NSLog("LegacyRelay Gecko startup: opening session")
        contentObserver.owner = self
        session.contentDelegate = contentObserver
        session.open()
        NSLog("LegacyRelay Gecko startup: session opened")
        geckoView.session = session
        session.setActive(true)
        session.setFocused(true)
        session.setAddonTabActive(true)
        session.load("about:blank")
        if LegacyRelayJITStatus.enabled {
            prepareJITAndAddons()
        } else {
            prepareUserAgentSwitcherThenLoadProvider()
        }
    }

    deinit {
        if let observer = initialJITObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        NotificationCenter.default.removeObserver(self)
        if geckoDidStart {
            session.setFocused(false)
            session.setActive(false)
            session.setAddonTabActive(false)
        }
    }

    @objc private func applicationDidBecomeActive() {
        LegacyRelayBackgroundKeeper.shared.end()
        guard viewIfLoaded?.window != nil, geckoDidStart else {
            return
        }

        session.setActive(true)
        session.setFocused(true)
        session.setAddonTabActive(true)
        recoverContentProcessIfNeeded()
    }

    // Still in the foreground here: the last moment when silent audio may start.
    // Gecko stays active, since Control Center or a banner also gets here.
    @objc private func applicationWillResignActive() {
        guard geckoDidStart, viewIfLoaded?.window != nil else { return }
        LegacyRelayBackgroundKeeper.shared.begin()
    }

    // iOS forbids drawing in the background, so Gecko must stop here.
    @objc private func applicationDidEnterBackground() {
        guard geckoDidStart else { return }
        backgroundedAt = Date()
        session.setFocused(false)
        session.setActive(false)
        LegacyRelayGeckoLog.write("background jit=" + LegacyRelayJITStatus.state)
    }

    @objc private func applicationWillEnterForeground() {
        guard geckoDidStart else { return }
        let seconds = backgroundedAt.map { Int(Date().timeIntervalSince($0)) } ?? -1
        backgroundedAt = nil
        LegacyRelayGeckoLog.write("foreground after=\(seconds)s jit="
            + LegacyRelayJITStatus.state + " pageLost=\(contentProcessLost)")
        guard viewIfLoaded?.window != nil else { return }
        session.setActive(true)
    }

    fileprivate func contentProcessEnded(_ ended: GeckoSession, reason: String) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.session === ended else { return }
            LegacyRelayGeckoLog.write("page process ended: " + reason)
            self.contentProcessLost = true
            self.recoverContentProcessIfNeeded()
        }
    }

    // A dead page stays black for ever: open a new one, keeping cookies and login.
    private func recoverContentProcessIfNeeded() {
        guard contentProcessLost, geckoDidStart, !geckoResetInFlight,
              initialProviderLoaded, viewIfLoaded?.window != nil,
              UIApplication.shared.applicationState == .active else { return }
        contentProcessLost = false
        recentRecoveries = recentRecoveries.filter { Date().timeIntervalSince($0) < 60 }
        guard recentRecoveries.count < 3 else {
            LegacyRelayGeckoLog.write("recovery stopped: too many failures")
            showSessionNotice("This page keeps closing. Tap the refresh button to try again.")
            return
        }
        recentRecoveries.append(Date())
        recreateContentSession()
        showSessionNotice("The page was closed and has been reopened.")
        LegacyRelayGeckoLog.write("page reopened")
    }

    private func configureStartupPanel() {
        startupPanel.translatesAutoresizingMaskIntoConstraints = false
        startupPanel.backgroundColor = .systemBackground
        startupLabel.translatesAutoresizingMaskIntoConstraints = false
        startupLabel.font = .systemFont(ofSize: 16, weight: .medium)
        startupLabel.textAlignment = .center
        startupLabel.numberOfLines = 0
        startupSpinner.translatesAutoresizingMaskIntoConstraints = false
        startupSpinner.startAnimating()
        startupPanel.addSubview(startupLabel)
        startupPanel.addSubview(startupSpinner)
        skipAddonCheckButton.translatesAutoresizingMaskIntoConstraints = false
        skipAddonCheckButton.setTitle("Continue without add-on", for: .normal)
        skipAddonCheckButton.isHidden = true
        skipAddonCheckButton.addTarget(self, action: #selector(skipAddonCheckTapped), for: .touchUpInside)
        startupPanel.addSubview(skipAddonCheckButton)
        view.addSubview(startupPanel)
        NSLayoutConstraint.activate([
            startupPanel.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            startupPanel.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            startupPanel.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            startupPanel.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            startupSpinner.centerXAnchor.constraint(equalTo: startupPanel.centerXAnchor),
            startupSpinner.centerYAnchor.constraint(equalTo: startupPanel.centerYAnchor, constant: -24),
            startupLabel.topAnchor.constraint(equalTo: startupSpinner.bottomAnchor, constant: 22),
            startupLabel.leadingAnchor.constraint(equalTo: startupPanel.leadingAnchor, constant: 18),
            startupLabel.trailingAnchor.constraint(equalTo: startupPanel.trailingAnchor, constant: -18),
            skipAddonCheckButton.centerXAnchor.constraint(equalTo: startupPanel.centerXAnchor),
            skipAddonCheckButton.topAnchor.constraint(equalTo: startupLabel.bottomAnchor, constant: 18),
            skipAddonCheckButton.leadingAnchor.constraint(greaterThanOrEqualTo: startupPanel.leadingAnchor, constant: 18),
            skipAddonCheckButton.trailingAnchor.constraint(lessThanOrEqualTo: startupPanel.trailingAnchor, constant: -18)
        ])
    }

    @objc private func skipAddonCheckTapped() {
        guard !skipAddonCheckButton.isHidden,
              !initialAddonAttemptCompleted,
              geckoDidStart,
              !LegacyRelayUAApplyGate.isApplying else { return }
        skipAddonCheckButton.isHidden = true
        addonCheckSkippedByUser = true
        addonInstallInFlight = false
        initialAddonAttemptCompleted = true
        updateStartup("Continuing without User-Agent Switcher…")
        loadInitialProviderWhenReady()
    }

    private func updateStartup(_ text: String) {
        startupLabel.text = text
        startupPanel.isHidden = false
        startupSpinner.startAnimating()
    }

    private func prepareJITAndAddons() {
        if skipJITForThisLaunch || !LegacyRelayJITStatus.enabled {
            prepareUserAgentSwitcherThenLoadProvider()
            return
        }
        guard let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first,
              FileManager.default.fileExists(atPath: docs.appendingPathComponent("pairingFile.plist").path) else {
            showJITFallback(reason: "Import a pairing file in Settings to enable JIT.")
            return
        }
        updateStartup("Preparing Developer Image…")
        let startupID = tabStartupGeneration
        DDIManager.shared.ensureRequiredDDIFiles(
            progress: { [weak self] value in
                guard let self = self, self.tabStartupGeneration == startupID else { return }
                self.updateStartup(String(format: "Downloading Developer Image: %.0f%%", value * 100))
            },
            completion: { [weak self] result in
                guard let self = self, self.tabStartupGeneration == startupID else { return }
                switch result {
                case .success: self.waitForJIT()
                case .failure(let error): self.showJITFallback(reason: error.localizedDescription)
                }
            }
        )
    }

    private func waitForJIT() {
        guard !skipJITForThisLaunch else { prepareUserAgentSwitcherThenLoadProvider(); return }
        updateStartup("Enabling JIT…")
        jitGeneration += 1
        let generation = jitGeneration
        LegacyRelayJITStatus.setEnabled(true)
        handleJITUpdate()
        // The first time after a restart the image is signed and mounted: that takes longer.
        DispatchQueue.main.asyncAfter(deadline: .now() + 75) { [weak self] in
            guard let self = self, self.jitGeneration == generation,
                  !self.initialProviderLoaded, !self.skipJITForThisLaunch else { return }
            if LegacyRelayJITStatus.state != "active" {
                self.showJITFallback(reason: "JIT is taking too long. Check that LocalDevVPN is on and that this iPhone is online.")
            }
        }
    }

    private func handleJITUpdate() {
        guard geckoDidStart, LegacyRelayJITStatus.enabled,
              !skipJITForThisLaunch, !initialProviderLoaded else { return }
        switch LegacyRelayJITStatus.state {
        case "active":
            jitGeneration += 1
            prepareUserAgentSwitcherThenLoadProvider()
        case "failed":
            showJITFallback(reason: LegacyRelayJITStatus.failureReason)
        default: break
        }
    }

    private func showJITFallback(reason: String) {
        guard !jitFailurePromptShown, !skipJITForThisLaunch,
              !initialProviderLoaded else { return }
        jitFailurePromptShown = true
        jitGeneration += 1
        updateStartup("JIT unavailable")
        let alert = UIAlertController(title: "JIT Unavailable",
            message: reason + " You can retry or continue. Some pages may not work correctly in JIT-less mode.",
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Retry", style: .default) { [weak self] _ in
            self?.jitFailurePromptShown = false
            self?.prepareJITAndAddons()
        })
        alert.addAction(UIAlertAction(title: "Continue JIT-less", style: .default) { [weak self] _ in
            guard let self = self else { return }
            self.skipJITForThisLaunch = true
            self.prepareUserAgentSwitcherThenLoadProvider()
        })
        present(alert, animated: true)
    }

    @objc private func userAgentApplyFinished() {
        guard geckoDidStart else { return }
        if initialProviderLoaded {
            if viewIfLoaded?.window != nil && !geckoResetInFlight {
                recreateContentSession()
            }
        } else if initialAddonAttemptCompleted {
            loadInitialProviderWhenReady()
        } else if !addonInstallInFlight {
            prepareUserAgentSwitcherThenLoadProvider()
        }
    }

    private func prepareUserAgentSwitcherThenLoadProvider() {
        if LegacyRelayUAApplyGate.isApplying {
            updateStartup("Applying User-Agent…")
            return
        }
        if initialAddonAttemptCompleted {
            loadInitialProviderWhenReady()
            return
        }
        guard !addonInstallInFlight else { return }
        updateStartup("Preparing User-Agent Switcher…")
        skipAddonCheckButton.isHidden = true
        addonCheckSkippedByUser = false
        addonInstallInFlight = true
        addonCheckSequence += 1
        let checkID = addonCheckSequence
        let startupID = tabStartupGeneration
        let isSnapchat = provider.identifier.lowercased() == "snapchat"
        addonCooldownPending = isSnapchat
        if isSnapchat {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                guard let self = self,
                      self.tabStartupGeneration == startupID,
                      self.addonCheckSequence == checkID else { return }
                self.updateStartup("Starting User-Agent Switcher…")
                self.startAddonEnsure(checkID: checkID, startupID: startupID)
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                    guard let self = self,
                          self.tabStartupGeneration == startupID,
                          self.addonCheckSequence == checkID else { return }
                    self.addonCooldownPending = false
                    if !self.initialAddonAttemptCompleted {
                        self.addonCheckSkippedByUser = true
                        self.initialAddonAttemptCompleted = true
                    }
                    self.loadInitialProviderWhenReady()
                }
            }
        } else {
            startAddonEnsure(checkID: checkID, startupID: startupID)
        }
    }

    private func startAddonEnsure(checkID: Int, startupID: Int) {
        Task { [weak self] in
            guard let self = self else { return }
            do {
                let xpiURL = try self.bundledUserAgentSwitcherURL()
                let addon = try await LegacyRelayBundledAddonInstaller.shared.ensure(
                    addonID: self.userAgentSwitcherID, bundledURL: xpiURL)
                let registered = addon
                DispatchQueue.main.async { [weak self] in
                    guard let self = self,
                          self.tabStartupGeneration == startupID,
                          self.addonCheckSequence == checkID else { return }
                    let needsRefresh = self.addonCheckSkippedByUser && self.initialProviderLoaded
                    self.userAgentSwitcherAddon = registered
                    self.session.setAddonTabActive(true)
                    self.addonInstallInFlight = false
                    self.initialAddonAttemptCompleted = true
                    self.addonCheckSkippedByUser = false
                    self.skipAddonCheckButton.isHidden = true
                    self.loadInitialProviderWhenReady()
                    if needsRefresh {
                        if LegacyRelayUAApplyGate.isApplying {
                            self.addonRefreshPending = false
                        } else if self.viewIfLoaded?.window != nil && !self.geckoResetInFlight {
                            self.recreateContentSession()
                        } else {
                            self.addonRefreshPending = true
                        }
                    }
                    if self.addonPopupPending {
                        self.addonPopupPending = false
                        self.openUserAgentSwitcher()
                    }
                }
            } catch {
                NSLog("LegacyRelay add-on recovery failed: %@", error.localizedDescription)
                DispatchQueue.main.async { [weak self] in
                    guard let self = self,
                          self.tabStartupGeneration == startupID,
                          self.addonCheckSequence == checkID else { return }
                    self.addonInstallInFlight = false
                    guard !self.addonCheckSkippedByUser else { return }
                    self.initialAddonAttemptCompleted = false
                    if self.provider.identifier.lowercased() == "snapchat" {
                        self.updateStartup("User-Agent Switcher unavailable. Snapchat may use the wrong User-Agent.")
                    } else {
                        self.updateStartup("User-Agent Switcher unavailable. Wait, or continue without it when the option appears.")
                    }
                }
            }
        }
    }

    func beginProviderNavigationWhenReady() {
        initialProviderNavigationRequested = true
        loadInitialProviderWhenReady()
    }

    private func loadInitialProviderWhenReady() {
        guard initialProviderNavigationRequested &&
              geckoDidStart && !initialProviderLoaded else {
            return
        }
        guard initialAddonAttemptCompleted else { return }
        guard !addonCooldownPending else { return }
        guard !LegacyRelayUAApplyGate.isApplying else {
            updateStartup("Applying User-Agent…")
            return
        }
        if LegacyRelayJITStatus.enabled && !skipJITForThisLaunch {
            guard LegacyRelayJITStatus.state == "active" else { return }
        }

        initialProviderLoaded = true
        loadProvider()
    }

    private func loadProvider() {
        updateStartup("Loading " + provider.title + "…")
        session.load(provider.loginURL.absoluteString)
        let startupID = tabStartupGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { [weak self] in
            guard let self = self, self.tabStartupGeneration == startupID else { return }
            self.startupPanel.isHidden = true
            if self.geckoResetInFlight {
                self.geckoResetInFlight = false
                self.navigationItem.rightBarButtonItems?
                    .first(where: { $0.accessibilityLabel == "Initialize Browser" })?
                    .isEnabled = true
            }
        }
    }

    @objc private func moreTapped() {
        let sheet = UIAlertController(
            title: provider.title,
            message: "Session",
            preferredStyle: .actionSheet
        )

        sheet.addAction(UIAlertAction(
            title: "User-Agent Switcher…",
            style: .default
        ) { [weak self] _ in
            self?.openUserAgentSwitcher()
        })

        sheet.addAction(UIAlertAction(
            title: "Import Session",
            style: .default
        ) { [weak self] _ in
            self?.importSession()
        })

        sheet.addAction(UIAlertAction(
            title: "Export Session",
            style: .default
        ) { [weak self] _ in
            self?.exportSession()
        })

        sheet.addAction(UIAlertAction(title: "Send to Device", style: .default) { [weak self] _ in
            self?.sendSessionToDevice()
        })


        sheet.addAction(UIAlertAction(
            title: "Clear \(provider.title) Session",
            style: .destructive
        ) { [weak self] _ in
            self?.confirmClearSession()
        })

        sheet.addAction(
            UIAlertAction(
                title: "Cancel",
                style: .cancel
            )
        )

        if let popover =
            sheet.popoverPresentationController
        {
            popover.barButtonItem =
                navigationItem.rightBarButtonItem
        }

        present(sheet, animated: true)
    }

    private func openUserAgentSwitcher() {
        guard let addon = userAgentSwitcherAddon else {
            addonPopupPending = true
            prepareUserAgentSwitcherThenLoadProvider()
            showSessionNotice("Loading add-on…")
            return
        }

        Task { [weak self] in
            guard let self = self else { return }

            do {
                
                
                self.session.setAddonTabActive(true)

                let popupURL = try await AddonRuntime.shared.clickAction(
                    kind: .browser,
                    addon: addon
                )

                DispatchQueue.main.async { [weak self] in
                    guard let self = self else { return }

                    if let popupURL = popupURL, !popupURL.isEmpty {
                        self.presentUserAgentSwitcherPopup(url: popupURL)
                    } else {
                        self.showMessage(
                            title: "User-Agent Switcher",
                            message: "The add-on action did not return a popup URL."
                        )
                    }
                }
            } catch {
                DispatchQueue.main.async { [weak self] in
                    self?.showMessage(
                        title: "User-Agent Switcher",
                        message: error.localizedDescription
                    )
                }
            }
        }
    }

    private func recreateContentSession(loadingProvider: Bool = true) {
        let previous = session

        previous.setAddonTabActive(false)
        previous.setFocused(false)
        previous.setActive(false)

        geckoView.session = nil
        previous.close()

        let replacement = Self.makeContentSession()
        session = replacement
        contentProcessLost = false

        replacement.contentDelegate = contentObserver
        replacement.open()
        replacement.setActive(true)
        replacement.setFocused(true)
        geckoView.session = replacement
        replacement.setAddonTabActive(true)
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.session === replacement else { return }
            replacement.load(loadingProvider ? self.provider.loginURL.absoluteString : "about:blank")
        }

        NSLog(
            "LegacyRelay Gecko: recreated provider content session"
        )
    }

    private func presentUserAgentSwitcherPopup(url: String) {
        let popup = LegacyRelayGeckoAddonPopupViewController(
            url: url
        ) { [weak self] in
            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.geckoDidStart, !self.geckoResetInFlight else { return }
                self.recreateContentSession()
            }
        }

        let navigationController = UINavigationController(
            rootViewController: popup
        )

        navigationController.modalPresentationStyle = .overFullScreen
        navigationController.isModalInPresentation = false

        present(
            navigationController,
            animated: true
        )
    }

    private func reinstallUserAgentSwitcher() {
        Task { [weak self] in
            guard let self = self else { return }

            do {
                let installed = try await AddonRuntime.shared.list()

                if let existing = installed.first(where: { $0.id == self.userAgentSwitcherID }) {
                    try await AddonRuntime.shared.uninstall(existing)
                }

                let xpiURL = try self.bundledUserAgentSwitcherURL()
                LegacyRelayGeckoAddonManager.shared.beginTrustedInstall(
                    addonID: self.userAgentSwitcherID
                )
                defer {
                    LegacyRelayGeckoAddonManager.shared.endTrustedInstall()
                }
                let addon = try await AddonRuntime.shared.install(
                    url: xpiURL.absoluteString,
                    installMethod: .manager
                )

                DispatchQueue.main.async { [weak self] in
                    guard let self = self else { return }
                    self.userAgentSwitcherAddon = addon
                    self.showMessage(
                        title: "User-Agent Switcher",
                        message: "Reinstalled. Open User-Agent Switcher and select Windows / Chrome 147 [Desktop]."
                    )
                }
            } catch {
                DispatchQueue.main.async { [weak self] in
                    self?.showMessage(
                        title: "User-Agent Switcher",
                        message: error.localizedDescription
                    )
                }
            }
        }
    }

    private func importSession() {
        importPurpose = .session

        let picker = UIDocumentPickerViewController(
            documentTypes: ["public.data"],
            in: .import
        )
        picker.delegate = self
        picker.allowsMultipleSelection = false
        present(picker, animated: true)
    }

    private func importPairingFile() {
        importPurpose = .pairingFile

        let picker = UIDocumentPickerViewController(
            documentTypes: ["public.data"],
            in: .import
        )
        picker.delegate = self
        picker.allowsMultipleSelection = false
        present(picker, animated: true)
    }

    private func standardPairingFileURL() throws -> URL {
        guard let documents = FileManager.default.urls(
            for: .documentDirectory,
            in: .userDomainMask
        ).first else {
            throw NSError(
                domain: "LegacyRelay.JIT",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Documents directory is unavailable."]
            )
        }
        return documents.appendingPathComponent("pairingFile.plist", isDirectory: false)
    }

    private func installPairingFile(from sourceURL: URL) throws {
        let destination = try standardPairingFileURL()
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: destination.path) {
            try fileManager.removeItem(at: destination)
        }
        try fileManager.copyItem(at: sourceURL, to: destination)
    }

    private func prepareStandardJIT() {
        let pairingURL: URL
        do {
            pairingURL = try standardPairingFileURL()
        } catch {
            showMessage(title: "Prepare JIT Failed", message: error.localizedDescription)
            return
        }

        guard FileManager.default.fileExists(atPath: pairingURL.path) else {
            showMessage(
                title: "Pairing File Required",
                message: "Import pairingFile.plist first. Keep LocalDevVPN connected whenever you use Gecko with JIT."
            )
            return
        }

        DDIManager.shared.ensureRequiredDDIFiles(
            progress: { progress in
                NSLog("LegacyRelay JIT: DDI download %.0f%%", progress * 100)
            },
            completion: { [weak self] result in
                guard let self = self else { return }
                switch result {
                case .success:
                    self.showMessage(
                        title: "JIT Ready",
                        message: "Pairing file and Developer Disk Image are ready. Keep LocalDevVPN connected, then close and reopen LegacyRelay once so new Gecko tab processes start with JIT."
                    )
                case .failure(let error):
                    self.showMessage(title: "Prepare JIT Failed", message: error.localizedDescription)
                }
            }
        )
    }

    private func legacyRelayShowSnapImportResultOnce() {
        guard provider.identifier.lowercased() == "snapchat" else { return }
        let key = "LegacyRelay.Gecko.ImportNotice"
        guard let notice = UserDefaults.standard.string(forKey: key) else { return }
        UserDefaults.standard.removeObject(forKey: key)
        showSessionNotice(notice)
    }

    private func exportGeckoProfile() {
        do {
            let url = try LegacyRelayGeckoSessionArchive.exportFullProfile(
                providerIdentifier: provider.identifier)
            let share = UIActivityViewController(activityItems: [url], applicationActivities: nil)
            if let pop = share.popoverPresentationController {
                pop.barButtonItem = navigationItem.rightBarButtonItem
            }
            present(share, animated: true)
        } catch {
            showSessionNotice("Couldn't export the Gecko profile.")
        }
    }

    private func exportSession() {
        beginCookieSessionBridge(action: "export")
    }

    private func sendSessionToDevice() {
        beginCookieSessionBridge(action: "exportToDevice")
    }

    func documentPicker(
        _ controller: UIDocumentPickerViewController,
        didPickDocumentsAt urls: [URL]
    ) {
        _ = controller
        guard let url = urls.first else { return }
        switch importPurpose {
        case .pairingFile:
            do {
                try installPairingFile(from: url)
                showSessionNotice("Pairing file imported.")
            } catch {
                NSLog("LegacyRelay pairing file import failed: %@", error.localizedDescription)
                showSessionNotice("Couldn't import the pairing file.")
            }
        case .session:
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                guard !data.isEmpty && data.count <= 8 * 1024 * 1024 + 4197 else {
                    showSessionNotice("Session file is too large or empty.")
                    return
                }
                guard LegacyRelayProtectedSession.isProtected(data) else {
                    showSessionNotice("Select an encrypted .mgsession v2 file.")
                    return
                }
                LegacyRelayProtectedSession.unlock(data, for: provider, from: self) { [weak self] payload in
                    self?.importPortableCookies(payload)
                }
            } catch {
                showSessionNotice("Couldn't read the selected session file.")
            }

        }
    }

    

    private func importPortableCookies(_ data: Data) {
        let decodedCookies: [RelaySessionCookie]
        var decodedEELStorage: [String: String] = [:]
        if provider.identifier == "instagram",
           let document = try? JSONDecoder().decode(LegacyMagnistraSession.self, from: data),
           document.format == "magnistra-session-v1", document.version == 1 {
            decodedCookies = document.cookies
        } else if let document = try? JSONDecoder().decode(LegacyRelayExportedSession.self, from: data),
                  document.format == "legacyrelay-session-v1", document.version == 1,
                  (document.provider == provider.identifier || provider.identifier.hasPrefix("saved-")) {
            decodedCookies = document.cookies
            if LegacyRelaySnapEELStorage.applies(to: provider) {
                do {
                    decodedEELStorage = try LegacyRelaySnapEELStorage.validate(document.eelStorage ?? [:])
                } catch {
                    showSessionNotice("The Snapchat session contains invalid data.")
                    return
                }
            }
        } else {
            showSessionNotice("Invalid session format for this bookmark.")
            return
        }
        guard let host = provider.loginURL.host?.lowercased(), !host.isEmpty,
              !decodedCookies.isEmpty, decodedCookies.count <= 5000 else {
            showSessionNotice("The session contains no compatible cookies.")
            return
        }
        let now = Date().timeIntervalSince1970
        let structurallyValid = decodedCookies.allSatisfy { cookie -> Bool in
            let domain = cookie.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
            // Match the exporter's allowed Snapchat/SnapKit domains only for Snapchat.
            let matchesSite = LegacyRelaySnapEELStorage.applies(to: provider)
                ? (domain == "snapchat.com" || domain.hasSuffix(".snapchat.com") ||
                   domain == "snapkit.com" || domain.hasSuffix(".snapkit.com"))
                : (host == domain || host.hasSuffix("." + domain))
            guard domain.split(separator: ".").count >= 2,
                  matchesSite,
                  !cookie.name.isEmpty, cookie.name.utf8.count <= 1024,
                  cookie.value.utf8.count <= 65536,
                  !cookie.name.contains(";"), !cookie.name.contains("\n"),
                  !domain.contains("/"), !domain.contains(":"), !domain.contains("@"),
                  cookie.path.hasPrefix("/"), !cookie.path.hasPrefix("//"),
                  cookie.path.utf8.count <= 4096,
                  !cookie.sessionOnly || cookie.expires == nil else { return false }
            if let expiry = cookie.expires {
                return expiry.isFinite && expiry < 253402300800
            }
            return cookie.sessionOnly
        }
        guard structurallyValid else {
            showSessionNotice("Session cookies do not match this bookmark or contain invalid metadata.")
            return
        }
        // Expired cookies cannot authenticate a session; skip them,
        // never import them or allow them to invalidate active cookies.
        let activeCookies = decodedCookies.filter { cookie in
            guard let expiry = cookie.expires else { return true }
            return expiry > now
        }
        guard !activeCookies.isEmpty else {
            showSessionNotice("The session contains no active cookies.")
            return
        }
        let records: [[String: Any]] = activeCookies.map { cookie in
            var record: [String: Any] = [
                "name": cookie.name, "value": cookie.value,
                "domain": cookie.domain, "path": cookie.path,
                "secure": cookie.secure, "httpOnly": cookie.httpOnly,
                "sessionOnly": cookie.sessionOnly
            ]
            if let expiry = cookie.expires { record["expires"] = expiry }
            return record
        }
        beginCookieSessionBridge(action: "import", cookies: records, eelStorage: decodedEELStorage)
    }

    @objc private func initializeBrowserPreservingSession() {
        guard geckoDidStart, !geckoResetInFlight else { return }
        guard !addonInstallInFlight, !LegacyRelayUAApplyGate.isApplying else {
            updateStartup("Finishing Add-ons…")
            return
        }
        guard presentedViewController == nil else { return }
        geckoResetInFlight = true
        tabStartupGeneration += 1
        addonCheckSequence += 1
        addonCheckSkippedByUser = false
        addonRefreshPending = false
        addonCooldownPending = false
        skipAddonCheckButton.isHidden = true
        jitGeneration += 1 // Supersede pending JIT timeout from the old tab.
        initialAddonAttemptCompleted = false
        initialProviderLoaded = false
        initialProviderNavigationRequested = true
        jitFailurePromptShown = false
        userAgentSwitcherAddon = nil // Only refresh handle, never uninstall.
        navigationItem.rightBarButtonItems?
            .first(where: { $0.accessibilityLabel == "Initialize Browser" })?
            .isEnabled = false
        updateStartup("Closing Gecko tab…")
        let oldSession = session
        oldSession.setAddonTabActive(false)
        oldSession.setFocused(false)
        oldSession.setActive(false)
        geckoView.session = nil
        oldSession.close()
        let newSession = Self.makeContentSession()
        session = newSession
        updateStartup("Starting Gecko…")
        contentProcessLost = false
        newSession.contentDelegate = contentObserver
        newSession.open()
        geckoView.session = newSession
        newSession.setActive(true)
        newSession.setFocused(true)
        newSession.setAddonTabActive(true)
        newSession.load("about:blank")
        NSLog("LegacyRelay Initialize: replaced Gecko tab; browser profile preserved")
        let startupID = tabStartupGeneration
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.tabStartupGeneration == startupID,
                  self.session === newSession else { return }
            if LegacyRelayJITStatus.enabled && !self.skipJITForThisLaunch {
                self.prepareJITAndAddons()
            } else {
                self.prepareUserAgentSwitcherThenLoadProvider()
            }
        }
    }

    private func confirmClearSession() {
        let alert = UIAlertController(
            title: "Clear \(provider.title) Session?",
            message:
                "This clears cookies, authentication sessions and website " +
                "storage for this isolated Gecko provider. " +
                "User-Agent Switcher and its saved settings are preserved. The Gecko tab is recreated immediately.",
            preferredStyle: .alert
        )

        alert.addAction(UIAlertAction(
            title: "Cancel",
            style: .cancel
        ))

        alert.addAction(UIAlertAction(
            title: "Clear Session",
            style: .destructive
        ) { [weak self] _ in
            guard let self = self else { return }
            self.clearSession()
        })

        present(alert, animated: true)
    }

    // An open page keeps its databases busy, and Gecko may wait for them for
    // ever. Close it first, then clear, and never block the browser on the result.
    private func clearSession() {
        guard geckoDidStart, !geckoResetInFlight else { return }
        geckoResetInFlight = true
        clearGeneration += 1
        let generation = clearGeneration
        updateStartup("Clearing session…")
        LegacyRelayGeckoLog.write("clear started")
        recreateContentSession(loadingProvider: false)

        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
            self?.finishClearingAtLaunch(generation, event: "clear timed out")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            Task { @MainActor [weak self] in
                do {
                    try await GeckoStorageController.clearData(
                        flags: GeckoStorageClearFlags.cookies | GeckoStorageClearFlags.authSessions)
                    LegacyRelayGeckoLog.write("clear cookies done")
                    try await GeckoStorageController.clearData(
                        flags: GeckoStorageClearFlags.domStorages)
                    self?.finishClearing(generation, notice: "Session cleared.", event: "clear done")
                } catch {
                    self?.finishClearingAtLaunch(generation, event: "clear failed")
                }
            }
        }
    }

    // Gecko did not finish: LegacyRelay removes the data itself at the next
    // launch, when no page or database is open.
    private func finishClearingAtLaunch(_ generation: Int, event: String) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.clearGeneration == generation else { return }
            self.clearGeneration += 1
            LegacyRelayGeckoLog.write(event)
            LegacyRelayGeckoProfile.setClearAtLaunch(true)
            self.updateStartup("Close LegacyRelay to finish")
            let alert = UIAlertController(
                title: "One Last Step",
                message: "LegacyRelay needs to close to finish clearing. Open it again and the session will be gone.",
                preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "Close LegacyRelay", style: .default) { _ in
                LegacyRelayGeckoLog.write("closing to clear")
                _exit(0)
            })
            var top: UIViewController = self
            while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
            top.present(alert, animated: true)
        }
    }

    private func finishClearing(_ generation: Int, notice: String, event: String) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.clearGeneration == generation else { return }
            self.clearGeneration += 1 // Only the first outcome counts.
            LegacyRelayGeckoLog.write(event)
            self.geckoResetInFlight = false
            if self.contentProcessLost {
                self.recreateContentSession(loadingProvider: false)
            }
            if self.initialProviderLoaded {
                self.loadProvider()
            } else {
                self.loadInitialProviderWhenReady()
            }
            self.showSessionNotice(notice)
        }
    }





    private func showSessionNotice(_ message: String) {
        let tag = 971728
        view.viewWithTag(tag)?.removeFromSuperview()
        let panel = UIView()
        panel.tag = tag
        panel.backgroundColor = UIColor(white: 0.13, alpha: 0.94)
        panel.layer.cornerRadius = 12
        panel.translatesAutoresizingMaskIntoConstraints = false
        panel.alpha = 0
        panel.isUserInteractionEnabled = false
        let label = UILabel()
        label.text = message
        label.font = .systemFont(ofSize: 14, weight: .medium)
        label.textColor = .white
        label.numberOfLines = 3
        label.textAlignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        panel.addSubview(label)
        view.addSubview(panel)
        NSLayoutConstraint.activate([
            panel.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 28),
            panel.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -28),
            panel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            panel.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -20),
            label.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 15),
            label.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -15),
            label.topAnchor.constraint(equalTo: panel.topAnchor, constant: 12),
            label.bottomAnchor.constraint(equalTo: panel.bottomAnchor, constant: -12)
        ])
        UIView.animate(withDuration: 0.18) { panel.alpha = 1 }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak panel] in
            guard let panel = panel else { return }
            UIView.animate(withDuration: 0.22, animations: {
                panel.alpha = 0
            }, completion: { _ in panel.removeFromSuperview() })
        }
    }


    func addonMessage(
        _ message: Any,
        nativeApp: String,
        sender: AddonMessageSender
    ) async throws -> Any? {
        guard nativeApp == cookieSessionBridgeNativeApp,
              sender.extensionID == cookieSessionBridgeID,
              let payload = message as? [String: Any],
              (payload["legacyRelayCookieSession"] as? Bool) == true else {
            return nil
        }

        return handleCookieSessionBridgeMessage(payload)
    }


    private func beginCookieSessionBridge(
        action: String,
        cookies: [[String: Any]]? = nil,
        eelStorage: [String: String]? = nil
    ) {
        guard cookieSessionPendingAction == nil else { return }
        cookieSessionPendingAction = action
        cookieSessionPendingCookies = cookies
        cookieSessionPendingEELStorage = eelStorage

        session.setAddonMessageDelegate(
            self,
            extensionID: cookieSessionBridgeID,
            nativeApp: cookieSessionBridgeNativeApp
        )
        session.setAddonTabActive(true)

        Task { [weak self] in
            guard let self = self else { return }

            do {
                let addon = try await AddonRuntime.shared.ensureBuiltIn(
                    location: "resource://app/extensions/legacyrelay-cookie-session/",
                    id: self.cookieSessionBridgeID
                )
                guard addon.id == self.cookieSessionBridgeID else {
                    throw NSError(domain: "LegacyRelay.CookieBridge", code: 4,
                        userInfo: [NSLocalizedDescriptionKey: "Built-in bridge identity mismatch"])
                }
                DispatchQueue.main.async { [weak self] in
                    self?.session.reload()
                }
            } catch {
                self.cookieSessionPendingAction = nil
                self.cookieSessionPendingCookies = nil
                let errorDetail = Mirror(reflecting: error).children.first(where: { $0.label == "value" })
                    .map { String(reflecting: $0.value) } ?? String(reflecting: error)
                let conciseDetail = String(errorDetail.replacingOccurrences(of: "\n", with: " ").prefix(240))
                NSLog("LegacyRelay Gecko extension registration error: %@", conciseDetail)
                DispatchQueue.main.async { [weak self] in
                    self?.showMessage(title: "Gecko extension installation failed",
                                      message: conciseDetail)
                }
            }
        }
    }

    private func handleCookieSessionBridgeMessage(
        _ payload: [String: Any]
    ) -> Any? {
        let op = payload["op"] as? String ?? ""

        switch op {
        case "pullAction":
            guard let action = cookieSessionPendingAction else {
                return ["action": "none"]
            }

            if action == "import" {
                return [
                    "action": "import",
                    "host": provider.loginURL.host?.lowercased() ?? "",
                    "cookies": cookieSessionPendingCookies ?? [],
                    "eelStorage": cookieSessionPendingEELStorage ?? [:]
                ]
            }

            if action == "export" || action == "exportToDevice" {
                return ["action": "export", "host": provider.loginURL.host?.lowercased() ?? ""]
            }

            return ["action": "none"]

        case "exportResult":
            guard let pendingAction = cookieSessionPendingAction,
                  (pendingAction == "export" || pendingAction == "exportToDevice"),
                  let cookies = payload["cookies"] as? [[String: Any]] else {
                return ["ok": false]
            }
            let sendToDevice = pendingAction == "exportToDevice"
            cookieSessionPendingAction = nil
            cookieSessionPendingCookies = nil
            cookieSessionPendingEELStorage = nil
            let normalized: [RelaySessionCookie] = cookies.compactMap { cookie in
                guard let name = cookie["name"] as? String,
                      let value = cookie["value"] as? String,
                      let domain = cookie["domain"] as? String,
                      let path = cookie["path"] as? String else { return nil }
                let sessionOnly = cookie["sessionOnly"] as? Bool ?? false
                return RelaySessionCookie(
                    name: name, value: value, domain: domain,
                    path: path, secure: cookie["secure"] as? Bool ?? false,
                    httpOnly: cookie["httpOnly"] as? Bool ?? false,
                    sessionOnly: sessionOnly,
                    expires: sessionOnly ? nil : (cookie["expires"] as? NSNumber)?.doubleValue
                )
            }
            guard normalized.count == cookies.count, !normalized.isEmpty else {
                DispatchQueue.main.async { [weak self] in
                    self?.showSessionNotice("No session cookies are available for this bookmark.")
                }
                return ["ok": false]
            }
            let eelStorage: [String: String]
            do {
                eelStorage = try LegacyRelaySnapEELStorage.validate(
                    payload["eelStorage"] as? [String: String] ?? [:])
            } catch {
                DispatchQueue.main.async { [weak self] in
                    self?.showSessionNotice("The Snapchat session contains invalid data.")
                }
                return ["ok": false]
            }
            let profile = RelaySessionProfile(
                type: provider.browserProfile.rawValue,
                userAgent: payload["userAgent"] as? String ?? "",
                pageLanguage: payload["pageLanguage"] as? String
            )
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                if self.provider.identifier == "instagram" {
                    let document = LegacyMagnistraSession(
                        format: "magnistra-session-v1", version: 1,
                        exportedAt: ISO8601DateFormatter().string(from: Date()),
                        profile: profile, cookies: normalized)
                    self.shareSessionDocument(document, fileName: "MagnistraSession.mgsession", sendToDevice: sendToDevice)
                } else {
                    let isSnap = LegacyRelaySnapEELStorage.applies(to: self.provider)
                    var document = LegacyRelayExportedSession(
                        format: "legacyrelay-session-v1", version: 1,
                        exportedAt: ISO8601DateFormatter().string(from: Date()),
                        provider: isSnap ? "snapchat" : self.provider.identifier,
                        providerTitle: isSnap ? "Snapchat" : self.provider.title,
                        browserProfile: self.provider.browserProfile.rawValue,
                        profile: profile, cookies: normalized)
                    if isSnap { document.eelStorage = eelStorage }
                    self.shareSessionDocument(document,
                        fileName: isSnap ? "snapchat.mgsession" : "custom.mgsession", sendToDevice: sendToDevice)
                }
            }
            return ["ok": true]

        case "importResult":
            let ok = payload["ok"] as? Bool ?? false
            let message = payload["error"] as? String

            cookieSessionPendingAction = nil
            cookieSessionPendingCookies = nil
            cookieSessionPendingEELStorage = nil

            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }

                if ok {
                    self.showSessionNotice("Session cookies imported. Reloading the bookmark.")
                } else {
                    self.showSessionNotice(message ?? "Importazione non riuscita.")
                }
            }

            return ["ok": true]

        case "bridgeError":
            let message = payload["error"] as? String ??
                "Unknown session bridge error."

            cookieSessionPendingAction = nil
            cookieSessionPendingCookies = nil
            cookieSessionPendingEELStorage = nil

            DispatchQueue.main.async { [weak self] in
                self?.showMessage(
                    title: "Operazione non riuscita",
                    message: message
                )
            }

            return ["ok": true]

        default:
            return nil
        }
    }

    private func shareSessionDocument<T: Encodable>(_ document: T, fileName: String,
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
                LegacyRelayProtectedSession.export(data, for: provider,
                                                   fileName: fileName, from: self)
            }
        } catch {
            showMessage(title: "Export Failed", message: error.localizedDescription)
        }
    }

    private func cookiesFromSnapSession(
        at url: URL
    ) throws -> [[String: Any]] {
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped {
                url.stopAccessingSecurityScopedResource()
            }
        }

        let data = try Data(contentsOf: url)
        guard data.count <= 8 * 1024 * 1024 else {
            throw NSError(domain: "LegacyRelay.SnapSession", code: 10,
                userInfo: [NSLocalizedDescriptionKey: "Il file di sessione è troppo grande."])
        }
        let fullProfileMagic =
            Data("LEGACYRELAY_GECKO_SESSION_V1\n".utf8)

        if data.starts(with: fullProfileMagic) {
            throw NSError(
                domain: "LegacyRelay.SnapSession",
                code: 2,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "Questo vecchio backup non è compatibile. " +
                        "Esporta una sessione Snapchat aggiornata."
                ]
            )
        }

        guard let any = try JSONSerialization.jsonObject(
                with: data,
                options: []
              ) as? [String: Any],
              (any["format"] as? String) ==
                "legacyrelay-session-v1",
              (any["version"] as? NSNumber)?.intValue == 1,
              (any["provider"] as? String)?
                .lowercased() == "snapchat",
              let cookies =
                any["cookies"] as? [[String: Any]],
              !cookies.isEmpty, cookies.count <= 1500 else {
            throw NSError(
                domain: "LegacyRelay.SnapSession",
                code: 3,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "This is not a compatible Snapchat session file."
                ]
            )
        }

        for cookie in cookies {
            guard let domain = cookie["domain"] as? String,
                  let name = cookie["name"] as? String,
                  let value = cookie["value"] as? String,
                  !name.isEmpty, name.count < 1024, value.count < 65536,
                  !name.contains(";"), !name.contains("\n"),
                  !domain.contains("/"), !domain.contains(":"),
                  !domain.contains("@") else {
                throw NSError(
                    domain: "LegacyRelay.SnapSession",
                    code: 4,
                    userInfo: [
                        NSLocalizedDescriptionKey:
                            "The Snapchat session contains an invalid cookie."
                    ]
                )
            }

            let host = domain
                .trimmingCharacters(
                    in: CharacterSet(charactersIn: ".")
                )
                .lowercased()

            guard host == "snapchat.com" ||
                  host.hasSuffix(".snapchat.com") ||
                  host == "snapkit.com" ||
                  host.hasSuffix(".snapkit.com") else {
                throw NSError(
                    domain: "LegacyRelay.SnapSession",
                    code: 5,
                    userInfo: [
                        NSLocalizedDescriptionKey:
                            "The session contains a non-Snapchat cookie."
                    ]
                )
            }
        }

        return cookies
    }

    private func showMessage(title: String, message: String) {
        let alert = UIAlertController(
            title: title,
            message: message,
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }
}
