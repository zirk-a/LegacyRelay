import Foundation

@_silgen_name("LegacyRelaySetBuiltInJITEnabled")
private func LegacyRelaySetBuiltInJITEnabledC(
    _ enabled: Int32
)

enum LegacyRelayJITStatus {
    static let notification =
        Notification.Name(
            "LegacyRelay.JITStatusDidChange"
        )

    private static let defaults =
        UserDefaults.standard

    static var enabled: Bool {
        return defaults.bool(
            forKey: "LegacyRelay.JIT.enabled"
        )
    }

    static var state: String {
        return defaults.string(
            forKey: "LegacyRelay.JIT.state"
        ) ?? "off"
    }

    static var detail: String {
        return defaults.string(
            forKey: "LegacyRelay.JIT.detail"
        ) ?? ""
    }

    static var failureReason: String {
        return detail.isEmpty ? "JIT could not be activated." : detail
    }

    static var statusText: String {
        switch state {
        case "waiting":
            return "Waiting for Gecko"
        case "restarting":
            return "Restarting page…"
        case "enabling":
            return "Enabling…"
        case "active":
            return "Active"
        case "failed":
            return "Failed"
        default:
            return "Off"
        }
    }

    static func setEnabled(_ enabled: Bool) {
        defaults.set(
            enabled,
            forKey: "LegacyRelay.JIT.enabled"
        )

        LegacyRelaySetBuiltInJITEnabledC(
            enabled ? 1 : 0
        )
    }
}


import GeckoView
import UIKit

final class LegacyRelaySettingsGeckoStarter {
    static let shared = LegacyRelaySettingsGeckoStarter()
    private let hostGeckoView = GeckoView(frame: CGRect(x: 2, y: 2, width: 16, height: 16))
    private var session: GeckoSession?
    private var starting = false
    private var completions: [() -> Void] = []
    private init() {
        hostGeckoView.isUserInteractionEnabled = false
        hostGeckoView.alpha = 0.03
    }

    func start(hostView: UIView, completion: @escaping () -> Void) {
        assert(Thread.isMainThread)
        if hostGeckoView.superview !== hostView {
            hostGeckoView.removeFromSuperview()
            hostView.insertSubview(hostGeckoView, at: 0)
        }
        if let existing = session {
            hostGeckoView.session = existing
            existing.setActive(true)
            existing.setAddonTabActive(true)
            completion()
            return
        }
        completions.append(completion)
        guard !starting else { return }
        starting = true
        LegacyRelayGeckoAddonManager.shared.activate()
        let mode = WebsiteModeSetting(
            userAgentOverride: nil, platformOverride: nil,
            appVersionOverride: nil, oscpuOverride: nil,
            buildIDOverride: nil, userAgentMode: 1, viewportMode: 1
        )
        let settings = GeckoSessionSettings(
            websiteMode: mode, pageZoom: .default, language: .default
        )
        let newSession = GeckoSession(settings: settings,
            isPrivateMode: false, isAddonPopup: false)
        session = newSession
        newSession.open()
        hostGeckoView.session = newSession
        newSession.setActive(true)
        newSession.setAddonTabActive(true)
        newSession.load("about:blank")
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.starting = false
            let callbacks = self.completions
            self.completions.removeAll()
            callbacks.forEach { $0() }
        }
    }
}

final class LegacyRelayDDIPreparation {
    static let shared = LegacyRelayDDIPreparation()
    private var running = false
    private var generation = 0
    private var currentProgress: Double = 0
    private var progressListeners: [(Double) -> Void] = []
    private var completionListeners: [(Result<Void, Error>) -> Void] = []
    private init() {}

    func ensure(progress: @escaping (Double) -> Void,
                completion: @escaping (Result<Void, Error>) -> Void) {
        assert(Thread.isMainThread)
        progressListeners.append(progress)
        completionListeners.append(completion)
        if running {
            progress(currentProgress)
            return
        }
        running = true
        generation += 1
        let request = generation
        currentProgress = 0
        DispatchQueue.main.asyncAfter(deadline: .now() + 300) { [weak self] in
            guard let self = self, self.running, self.generation == request else { return }
            NSLog("LegacyRelay DDI timed out after 300s; allowing user to retry")
            DDIManager.shared.cancelActiveDownload()
        }
        DDIManager.shared.ensureRequiredDDIFiles(
            progress: { [weak self] value in
                guard let self = self else { return }
                self.currentProgress = value
                self.progressListeners.forEach { $0(value) }
            },
            completion: { [weak self] result in
                guard let self = self else { return }
                self.running = false
                let callbacks = self.completionListeners
                self.completionListeners.removeAll()
                self.progressListeners.removeAll()
                callbacks.forEach { $0(result) }
            }
        )
    }
}

enum LegacyRelayUAApplyGate {
    static let didFinish = Notification.Name("LegacyRelay.UserAgentDidApply")
    private(set) static var isApplying = false

    static func begin() {
        assert(Thread.isMainThread)
        isApplying = true
    }
    static func finish() {
        assert(Thread.isMainThread)
        isApplying = false
        NotificationCenter.default.post(name: didFinish, object: nil)
    }
}


