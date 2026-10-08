import Foundation
import UIKit

@_silgen_name("mg_session_v2_seal")
private func mgSessionSeal(_ content: UnsafeRawPointer?, _ contentLength: Int,
                           _ metadata: UnsafeRawPointer?, _ metadataLength: Int,
                           _ kind: Int32, _ credentials: UnsafeRawPointer?, _ credentialsLength: Int,
                           _ result: UnsafeMutablePointer<UnsafeMutablePointer<UInt8>?>,
                           _ resultLength: UnsafeMutablePointer<Int>) -> Int32

@_silgen_name("mg_session_v2_open")
private func mgSessionOpen(_ archive: UnsafeRawPointer?, _ archiveLength: Int,
                           _ credentials: UnsafeRawPointer?, _ credentialsLength: Int,
                           _ content: UnsafeMutablePointer<UnsafeMutablePointer<UInt8>?>,
                           _ contentLength: UnsafeMutablePointer<Int>,
                           _ metadata: UnsafeMutablePointer<UnsafeMutablePointer<UInt8>?>,
                           _ metadataLength: UnsafeMutablePointer<Int>,
                           _ kind: UnsafeMutablePointer<Int32>) -> Int32

@_silgen_name("mg_session_v2_release")
private func mgSessionRelease(_ pointer: UnsafeMutableRawPointer?, _ length: Int)

@_silgen_name("mg_session_v2_is_encrypted")
private func mgSessionIsEncrypted(_ data: UnsafeRawPointer?, _ length: Int) -> Int32

enum LegacyRelayProtectedSession {
    private static let maximumFileSize = 8 * 1024 * 1024 + 4096 + 101

    static func isProtected(_ data: Data) -> Bool {
        return data.withUnsafeBytes { raw in
            mgSessionIsEncrypted(raw.baseAddress, raw.count) != 0
        }
    }

    private static func credentialData(username: String, password: String) throws -> Data {
        let name = Data(username.precomposedStringWithCanonicalMapping.utf8)
        let secret = Data(password.precomposedStringWithCanonicalMapping.utf8)
        guard (1...256).contains(name.count), (1...1024).contains(secret.count) else {
            throw error("Enter a username and password for the session file.")
        }
        var result = Data("LegacyRelay.mgsession.v2.credentials\0".utf8)
        appendLength(name.count, to: &result)
        result.append(name)
        appendLength(secret.count, to: &result)
        result.append(secret)
        return result
    }

    private static func appendLength(_ value: Int, to result: inout Data) {
        let n = UInt32(value)
        result.append(UInt8((n >> 24) & 255))
        result.append(UInt8((n >> 16) & 255))
        result.append(UInt8((n >> 8) & 255))
        result.append(UInt8(n & 255))
    }

