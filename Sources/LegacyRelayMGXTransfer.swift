import UIKit
import AVFoundation
import Foundation

// C functions supplied by Security/MGXSender.c. No session credentials cross this interface.
@_silgen_name("mgx_sender_start") private func mgxSenderStart(_ qr: UnsafePointer<CChar>, _ path: UnsafePointer<CChar>) -> Int32
@_silgen_name("mgx_sender_state") private func mgxSenderState() -> Int32
@_silgen_name("mgx_sender_sas") private func mgxSenderSAS() -> UInt32
@_silgen_name("mgx_sender_decide") private func mgxSenderDecide(_ accepted: Int32)
@_silgen_name("mgx_sender_message") private func mgxSenderMessage(_ out: UnsafeMutablePointer<CChar>, _ cap: Int)
@_silgen_name("mgx_sender_stop") private func mgxSenderStop()

final class LegacyRelayMGXTransferViewController: UIViewController,
    AVCaptureMetadataOutputObjectsDelegate,
    NetServiceBrowserDelegate, NetServiceDelegate {

    enum Method { case wifi, qr }
    private let method: Method
    private let heading = UILabel()
    private let descriptionLabel = UILabel()
    private let verifyButton = UIButton(type: .system)
    private let retryButton = UIButton(type: .system)
    private let preview = UIView()
    private var scanner: AVCaptureSession?
    private var videoLayer: AVCaptureVideoPreviewLayer?
    private var browser: NetServiceBrowser?
    private var services = [NetService]()
    private var waitingCodes = [String]()
    private var triedCodes = Set<String>()
    private var searchHint: Timer?
    private var poll: Timer?
    private var selectedFile: URL?
    private var didBeginTransfer = false
    private var lastState = 0
    private var didRequestApproval = false
    private var completed = false

    init(method: Method, fileURL: URL) {
        self.method = method
        self.selectedFile = fileURL
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // The file is created by the bookmark's export pipeline, not selected from Files.
    static func showOptions(from parent: UIViewController, anchor: UIBarButtonItem?, fileURL: URL) {
        let sheet = UIAlertController(title: "Send to Device", message: nil, preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: "Find via Wi-Fi", style: .default) { [weak parent] _ in
            parent?.navigationController?.pushViewController(LegacyRelayMGXTransferViewController(method: .wifi, fileURL: fileURL), animated: true)
        })
        sheet.addAction(UIAlertAction(title: "Scan QR Code", style: .default) { [weak parent] _ in
            parent?.navigationController?.pushViewController(LegacyRelayMGXTransferViewController(method: .qr, fileURL: fileURL), animated: true)
        })
        sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in
            LegacyRelayProtectedSession.cleanupTransferFile(fileURL)
        })
        sheet.popoverPresentationController?.barButtonItem = anchor
        parent.present(sheet, animated: true)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = method == .qr ? "Scan QR Code" : "Find via Wi-Fi"
        view.backgroundColor = .systemBackground
        heading.translatesAutoresizingMaskIntoConstraints = false
        heading.textAlignment = .center
        heading.font = .preferredFont(forTextStyle: .title2)
        heading.numberOfLines = 0
        descriptionLabel.translatesAutoresizingMaskIntoConstraints = false
        descriptionLabel.textAlignment = .center
        descriptionLabel.font = .preferredFont(forTextStyle: .body)
        descriptionLabel.textColor = .secondaryLabel
        descriptionLabel.numberOfLines = 0
        preview.translatesAutoresizingMaskIntoConstraints = false
        preview.backgroundColor = .black
        preview.isHidden = true
        verifyButton.translatesAutoresizingMaskIntoConstraints = false
        verifyButton.setTitle("Codes match — Continue", for: .normal)
        verifyButton.addTarget(self, action: #selector(approve), for: .touchUpInside)
        verifyButton.isHidden = true
        retryButton.translatesAutoresizingMaskIntoConstraints = false
        retryButton.setTitle("Retry transfer", for: .normal)
        retryButton.addTarget(self, action: #selector(retryTransfer), for: .touchUpInside)
        view.addSubview(heading)
        view.addSubview(descriptionLabel)
        view.addSubview(preview)
        view.addSubview(verifyButton)
        view.addSubview(retryButton)
        let g = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            heading.topAnchor.constraint(equalTo: g.topAnchor, constant: 32),
            heading.leadingAnchor.constraint(equalTo: g.leadingAnchor, constant: 18),
            heading.trailingAnchor.constraint(equalTo: g.trailingAnchor, constant: -18),
            descriptionLabel.topAnchor.constraint(equalTo: heading.bottomAnchor, constant: 18),
            descriptionLabel.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            descriptionLabel.trailingAnchor.constraint(equalTo: heading.trailingAnchor),
            preview.topAnchor.constraint(equalTo: descriptionLabel.bottomAnchor, constant: 22),
            preview.leadingAnchor.constraint(equalTo: g.leadingAnchor, constant: 24),
            preview.trailingAnchor.constraint(equalTo: g.trailingAnchor, constant: -24),
            preview.heightAnchor.constraint(equalTo: preview.widthAnchor, multiplier: 0.8),
            verifyButton.topAnchor.constraint(equalTo: preview.bottomAnchor, constant: 15),
            verifyButton.centerXAnchor.constraint(equalTo: g.centerXAnchor),
            retryButton.topAnchor.constraint(equalTo: verifyButton.bottomAnchor, constant: 18),
            retryButton.centerXAnchor.constraint(equalTo: g.centerXAnchor)
        ])
        heading.text = "Ready to send"
        descriptionLabel.text = "On the older iPhone open OldSnap (Log In) or Magnistra (Import) and choose the same option."
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        videoLayer?.frame = preview.bounds
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if !didBeginTransfer {
            didBeginTransfer = true
            retryTransfer()
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        shutDown()
    }

    deinit {
        shutDown()
        if let url = selectedFile { LegacyRelayProtectedSession.cleanupTransferFile(url) }
    }

    @objc private func retryTransfer() {
        guard selectedFile != nil else { setError("Session export unavailable."); return }
        shutDown()
        completed = false
        lastState = 0
        didRequestApproval = false
        verifyButton.isHidden = true
        retryButton.isHidden = false
        waitingCodes.removeAll()
        triedCodes.removeAll()
        switch method {
        case .wifi: startDiscovery()
        case .qr: startScanner()
        }
    }

    private func startDiscovery() {
        scanner?.stopRunning()
        preview.isHidden = true
        heading.text = "Looking for the older iPhone…"
        descriptionLabel.text = "Keep the Wi-Fi receiver open on the older iPhone. Both devices must be on the same network."
        services.removeAll()
        let b = NetServiceBrowser()
        b.delegate = self
        browser = b
        b.searchForServices(ofType: "_mgtransfer._tcp.", inDomain: "local.")
        searchHint?.invalidate()
        searchHint = Timer.scheduledTimer(timeInterval: 12, target: self,
                                          selector: #selector(nothingFoundYet), userInfo: nil, repeats: false)
    }

    private static let permissionHint = "Open Settings > Privacy & Security > Local Network and check that LegacyRelay is on."

    @objc private func nothingFoundYet() {
        guard browser != nil, poll == nil, !completed else { return }
        descriptionLabel.text = "Still searching. Use the same network on both devices and keep the receiver open. On a Personal Hotspot, try turning it off and on. "
            + Self.permissionHint
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didNotSearch errorDict: [String: NSNumber]) {
        _ = browser
        let code = errorDict[NetService.errorCode]?.intValue ?? 0
        setError("This iPhone could not search the Wi-Fi (error \(code)). " + Self.permissionHint)
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        _ = browser; _ = moreComing
        services.append(service)
        service.delegate = self
        service.resolve(withTimeout: 5)
    }

    func netServiceDidResolveAddress(_ sender: NetService) {
        sender.startMonitoring() // the pairing record can arrive, or change, after the address
        if let txt = sender.txtRecordData() { use(record: txt) }
    }

    func netService(_ sender: NetService, didUpdateTXTRecord data: Data) {
        _ = sender
        use(record: data)
    }

    private func use(record: Data) {
        guard browser != nil, selectedFile != nil, !completed,
              let qrData = NetService.dictionary(fromTXTRecord: record)["qr"],
              let qrText = String(data: qrData, encoding: .utf8),
              qrText.hasPrefix("mgx1|"), !triedCodes.contains(qrText) else { return }
        if poll == nil { connect(qrText) } else if !waitingCodes.contains(qrText) { waitingCodes.append(qrText) }
    }

    func netService(_ sender: NetService, didNotResolve errorDict: [String: NSNumber]) {
        _ = errorDict
        guard browser != nil, poll == nil else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self, weak sender] in
            guard let self = self, let sender = sender, self.browser != nil, self.poll == nil,
                  self.services.contains(sender) else { return }
            sender.resolve(withTimeout: 5)
        }
    }

    private func startScanner() {
        browser?.stop()
        preview.isHidden = false
        let setup: () -> Void = { [weak self] in
            guard let self = self else { return }
            guard let device = AVCaptureDevice.default(for: .video),
                  let input = try? AVCaptureDeviceInput(device: device) else {
                self.setError("Camera unavailable. Use Wi-Fi discovery instead.")
                return
            }
            let capture = AVCaptureSession()
            let output = AVCaptureMetadataOutput()
            guard capture.canAddInput(input), capture.canAddOutput(output) else {
                self.setError("QR scanning is not supported on this device.")
                return
            }
            capture.addInput(input)
            capture.addOutput(output)
            output.setMetadataObjectsDelegate(self, queue: DispatchQueue.main)
            guard output.availableMetadataObjectTypes.contains(.qr) else {
                self.setError("QR scanning unavailable.")
                return
            }
            output.metadataObjectTypes = [.qr]
            self.videoLayer?.removeFromSuperlayer()
            let layer = AVCaptureVideoPreviewLayer(session: capture)
            layer.videoGravity = .resizeAspectFill
            layer.frame = self.preview.bounds
            self.preview.layer.addSublayer(layer)
            self.videoLayer = layer
            self.scanner = capture
            capture.startRunning()
            self.heading.text = "Scan the QR on the older iPhone"
        }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: setup()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                DispatchQueue.main.async { granted ? setup() : self.setError("Camera access denied.") }
            }
        default: setError("Enable camera permission for QR scanning.")
        }
    }

    func metadataOutput(_ output: AVCaptureMetadataOutput,
                        didOutput metadataObjects: [AVMetadataObject],
                        from connection: AVCaptureConnection) {
        _ = output; _ = connection
        guard let code = (metadataObjects.first as? AVMetadataMachineReadableCodeObject)?.stringValue,
              code.hasPrefix("mgx1|") else { return }
        connect(code)
    }

    private func connect(_ qr: String) {
        guard let file = selectedFile, poll == nil, !completed else { return }
        scanner?.stopRunning()
        scanner = nil
        videoLayer?.removeFromSuperlayer()
        videoLayer = nil
        preview.isHidden = true
        if method == .qr {
            browser?.stop()
            browser = nil
        }
        triedCodes.insert(qr)
        let result = qr.withCString { code in
            file.path.withCString { path in mgxSenderStart(code, path) }
        }
        guard result == 0 else {
            setError("Cannot start pairing (code \(result)). Check the QR and try again.")
            return
        }
        heading.text = "Connecting securely…"
        descriptionLabel.text = "Wait for the six-digit code on both devices. If iOS asks for Local Network access, tap Allow."
        lastState = 1
        poll = Timer.scheduledTimer(timeInterval: 0.15, target: self,
                                    selector: #selector(checkTransfer), userInfo: nil, repeats: true)
    }

    @objc private func checkTransfer() {
        let state = Int(mgxSenderState())
        if state == lastState { return }
        lastState = state
        switch state {
        case 2:
            searchHint?.invalidate()
            browser?.stop(); browser = nil
            heading.text = String(format: "%06d", mgxSenderSAS())
            descriptionLabel.text = "Compare this code with the older iPhone. Confirm on both devices only if the six digits match."
            verifyButton.isHidden = false
        case 3:
            heading.text = "Waiting for the older iPhone…"
            descriptionLabel.text = "Approve the matching code on the older iPhone."
            verifyButton.isHidden = true
        case 4:
            heading.text = "Sending encrypted file…"
            descriptionLabel.text = "Keep both apps open until the transfer completes."
        case 5:
            heading.text = "Transfer complete"
            descriptionLabel.text = "The session is on the older iPhone."
            verifyButton.isHidden = true
            completed = true
            retryButton.isHidden = true
            poll?.invalidate(); poll = nil
            mgxSenderStop()
        case -1:
            var bytes = [CChar](repeating: 0, count: 320)
            mgxSenderMessage(&bytes, bytes.count)
            // An old announcement can outlive its receiver: try the next one before giving up.
            if browser != nil, let next = waitingCodes.popLast() {
                poll?.invalidate(); poll = nil
                mgxSenderStop()
                connect(next)
                return
            }
            setError(String(cString: bytes))
        default: break
        }
    }

    @objc private func approve() {
        guard !didRequestApproval else { return }
        didRequestApproval = true
        mgxSenderDecide(1)
        verifyButton.isHidden = true
    }

    private func setError(_ message: String) {
        heading.text = "Transfer unavailable"
        descriptionLabel.text = message
        preview.isHidden = true
        verifyButton.isHidden = true
        poll?.invalidate(); poll = nil
        searchHint?.invalidate()
        browser?.stop(); browser = nil
        mgxSenderStop()
    }

    private func shutDown() {
        searchHint?.invalidate(); searchHint = nil
        poll?.invalidate(); poll = nil
        browser?.stop(); browser = nil
        for service in services { service.stop() }
        services.removeAll()
        scanner?.stopRunning(); scanner = nil
        mgxSenderStop()
    }
}
