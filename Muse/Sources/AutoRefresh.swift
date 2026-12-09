import Foundation
import SwiftUI
import Network
import Security
import BackgroundTasks
import UserNotifications
import AppIntents
import CryptoKit

/// Keeps Muse signed on a free Apple ID without a PC.
///
/// A free Apple ID gives 7-day provisioning profiles. Every few days Muse signs in to the
/// Apple ID, downloads a fresh profile for itself and installs it on this iPhone through
/// LocalDevVPN (a loopback VPN) with the pairing file, using the Rust library in
/// `MuseRefresh/`. Nothing is reinstalled, so music keeps playing while it runs.
///
/// Triggers: opening the app, iOS background refresh, and the "Refresh Muse" Shortcuts
/// action (a daily Personal Automation makes it fully automatic).
@MainActor
final class AutoRefresh: ObservableObject {
    static let shared = AutoRefresh()
    static let taskId = "space.usemuse.muse.refresh"

    @AppStorage("ar.enabled") var enabled = false
    @AppStorage("ar.email") var email = ""
    /// Stage of the last failed sign/install ("login", "device", ...).
    var lastStage = ""
    @AppStorage("ar.expires") private var storedExpiry: Double = 0
    @AppStorage("ar.last") private var lastRun: Double = 0
    @AppStorage("ar.lastError") var lastError = ""
    @AppStorage("ar.rpPort") var rpPort = 0
    @AppStorage("ar.anisette") var anisetteURL = ""
    @AppStorage("ar.autoUpdate") var autoUpdate = true

    @Published var running = false
    @Published var status = ""
    /// Set while Apple asks for a 2FA code; the refresh thread waits on it.
    @Published var codePrompt: CodePrompt?

    struct CodePrompt: Identifiable {
        let id = UUID()
        let sms: Bool
        let numbers: [(id: Int, number: String)]
        let lastError: String?
    }

    nonisolated(unsafe) private var codeAnswer: String?
    private let codeSignal = DispatchSemaphore(value: 0)

    private init() {}

    // MARK: - state

    /// When the installed profile stops working.
    var expiry: Date? {
        // after an update the new app carries a newer profile than the last refresh stored
        let stored = storedExpiry > 0 ? Date(timeIntervalSince1970: storedExpiry) : nil
        switch (stored, Self.embeddedExpiry) {
        case let (s?, e?): return max(s, e)
        case let (s, e): return s ?? e
        }
    }

    var lastRefresh: Date? { lastRun > 0 ? Date(timeIntervalSince1970: lastRun) : nil }

    var daysLeft: Double? { expiry.map { $0.timeIntervalSinceNow / 86400 } }

    /// Muse needs a refresh when it has 3 days or less left.
    var due: Bool { (daysLeft ?? 0) <= 3 }

    var password: String {
        get { SecretStore.read("ar.password") ?? "" }
        set { SecretStore.write("ar.password", newValue); objectWillChange.send() }
    }

    var ready: Bool { !email.isEmpty && !password.isEmpty && pairingFile != nil }