    static func origin(for provider: RelayProvider) throws -> String {
        guard let components = URLComponents(url: provider.loginURL, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == "https",
              let host = components.host?.lowercased(), !host.isEmpty,
              components.user == nil, components.password == nil else {
            throw error("A secure HTTPS bookmark is required for session export.")
        }
        let port = components.port == nil || components.port == 443 ? "" : ":\(components.port!)"
        return "https://" + host + port
    }

    private static func kind(for provider: RelayProvider) -> Int32 {
        if provider.identifier == "instagram" { return 1 }
        if provider.identifier == "snapchat" { return 2 }
        return 3
    }

    private static func schema(for provider: RelayProvider) -> String {
        return provider.identifier == "instagram" ? "magnistra-session-v1" : "legacyrelay-session-v1"
    }

    static func seal(_ data: Data, for provider: RelayProvider, username: String, password: String) throws -> Data {
        guard !data.isEmpty, data.count <= 8 * 1024 * 1024 else {
            throw error("The session is too large for this archive format.")
        }
        let description: [String: String] = [
            "origin": try origin(for: provider),
            "schema": schema(for: provider)
        ]
        let metadata = try JSONSerialization.data(withJSONObject: description, options: [.sortedKeys])
        var credential = try credentialData(username: username, password: password)
        defer { let n = credential.count; credential.resetBytes(in: 0..<n) }
        var output: UnsafeMutablePointer<UInt8>?
        var outputSize = 0
        let rc = data.withUnsafeBytes { input in
            metadata.withUnsafeBytes { extra in
                credential.withUnsafeBytes { passwordBytes in
                    mgSessionSeal(input.baseAddress, input.count, extra.baseAddress, extra.count,
                                  kind(for: provider), passwordBytes.baseAddress, passwordBytes.count,
                                  &output, &outputSize)
                }
            }
        }
        guard rc == 0, let bytes = output, outputSize >= 85 else {
            if let p = output { mgSessionRelease(UnsafeMutableRawPointer(p), outputSize) }
            throw error("Session encryption could not be completed.")
        }
        defer { mgSessionRelease(UnsafeMutableRawPointer(bytes), outputSize) }
        return Data(bytes: bytes, count: outputSize)
    }

    static func open(_ data: Data, for provider: RelayProvider, username: String, password: String) throws -> Data {
        guard isProtected(data), data.count <= maximumFileSize else {
            throw error("This is not a supported encrypted session file.")
        }
        var credential = try credentialData(username: username, password: password)
        defer { let n = credential.count; credential.resetBytes(in: 0..<n) }
        var content: UnsafeMutablePointer<UInt8>?
        var contentLength = 0
        var metadata: UnsafeMutablePointer<UInt8>?
        var metadataLength = 0
        var type: Int32 = 0
        let rc = data.withUnsafeBytes { input in
            credential.withUnsafeBytes { passwordBytes in
                mgSessionOpen(input.baseAddress, input.count,
                              passwordBytes.baseAddress, passwordBytes.count,
                              &content, &contentLength, &metadata, &metadataLength, &type)
            }
        }
        defer {
            if let p = content { mgSessionRelease(UnsafeMutableRawPointer(p), contentLength) }
            if let p = metadata { mgSessionRelease(UnsafeMutableRawPointer(p), metadataLength) }
        }
        guard rc == 0, let contents = content, let extras = metadata,
              type == kind(for: provider) else {
            throw error("Credentials are incorrect or the session file is invalid.")
        }
        let info = Data(bytes: extras, count: metadataLength)
        guard let object = try? JSONSerialization.jsonObject(with: info, options: []) as? [String: String],
              object["origin"] == (try origin(for: provider)),
              object["schema"] == schema(for: provider) else {
            throw error("This session was created for a different website.")
        }
        return Data(bytes: contents, count: contentLength)
    }

    static func export(_ payload: Data, for provider: RelayProvider,
                       fileName: String, from presenter: UIViewController) {
        let prompt = UIAlertController(title: "Protect Session",
                                       message: "Choose credentials for this encrypted .mgsession file. These are not your website credentials.",
                                       preferredStyle: .alert)
        prompt.addTextField { field in
            field.placeholder = "Session username"
            field.autocorrectionType = .no
            field.autocapitalizationType = .none
        }
        prompt.addTextField { field in
            field.placeholder = "Session password"
            field.isSecureTextEntry = true
            field.autocorrectionType = .no
            field.autocapitalizationType = .none
        }
        prompt.addTextField { field in
            field.placeholder = "Confirm session password"
            field.isSecureTextEntry = true
        }
        prompt.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        prompt.addAction(UIAlertAction(title: "Export", style: .default) { [weak presenter, weak prompt] _ in
            let username = prompt?.textFields?.first?.text ?? ""
            let password = prompt?.textFields?.dropFirst().first?.text ?? ""
            let confirmation = prompt?.textFields?.last?.text ?? ""
            guard password == confirmation else {
                if let presenter = presenter { show("The session passwords do not match.", from: presenter) }
                return
            }
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let encrypted = try seal(payload, for: provider, username: username, password: password)
                    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                            attributes: [.protectionKey: FileProtectionType.complete])
                    let url = directory.appendingPathComponent(fileName)
                    try encrypted.write(to: url, options: .atomic)
                    try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: url.path)
                    DispatchQueue.main.async {
                        guard let presenter = presenter else { return }
                        let activity = UIActivityViewController(activityItems: [url], applicationActivities: nil)
                        if let pop = activity.popoverPresentationController {
                            pop.sourceView = presenter.view
                            pop.sourceRect = CGRect(x: presenter.view.bounds.midX, y: presenter.view.bounds.midY, width: 1, height: 1)
                        }
                        presenter.present(activity, animated: true)
                    }
                } catch {
                    DispatchQueue.main.async {
                        guard let presenter = presenter else { return }
                        show(error.localizedDescription, from: presenter)
                    }
                }
            }
        })
        presenter.present(prompt, animated: true)
    }

    // Prepare a new archive for direct encrypted device transfer. No Files picker
    // or share sheet is presented, and the existing export/import paths are unchanged.
    static func exportForTransfer(_ payload: Data, for provider: RelayProvider,
                                  fileName: String, from presenter: UIViewController,
                                  onPrepared: @escaping (URL) -> Void) {
        let prompt = UIAlertController(title: "Protect Session",
                                       message: "Choose credentials for this encrypted .mgsession file. These are not your website credentials.",
                                       preferredStyle: .alert)
        prompt.addTextField { field in
            field.placeholder = "Session username"
            field.autocorrectionType = .no
            field.autocapitalizationType = .none
        }
        prompt.addTextField { field in
            field.placeholder = "Session password"
            field.isSecureTextEntry = true
            field.autocorrectionType = .no
            field.autocapitalizationType = .none
        }
        prompt.addTextField { field in
            field.placeholder = "Confirm session password"
            field.isSecureTextEntry = true
        }
        prompt.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        prompt.addAction(UIAlertAction(title: "Prepare Transfer", style: .default) { [weak presenter, weak prompt] _ in
            let username = prompt?.textFields?.first?.text ?? ""
            let password = prompt?.textFields?.dropFirst().first?.text ?? ""
            let confirmation = prompt?.textFields?.last?.text ?? ""
            guard password == confirmation else {
                if let presenter = presenter { show("The session passwords do not match.", from: presenter) }
                return
            }
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let encrypted = try seal(payload, for: provider, username: username, password: password)
                    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("LegacyRelay-MGX1-" + UUID().uuidString, isDirectory: true)
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                            attributes: [.protectionKey: FileProtectionType.complete])
                    do {
                        let url = directory.appendingPathComponent(fileName)
                        try encrypted.write(to: url, options: .atomic)
                        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: url.path)
                        DispatchQueue.main.async {
                            guard presenter != nil else { cleanupTransferFile(url); return }
                            onPrepared(url)
                        }
                    } catch {
                        try? FileManager.default.removeItem(at: directory)
                        throw error
                    }
                } catch {
                    DispatchQueue.main.async {
                        guard let presenter = presenter else { return }
                        show(error.localizedDescription, from: presenter)
                    }
                }
            }
        })
        presenter.present(prompt, animated: true)
    }

    static func cleanupTransferFile(_ url: URL) {
        let base = FileManager.default.temporaryDirectory.standardizedFileURL
        let folder = url.deletingLastPathComponent().standardizedFileURL
        guard folder.deletingLastPathComponent() == base,
              folder.lastPathComponent.hasPrefix("LegacyRelay-MGX1-"),
              url.pathExtension.lowercased() == "mgsession" else { return }
        try? FileManager.default.removeItem(at: folder)
    }

    static func unlock(_ data: Data, for provider: RelayProvider,
                       from presenter: UIViewController, completion: @escaping (Data) -> Void) {
        let prompt = UIAlertController(title: "Unlock Session",
                                       message: "Enter the username and password protecting this .mgsession file.",
                                       preferredStyle: .alert)
        prompt.addTextField { field in
            field.placeholder = "Session username"
            field.autocapitalizationType = .none
            field.autocorrectionType = .no
        }
        prompt.addTextField { field in
            field.placeholder = "Session password"
            field.isSecureTextEntry = true
        }
        prompt.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        prompt.addAction(UIAlertAction(title: "Unlock", style: .default) { [weak presenter, weak prompt] _ in
            let username = prompt?.textFields?.first?.text ?? ""
            let password = prompt?.textFields?.last?.text ?? ""
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let plaintext = try open(data, for: provider, username: username, password: password)
                    DispatchQueue.main.async { completion(plaintext) }
                } catch {
                    DispatchQueue.main.async {
                        guard let presenter = presenter else { return }
                        show(error.localizedDescription, from: presenter)
                    }
                }
            }
        })
        presenter.present(prompt, animated: true)
    }

    private static func error(_ description: String) -> NSError {
        return NSError(domain: "LegacyRelaySession", code: 1,
                       userInfo: [NSLocalizedDescriptionKey: description])
    }

    private static func show(_ description: String, from presenter: UIViewController) {
        let alert = UIAlertController(title: "Session Error", message: description, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        presenter.present(alert, animated: true)
    }
}