import AVFoundation

// While a Gecko page is open and the user briefly switches to another app, for
// example to confirm a login, iOS would suspend this process. That breaks the
// connection to Gecko's page process and leaves a frozen or black page. Like
// upstream Reynard, stay alive with silent audio, but only for a limited time.
final class LegacyRelayBackgroundKeeper {
    static let shared = LegacyRelayBackgroundKeeper()
    private static let limit: TimeInterval = 300

    private var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?
    private var task = UIBackgroundTaskIdentifier.invalid
    private var generation = 0
    private var running = false
    private var ownsAudioSession = false
    private var previousCategory = AVAudioSession.Category.soloAmbient
    private var previousMode = AVAudioSession.Mode.default
    private var previousOptions: AVAudioSession.CategoryOptions = []

    private init() {
        NotificationCenter.default.addObserver(
            self, selector: #selector(interrupted(_:)),
            name: AVAudioSession.interruptionNotification, object: nil)
    }

    func begin() {
        guard !running else { return }
        running = true
        generation += 1
        let current = generation
        task = UIApplication.shared.beginBackgroundTask(withName: "LegacyRelay page") { [weak self] in
            self?.endTask()
        }
        startAudio()
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.limit) { [weak self] in
            guard let self = self, self.running, self.generation == current else { return }
            LegacyRelayGeckoLog.write("keep-alive limit reached")
            self.end()
        }
    }

    func end() {
        guard running else { return }
        running = false
        generation += 1
        player?.stop()
        engine?.stop()
        player = nil
        engine = nil
        if ownsAudioSession {
            ownsAudioSession = false
            let session = AVAudioSession.sharedInstance()
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            try? session.setCategory(previousCategory, mode: previousMode, options: previousOptions)
        }
        endTask()
    }

    private func endTask() {
        guard task != .invalid else { return }
        let finished = task
        task = .invalid
        UIApplication.shared.endBackgroundTask(finished)
    }

    private func startAudio() {
        do {
            let session = AVAudioSession.sharedInstance()
            // Never replace the audio or microphone setup of an active page.
            if session.category != .playback && session.category != .playAndRecord {
                previousCategory = session.category
                previousMode = session.mode
                previousOptions = session.categoryOptions
                ownsAudioSession = true
                try session.setCategory(.playback, mode: .default, options: .mixWithOthers)
                try session.setActive(true)
            }
            let newEngine = AVAudioEngine()
            let newPlayer = AVAudioPlayerNode()
            newEngine.attach(newPlayer)
            let format = newEngine.mainMixerNode.outputFormat(forBus: 0)
            newEngine.connect(newPlayer, to: newEngine.mainMixerNode, format: format)
            let frames = AVAudioFrameCount(format.sampleRate)
            guard frames > 0, let silence = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else {
                LegacyRelayGeckoLog.write("keep-alive audio unavailable")
                return
            }
            silence.frameLength = frames
            newPlayer.scheduleBuffer(silence, at: nil, options: .loops)
            try newEngine.start()
            newPlayer.play()
            engine = newEngine
            player = newPlayer
            LegacyRelayGeckoLog.write("keep-alive audio started")
        } catch {
            LegacyRelayGeckoLog.write("keep-alive audio failed code=\((error as NSError).code)")
        }
    }

    @objc private func interrupted(_ notification: Notification) {
        guard let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              AVAudioSession.InterruptionType(rawValue: raw) == .ended else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.running, let engine = self.engine else { return }
            if !engine.isRunning { try? engine.start() }
            self.player?.play()
        }
    }
}

// Small diagnostic file with app states only: never addresses, cookies or keys.
enum LegacyRelayGeckoLog {
    private static let queue = DispatchQueue(label: "com.zirka.legacyrelay.gecko-log")
    private static let maximumSize = 65536
    private static let header: String = {
        var system = utsname()
        uname(&system)
        let model = withUnsafeBytes(of: &system.machine) {
            String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self)
        }
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let os = ProcessInfo.processInfo.operatingSystemVersion
        return "--- LegacyRelay \(version) \(model) iOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion)\n"
    }()
    private static var headerWritten = false

    static func write(_ event: String) {
        let line = ISO8601DateFormatter().string(from: Date()) + " " + event + "\n"
        NSLog("LegacyRelay Gecko: %@", event)
        queue.async {
            guard let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first,
                  let data = line.data(using: .utf8) else { return }
            let file = folder.appendingPathComponent("LegacyRelay-Gecko.log")
            var content = (try? Data(contentsOf: file)) ?? Data()
            if content.count > maximumSize { content = Data(content.suffix(maximumSize / 2)) }
            if !headerWritten {
                headerWritten = true
                content.append(Data(header.utf8))
            }
            content.append(data)
            try? content.write(to: file, options: .atomic)
        }
    }
}

// Called by the Objective-C JIT bridges.
@_cdecl("LegacyRelayGeckoLogWrite")
func LegacyRelayGeckoLogWrite(_ event: UnsafePointer<CChar>?) {
    guard let event = event else { return }
    LegacyRelayGeckoLog.write(String(cString: event))
}