    /// The expiry inside the profile Muse was installed with.
    static let embeddedExpiry: Date? = {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url),
              let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8)),
              let plist = try? PropertyListSerialization.propertyList(from: data[start.lowerBound..<end.upperBound], format: nil) as? [String: Any]
        else { return nil }
        return plist["ExpirationDate"] as? Date
    }()

    // MARK: - pairing file

    static var dataDir: URL {
        let u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("MuseRefresh", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    private static var savedPairing: URL { dataDir.appendingPathComponent("pairing.plist") }

    /// Names the Muse Installer, iloader and SideStore use when they drop a pairing file
    /// into Muse's Documents folder.
    private static let dropNames = ["MusePairing.plist", "PairingFile_RemoteRP.plist", "pairingFile.plist",
                                    "ALTPairingFile.mobiledevicepairing", "PairingFile_Lockdown.plist"]

    /// The Muse Installer puts copies inside Muse.app before signing (house_arrest, the way
    /// into Documents, is broken on some iOS versions). Take each new one once; a later
    /// manual import or an on-phone update (whose bundle has no copies) keeps what is saved.
    static func adoptBundled(_ name: String, to dest: URL) {
        guard let src = Bundle.main.url(forResource: name, withExtension: nil),
              let data = try? Data(contentsOf: src) else { return }
        let key = "ar.bundled." + name
        let tag = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard UserDefaults.standard.string(forKey: key) != tag else { return }
        try? data.write(to: dest, options: .completeFileProtectionUntilFirstUserAuthentication)
        UserDefaults.standard.set(tag, forKey: key)
    }

    /// The pairing file: one imported here, or one the installer put in Documents.
    var pairingFile: String? {
        Self.adoptBundled("MusePairing.plist", to: Self.savedPairing)
        let fm = FileManager.default
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        for name in Self.dropNames {
            let u = docs.appendingPathComponent(name)
            if let s = Self.readPairing(u) {
                // keep it out of the user-visible Documents folder
                try? fm.removeItem(at: Self.savedPairing)
                try? fm.moveItem(at: u, to: Self.savedPairing)
                return s
            }
        }
        return Self.readPairing(Self.savedPairing)
    }

    var pairingKind: String? {
        guard let p = pairingFile else { return nil }
        let rp = p.contains("<key>public_key</key>"), ld = p.contains("HostCertificate")
        return rp && ld ? "RPPairing + Lockdown" : rp ? "RPPairing" : "Lockdown"
    }

    private static func readPairing(_ url: URL) -> String? {
        guard let d = try? Data(contentsOf: url) else { return nil }
        // iloader / SideStore files can be UTF-16 or binary plists; normalise to XML text
        if let s = String(data: d, encoding: .utf8), s.contains("<plist") { return s }
        if let s = String(data: d, encoding: .utf16), s.contains("<plist") { return s }
        if let obj = try? PropertyListSerialization.propertyList(from: d, format: nil),
           let xml = try? PropertyListSerialization.data(fromPropertyList: obj, format: .xml, options: 0) {
            return String(data: xml, encoding: .utf8)
        }
        return nil
    }

    func importPairing(from url: URL) -> Bool {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let s = Self.readPairing(url) else { return false }
        try? FileManager.default.removeItem(at: Self.savedPairing)
        let ok = (try? s.data(using: .utf8)?.write(to: Self.savedPairing, options: .completeFileProtectionUntilFirstUserAuthentication)) != nil
        objectWillChange.send()
        return ok
    }

    // MARK: - refresh

    /// Refreshes when due (or always with `force`). `interactive`: may ask for a 2FA code.
    @discardableResult
    func refresh(force: Bool = false, interactive: Bool = true) async -> Bool {
        guard enabled || force, ready, !running else { return false }
        if !force && !due { return true }

        // Like SideStore: re-sign the whole app with a fresh profile and reinstall it (the
        // newest version on the server). Not while music plays: reinstalling closes Muse,
        // so then only the profiles are renewed, which needs no restart.
        if canUpdate, !Self.isMusicPlaying(), let r = await latestRelease() {
            if await installUpdate(r, interactive: interactive) { return true }
            // a login/account problem would fail the same way below
            if lastStage == "login" || lastStage == "appid" { return false }
        }

        running = true
        status = tr("Ανανέωση…")
        defer { running = false }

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
            "signing": signingConfig ?? NSNull(),
        ].filter { !($0.value is NSNull) }
        let json = String(data: try! JSONSerialization.data(withJSONObject: cfg), encoding: .utf8)!
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        let interactiveFlag = interactive

        let result: [String: Any] = await Task.detached(priority: .userInitiated) {
            AutoRefresh.interactiveRun = interactiveFlag
            let out = json.withCString { mr_refresh($0, autoRefreshCodeCallback, ctx) }
            let s = String(cString: out)
            mr_free(out)
            return (try? JSONSerialization.jsonObject(with: Data(s.utf8))) as? [String: Any] ?? [:]
        }.value

        lastRun = Date().timeIntervalSince1970
        if result["ok"] as? Bool == true {
            rpPort = port
            if let e = result["expires"] as? Double { storedExpiry = e }
            else if let e = result["expires"] as? Int { storedExpiry = Double(e) }
            lastError = ""
            status = tr("Έτοιμο")
            scheduleReminder()
            Self.scheduleBackground()
            return true
        }
        let stage = result["stage"] as? String ?? ""
        let err = result["error"] as? String ?? tr("Άγνωστο σφάλμα")
        lastError = Self.explain(stage: stage, error: err)
        status = lastError
        if !interactive { notify(tr("Το Muse δεν ανανεώθηκε"), lastError) }
        return false
    }

    static func explain(stage: String, error: String) -> String {
        switch stage {
        case "device":
            return tr("Δεν βρέθηκε το iPhone. Άνοιξε το LocalDevVPN και ξαναδοκίμασε.") + "\n" + error
        case "login":
            if error.localizedCaseInsensitiveContains("abort") { return tr("Ακυρώθηκε ο κωδικός 2FA.") }
            if error.contains("-20970") {
                return tr("Η Apple δεν δέχτηκε τη σύνδεση. Τρέξε μία φορά ξανά το Muse Installer στο PC με το ίδιο Apple ID, ώστε το Muse να συνδέεται όπως το iloader.") + "\n" + error
            }
            return tr("Η σύνδεση στο Apple ID απέτυχε. Έλεγξε email και κωδικό.") + "\n" + error
        case "signing":
            return tr("Λείπει το κλειδί υπογραφής. Τρέξε μία φορά ξανά το Muse Installer στο PC.") + "\n" + error
        case "sign":
            return tr("Η υπογραφή της νέας έκδοσης απέτυχε.") + "\n" + error
        case "appid":
            return tr("Το Muse δεν βρέθηκε σε αυτό το Apple ID. Βάλε το Apple ID με το οποίο εγκαταστάθηκε.") + "\n" + error
        default:
            return error
        }
    }

    /// Like SideStore: remotepairingd's port on the loopback interface, via Bonjour.
    static func discoverRPPort(timeout: Double) async -> Int? {
        await withCheckedContinuation { (cont: CheckedContinuation<Int?, Never>) in
            let browser = NWBrowser(for: .bonjour(type: "_remotepairing._tcp", domain: nil), using: .tcp)
            var done = false
            let finish: (Int?) -> Void = { p in
                DispatchQueue.main.async {
                    guard !done else { return }
                    done = true
                    browser.cancel()
                    cont.resume(returning: p)
                }
            }
            browser.browseResultsChangedHandler = { results, _ in
                // only this iPhone's own daemon (seen on the loopback interface through the VPN)
                guard let r = results.first(where: { $0.interfaces.contains { $0.type == .loopback } }) else { return }
                let conn = NWConnection(to: r.endpoint, using: .tcp)
                conn.stateUpdateHandler = { st in
                    if case .ready = st, case .hostPort(_, let port) = conn.currentPath?.remoteEndpoint {
                        conn.cancel()
                        finish(Int(port.rawValue))
                    } else if case .failed = st { conn.cancel() }
                }
                conn.start(queue: .global())
            }
            browser.start(queue: .global())
            DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { finish(nil) }
        }
    }

    // MARK: - 2FA bridge (called on the refresh thread)

    nonisolated(unsafe) static var interactiveRun = true
    nonisolated(unsafe) private var answerBuffer: UnsafeMutablePointer<CChar>?

    nonisolated fileprivate func askCode(_ paramsJSON: String) -> UnsafePointer<CChar>? {
        guard AutoRefresh.interactiveRun else { return nil }
        let p = (try? JSONSerialization.jsonObject(with: Data(paramsJSON.utf8))) as? [String: Any] ?? [:]
        let nums = (p["numbers"] as? [[String: Any]] ?? []).compactMap { n -> (Int, String)? in
            guard let id = n["id"] as? Int else { return nil }
            return (id, n["numberWithDialCode"] as? String ?? n["number_with_dial_code"] as? String ?? "")
        }
        let prompt = CodePrompt(sms: p["sms"] as? Bool ?? false, numbers: nums, lastError: p["lastError"] as? String ?? p["last_error"] as? String)
        codeAnswer = nil
        Task { @MainActor in self.codePrompt = prompt }
        codeSignal.wait()
        let answer = codeAnswer
        free(answerBuffer)
        answerBuffer = nil
        guard let a = answer else { return nil }
        answerBuffer = strdup(a)
        return UnsafePointer(answerBuffer)
    }

    func submitCode(_ code: String) { answer(["code": code]) }
    func sendToDevices() { answer(["devices": true]) }
    func sendSMS(_ id: Int) { answer(["sms": id]) }
    func cancelCode() { codePrompt = nil; codeAnswer = nil; codeSignal.signal() }

    private func answer(_ obj: [String: Any]) {
        codeAnswer = String(data: try! JSONSerialization.data(withJSONObject: obj), encoding: .utf8)
        codePrompt = nil
        codeSignal.signal()
    }

    // MARK: - background + reminders

    static func registerBackground() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: taskId, using: nil) { task in
            scheduleBackground()
            let work = Task { @MainActor in
                let ok = await AutoRefresh.shared.refresh(interactive: false)
                task.setTaskCompleted(success: ok)
            }
            task.expirationHandler = { work.cancel() }
        }
    }

    static func scheduleBackground() {
        let req = BGAppRefreshTaskRequest(identifier: taskId)
        req.earliestBeginDate = Date().addingTimeInterval(12 * 3600)
        try? BGTaskScheduler.shared.submit(req)
    }

    /// One day before expiry: a reminder in case nothing else refreshed Muse.
    func scheduleReminder() {
        guard enabled, let exp = expiry else { return }
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
        center.removePendingNotificationRequests(withIdentifiers: ["ar.reminder"])
        let at = exp.addingTimeInterval(-86400)
        guard at > Date() else { return }
        let c = UNMutableNotificationContent()
        c.title = tr("Το Muse λήγει αύριο")
        c.body = tr("Άνοιξε το LocalDevVPN και μετά το Muse για να ανανεωθεί.")
        let trig = UNTimeIntervalNotificationTrigger(timeInterval: at.timeIntervalSinceNow, repeats: false)
        center.add(UNNotificationRequest(identifier: "ar.reminder", content: c, trigger: trig))
    }

    private func notify(_ title: String, _ body: String) {
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = body
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "ar.fail", content: c, trigger: nil))
    }
}

