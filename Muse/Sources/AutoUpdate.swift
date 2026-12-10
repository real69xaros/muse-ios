import Foundation
import SwiftUI
import CryptoKit

/// Installs new Muse versions on the phone by itself: downloads the .ipa from the server,
/// signs it here with the certificate key the Muse Installer handed over
/// (`MuseSigning.plist`), and installs it over Muse through the WireGuard tunnel (`mr_update`).
/// iOS closes Muse for a moment while the new version installs.
extension AutoRefresh {
    // MARK: - signing identity from the Muse Installer

    private static var savedSigning: URL { dataDir.appendingPathComponent("signing.plist") }

    /// email / machine_name / private_key, or nil when the installer has not provided one.
    var signing: [String: Any]? {
        Self.adoptBundled("MuseSigning.plist", to: Self.savedSigning)
        let fm = FileManager.default
        let drop = fm.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("MuseSigning.plist")
        if fm.fileExists(atPath: drop.path) {
            // keep the key out of the user-visible Documents folder
            try? fm.removeItem(at: Self.savedSigning)
            if (try? fm.moveItem(at: drop, to: Self.savedSigning)) != nil {
                try? fm.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: Self.savedSigning.path)
            }
        }
        guard let d = try? Data(contentsOf: Self.savedSigning),
              let p = try? PropertyListSerialization.propertyList(from: d, format: nil) as? [String: Any],
              p["private_key"] is Data, p["machine_name"] is String
        else { return nil }
        return p
    }

    var canUpdate: Bool { ready && signing != nil }

    /// What MuseRefresh gets from the installer file: the signing key plus the anisette
    /// server + identity iloader uses on that PC (Data fields as base64). Saved on the phone
    /// at the first install; the PC is not needed after that.
    var signingConfig: [String: Any]? {
        guard let s = signing else { return nil }
        var d: [String: Any] = [
            "email": (s["email"] as? String ?? email).lowercased(),
            "machine_name": s["machine_name"] as? String ?? "iloader",
            "private_key": (s["private_key"] as? Data ?? Data()).base64EncodedString(),
        ]
        if let u = s["anisette_url"] as? String, !u.isEmpty { d["anisette_url"] = u }
        if let a = s["anisette_state"] as? Data { d["anisette_state"] = a.base64EncodedString() }
        return d
    }

    /// The newest release on the server, whatever this app's version.
    func latestRelease() async -> IOSRelease? {
        try? await API.shared.get("/app/download/ios.json")
    }

    // MARK: - updates

    /// The newest release on the server when it is newer than this app.
    func availableUpdate() async -> IOSRelease? {
        guard let r: IOSRelease = try? await API.shared.get("/app/download/ios.json") else { return nil }
        let mine = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
        return isNewer(r.version, mine) ? r : nil
    }

    /// Called after app open / background refresh / Shortcuts: installs a newer version
    /// when auto-update is on.
    /// Set by MuseApp: an update closes Muse, so never while music plays.
    static var isMusicPlaying: () -> Bool = { false }

    func autoUpdateIfNeeded(interactive: Bool) async {
        guard enabled, autoUpdate, canUpdate, !running, !Self.isMusicPlaying(), let r = await availableUpdate() else { return }
        await installUpdate(r, interactive: interactive)
    }

    @discardableResult
    func installUpdate(_ r: IOSRelease, interactive: Bool = true) async -> Bool {
        guard canUpdate, !running, signing != nil else {
            fail(stage: "signing", error: "no signing key from the Muse Installer", interactive: interactive)
            return false
        }
        Self.startTunnel()
        guard await checkVPN() else {
            fail(stage: "vpn", error: "VPN not connected (no WireGuard tunnel to 10.7.0.1)", interactive: interactive)
            return false
        }
        running = true
        defer { running = false }
        status = tr("Λήψη του Muse \(r.version)…")

        // 1. download
        guard let url = URL(string: API.shared.urlString(r.url)) else { return false }
        let ipa = FileManager.default.temporaryDirectory.appendingPathComponent("Muse-\(r.version).ipa")
        do {
            let (tmp, resp) = try await URLSession.shared.download(from: url)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            try? FileManager.default.removeItem(at: ipa)
            try FileManager.default.moveItem(at: tmp, to: ipa)
        } catch {
            fail(stage: "download", error: error.localizedDescription, interactive: interactive)
            return false
        }
        defer { try? FileManager.default.removeItem(at: ipa) }
        if let want = r.sha256?.lowercased(), !want.isEmpty,
           let data = try? Data(contentsOf: ipa, options: .mappedIfSafe) {
            let got = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            guard got == want else {
                fail(stage: "download", error: "SHA-256 mismatch: expected \(want), got \(got)", interactive: interactive)
                return false
            }
        }

        // 2. sign + install on the phone
        status = tr("Υπογραφή και εγκατάσταση του Muse \(r.version)… Το Muse θα κλείσει για λίγο.")
        let port = await Self.discoverRPPort(timeout: 2) ?? (rpPort > 0 ? rpPort : 49152)
        let cfg: [String: Any] = [
            "data_dir": Self.dataDir.path,
            "email": email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
            "password": password,
            "bundle_id": Bundle.main.bundleIdentifier ?? "",
            "pairing_file": pairingFile ?? "",
            "device_ip": "10.7.0.1",
            "rp_port": port,
            "anisette_url": anisetteURL,
            "ipa_path": ipa.path,
            "signing": signingConfig ?? [:],
        ]
        let json = String(data: try! JSONSerialization.data(withJSONObject: cfg), encoding: .utf8)!
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        let result: [String: Any] = await Task.detached(priority: .userInitiated) {
            AutoRefresh.interactiveRun = interactive
            let out = json.withCString { mr_update($0, autoRefreshCodeCallback, ctx) }
            let s = String(cString: out)
            mr_free(out)
            return (try? JSONSerialization.jsonObject(with: Data(s.utf8))) as? [String: Any] ?? [:]
        }.value

        // usually not reached: iOS closes Muse while it installs the new version
        if result["ok"] as? Bool == true {
            lastError = ""
            lastDetail = ""
            status = tr("Το Muse \(r.version) εγκαταστάθηκε")
            return true
        }
        fail(stage: result["stage"] as? String ?? "", error: result["error"] as? String ?? "unknown error", interactive: interactive)
        return false
    }
}