/// C callback handed to `mr_refresh` for 2FA codes.
func autoRefreshCodeCallback(_ ctx: UnsafeMutableRawPointer?, _ params: UnsafePointer<CChar>) -> UnsafePointer<CChar>? {
    guard let ctx else { return nil }
    let me = Unmanaged<AutoRefresh>.fromOpaque(ctx).takeUnretainedValue()
    return me.askCode(String(cString: params))
}

// MARK: - Shortcuts action

/// "Refresh Muse" for the Shortcuts app. A daily Personal Automation running this
/// (with "Run Immediately") keeps Muse signed with no taps at all.
@available(iOS 16.0, *)
struct RefreshMuseIntent: AppIntent {
    static var title: LocalizedStringResource = "Refresh Muse"
    static var description = IntentDescription("Renews Muse's 7-day signature on this iPhone (LocalDevVPN must be on).")
    static var openAppWhenRun = false

    @Parameter(title: "Even if not due", default: false)
    var force: Bool

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let ar = AutoRefresh.shared
        let ok = await ar.refresh(force: force, interactive: false)
        // then a newer version, if there is one (best effort: iOS may stop a long run)
        await ar.autoUpdateIfNeeded(interactive: false)
        let msg: String
        if ok, let d = ar.expiry {
            msg = tr("Το Muse ισχύει ως \(d.formatted(date: .abbreviated, time: .shortened))")
        } else {
            msg = ar.lastError.isEmpty ? tr("Δεν χρειάζεται ανανέωση ακόμα") : ar.lastError
        }
        return .result(value: msg)
    }
}

@available(iOS 16.0, *)
struct MuseShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: RefreshMuseIntent(), phrases: ["Refresh \(.applicationName)"], shortTitle: "Refresh Muse", systemImageName: "arrow.clockwise")
    }
}

// MARK: - Keychain

/// The Apple ID password for auto-refresh (separate from the login token in API.swift).
enum SecretStore {
    private static let service = "space.usemuse.muse.refresh"
    static func write(_ key: String, _ value: String) {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: key]
        SecItemDelete(q as CFDictionary)
        guard !value.isEmpty else { return }
        var add = q
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }

    static func read(_ key: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: key,
                                kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
}
