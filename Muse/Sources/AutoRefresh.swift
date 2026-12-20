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
/// the free WireGuard app (tunnel "Muse", reflected by MuseRefresh's `wg`) with the pairing file, using the Rust library in
/// `MuseRefresh/`. Nothing is reinstalled, so music keeps playing while it runs.
///
/// Triggers: opening the app, iOS background refresh, and the "Refresh Muse" Shortcuts
/// action (a daily Personal Automation makes it fully automatic).
@MainActor
final class AutoRefresh: ObservableObject {
    static let shared = AutoRefresh()
    static let taskId = "space.usemuse.muse.refresh"
    /// A processing task: iOS gives it minutes (an app refresh task gets ~30 s, too short for an
    /// Apple ID sign-in + signing), usually at night.
    static let longTaskId = "space.usemuse.muse.refresh.long"

    @AppStorage("ar.enabled") var enabled = false
    @AppStorage("ar.email") var email = ""
    /// Stage of the last failed sign/install ("login", "device", ...).
    var lastStage = ""
    @AppStorage("ar.expires") private var storedExpiry: Double = 0
    @AppStorage("ar.last") private var lastRun: Double = 0
    @AppStorage("ar.lastError") var lastError = ""
    /// The technical error behind lastError (for "Details" and support).
    @AppStorage("ar.lastDetail") var lastDetail = ""
    /// On app open: Muse expires soon and could not renew itself.
    @Published var expiryWarning = false
    @Published var vpnOn: Bool?

    static let supportURL = URL(string: "https://discord.gg/XwqKTxD5bQ")!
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

    /// Muse renews when it has 4 days or less left: a day of margin before the 3-day mark,
    /// so a missed night (VPN off, no internet) still leaves time.
    var due: Bool { (daysLeft ?? 0) <= 4 }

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
        // Keep the background runs and the expiry reminders booked on every call: they used to
        // be booked only after a successful refresh, so a Muse that was never refreshed by hand
        // never refreshed itself either and simply expired.
        if enabled {
            scheduleReminder()
            Self.scheduleBackground()
        }
        if !force && !due { return true }

        // Everything goes through the WireGuard tunnel: say so plainly instead of a connection error.
        Self.startTunnel()
        guard await checkVPN() else {
            fail(stage: "vpn", error: "VPN not connected (no WireGuard tunnel to 10.7.0.1)", interactive: interactive)
            return false
        }

        // Like SideStore: re-sign the whole app with a fresh profile and reinstall it (the
        // newest version on the server). Not while music plays: reinstalling closes Muse,
        // so then only the profiles are renewed, which needs no restart.
        // (only with the user there: an unattended background run must not spend its time on a
        // reinstall that closes Muse)
        if interactive, canUpdate, !Self.isMusicPlaying(), let r = await latestRelease() {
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
            lastDetail = ""
            expiryWarning = false
            status = tr("Έτοιμο")
            scheduleReminder()
            Self.scheduleBackground()
            return true
        }
        fail(stage: result["stage"] as? String ?? "", error: result["error"] as? String ?? "unknown error", interactive: interactive)
        return false
    }

    /// Records a failed refresh/update: a guided message for the user, the raw error for support.
    func fail(stage: String, error: String, interactive: Bool) {
        lastStage = stage
        lastError = Self.explain(stage: stage, error: error)
        lastDetail = error
        status = lastError
        if !interactive { notify(tr("Το Muse δεν ανανεώθηκε"), lastError) }
    }

    /// A likely typo in the Apple ID email ("gmail.con", "gmial.com", ...): the corrected address, or nil.
    var emailTypo: String? { Self.emailTypo(email) }

    static func emailTypo(_ raw: String) -> String? {
        let e = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let at = e.lastIndex(of: "@"), at != e.startIndex else { return nil }
        let user = e[..<at]
        var domain = String(e[e.index(after: at)...])
        let fixes: [(String, String)] = [
            ("gmial.", "gmail."), ("gmai.", "gmail."), ("gamil.", "gmail."), ("gmaill.", "gmail."), ("gnail.", "gmail."),
            ("hotmial.", "hotmail."), ("hotmai.", "hotmail."), ("outlok.", "outlook."), ("iclod.", "icloud."), ("icoud.", "icloud."),
            ("yahooo.", "yahoo."), ("yaho.", "yahoo."),
        ]
        for (bad, good) in fixes where domain.hasPrefix(bad) { domain = good + domain.dropFirst(bad.count) }
        for (bad, good) in [(".con", ".com"), (".cmo", ".com"), (".comm", ".com"), (".om", ".com"), (".co", ".com")]
        where domain.hasSuffix(bad) {
            let base = domain.dropLast(bad.count)
            // ".co" is real for most domains; only the big mail providers are always ".com"
            if bad == ".co" && !["gmail", "hotmail", "outlook", "icloud", "yahoo"].contains(String(base)) { continue }
            domain = String(base) + good
            break
        }
        if !domain.contains(".") { return nil }
        let fixed = user + "@" + domain
        return fixed == e ? nil : String(fixed)
    }

    // MARK: - WireGuard loopback tunnel

    /// The tunnel to import into the WireGuard app (per-iPhone keys), once the reflector runs.
    static private(set) var wireGuardConfig: String?

    /// Starts MuseRefresh's WireGuard reflector on 127.0.0.1:51820 (idempotent).
    @discardableResult
    static func startTunnel() -> String? {
        let cfg = ["data_dir": dataDir.path]
        guard let data = try? JSONSerialization.data(withJSONObject: cfg),
              let json = String(data: data, encoding: .utf8) else { return nil }
        let out = json.withCString { mr_wg_start($0) }
        let s = String(cString: out)
        mr_free(out)
        let r = (try? JSONSerialization.jsonObject(with: Data(s.utf8))) as? [String: Any] ?? [:]
        if let c = r["config"] as? String { wireGuardConfig = c }
        return wireGuardConfig
    }

    /// "Muse.conf" for the share sheet: WireGuard imports it as a tunnel named "Muse".
    static func wireGuardFile() -> URL? {
        guard let c = startTunnel() else { return nil }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Muse.conf")
        try? c.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    static let wireGuardAppStore = URL(string: "https://apps.apple.com/app/wireguard/id1441195209")!


    /// Is the tunnel up (WireGuard, or LocalDevVPN for older setups)? It shows up as a utun interface with a 10.7.0.x
    /// address; as a fallback, try the iPhone's lockdown port through the tunnel.
    func checkVPN() async -> Bool {
        let on = Self.tunnelInterfaceUp() ? true : await Self.probe(host: "10.7.0.1", port: 62078, timeout: 1.5)
        vpnOn = on
        return on
    }

    nonisolated static func tunnelInterfaceUp() -> Bool {
        var addrs: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&addrs) == 0, let first = addrs else { return false }
        defer { freeifaddrs(addrs) }
        var cur: UnsafeMutablePointer<ifaddrs>? = first
        while let ifa = cur {
            defer { cur = ifa.pointee.ifa_next }
            let name = String(cString: ifa.pointee.ifa_name)
            guard name.hasPrefix("utun"), let sa = ifa.pointee.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET) else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0,
               String(cString: host).hasPrefix("10.7.0.") {
                return true
            }
        }
        return false
    }

    static func probe(host: String, port: UInt16, timeout: Double) async -> Bool {
        await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            let conn = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
            var done = false
            let finish: (Bool) -> Void = { ok in
                DispatchQueue.main.async {
                    guard !done else { return }
                    done = true
                    conn.cancel()
                    cont.resume(returning: ok)
                }
            }
            conn.stateUpdateHandler = { st in
                switch st {
                case .ready: finish(true)
                case .failed, .cancelled: finish(false)
                default: break
                }
            }
            conn.start(queue: .global())
            DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { finish(false) }
        }
    }

    /// After app open: warn when Muse expires within 2 days and is not renewed yet.
    func checkExpiryWarning() {
        guard enabled, !running, let d = daysLeft, d <= 2 else { return }
        expiryWarning = true
    }

    /// "What happened" + numbered steps the user can try. The raw error goes to lastDetail.
    static func explain(stage: String, error: String) -> String {
        let e = error.lowercased()
        let closeMuse = tr("Κλείσε τελείως το Muse (σύρε το προς τα πάνω από τις πρόσφατες εφαρμογές) και άνοιξέ το ξανά.")
        let vpnOn = tr("Άνοιξε το WireGuard και ενεργοποίησε το tunnel «Muse».")
        let retry = tr("Πάτα «Ανανέωση τώρα».")
        let installer = tr("Αν συνεχίζει, τρέξε μία φορά το Muse Installer στο PC με το iPhone συνδεδεμένο.")

        if e.contains("certificate") && (e.contains("max") || e.contains("too many") || e.contains("limit")) {
            return guide(tr("Το Apple ID σου έχει ήδη πολλά πιστοποιητικά."), [
                tr("Στο Muse Installer στο PC: Πιστοποιητικά → διέγραψε ένα παλιό που δεν χρησιμοποιείς."), retry])
        }
        switch stage {
        case "vpn":
            return guide(tr("Το WireGuard δεν είναι ανοιχτό."), [
                tr("Αν δεν έχεις το tunnel «Muse»: Ρυθμίσεις → Αυτόματη ανανέωση → «Πρόσθεσε το tunnel στο WireGuard»."),
                vpnOn, tr("Γύρνα στο Muse και πάτα «Ανανέωση τώρα».")])
        case "device":
            return guide(tr("Το Muse δεν βρίσκει το iPhone μέσω του WireGuard."), [
                tr("Στο WireGuard κλείσε και ξανάνοιξε το tunnel «Muse»."), closeMuse, retry,
                tr("Αν πάλι δεν το βρίσκει, τρέξε μία φορά το Muse Installer στο PC (μετά από ενημέρωση iOS μπορεί να χρειάζεται νέο pairing file).")])
        case "login":
            if e.contains("abort") {
                return guide(tr("Ακυρώθηκε ο κωδικός 2FA."), [tr("Πάτα «Ανανέωση τώρα» και βάλε τον 6ψήφιο κωδικό που έρχεται στις συσκευές σου.")])
            }
            if e.contains("has been locked") || e.contains("account is locked") || e.contains("locked for security") {
                return guide(tr("Το Apple ID είναι κλειδωμένο."), [tr("Ξεκλείδωσέ το στο appleid.apple.com."), retry])
            }
            if e.contains("timed out") || e.contains("network") || e.contains("dns") || e.contains("offline") || e.contains("connect error") {
                return guide(tr("Δεν υπάρχει σύνδεση με την Apple."), [tr("Έλεγξε ότι έχεις internet (Wi-Fi ή δεδομένα)."), tr("Ξαναδοκίμασε σε λίγα λεπτά.")])
            }
            if let fix = AutoRefresh.shared.emailTypo {
                return guide(tr("Η Apple δεν δέχτηκε τη σύνδεση."), [
                    tr("Το Apple ID μάλλον έχει τυπογραφικό λάθος. Μήπως εννοείς \(fix);"),
                    tr("Διόρθωσέ το στο πεδίο Apple ID και πάτα «Ανανέωση τώρα».")])
            }
            return guide(tr("Η Apple δεν δέχτηκε τη σύνδεση."), [
                tr("Βεβαιώσου ότι το tunnel «Muse» στο WireGuard είναι ανοιχτό."),
                closeMuse + " " + tr("Συχνά αυτό αρκεί."),
                retry,
                tr("Γράψε ξανά τον κωδικό του Apple ID με το χέρι (το ίδιο Apple ID με το Muse Installer)."),
                installer])
        case "signing":
            return guide(tr("Λείπει το κλειδί υπογραφής."), [tr("Τρέξε μία φορά το Muse Installer στο PC με το iPhone συνδεδεμένο.")])
        case "sign":
            return guide(tr("Η υπογραφή της νέας έκδοσης απέτυχε."), [closeMuse, retry, installer])
        case "appid":
            return guide(tr("Το Muse δεν βρέθηκε σε αυτό το Apple ID."), [tr("Βάλε το Apple ID με το οποίο εγκατέστησες το Muse (το ίδιο με το Muse Installer).")])
        case "download":
            return guide(tr("Η λήψη της νέας έκδοσης απέτυχε."), [tr("Έλεγξε ότι έχεις internet (Wi-Fi ή δεδομένα)."), retry])
        default:
            return guide(tr("Κάτι πήγε στραβά."), [tr("Βεβαιώσου ότι το tunnel «Muse» στο WireGuard είναι ανοιχτό."), closeMuse, retry])
        }
    }

    private static func guide(_ title: String, _ steps: [String]) -> String {
        ([title] + steps.enumerated().map { "\($0.offset + 1). \($0.element)" }
            + [tr("Αν δεν λυθεί, πάτα «Υποστήριξη στο Discord» και στείλε μας τις λεπτομέρειες.")])
            .joined(separator: "\n")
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
        for id in [taskId, longTaskId] {
            BGTaskScheduler.shared.register(forTaskWithIdentifier: id, using: nil) { task in
                // completed exactly once: by the run, or at once when iOS's time is up (the
                // signing itself cannot be stopped; iOS ends apps that overrun their task)
                let once = Once()
                let work = Task { @MainActor in
                    let ok = await AutoRefresh.shared.refresh(interactive: false)
                    scheduleBackground()
                    if once.claim() { task.setTaskCompleted(success: ok) }
                }
                task.expirationHandler = {
                    work.cancel()
                    if once.claim() { task.setTaskCompleted(success: false) }
                    Task { @MainActor in scheduleBackground() }
                }
            }
        }
    }

    /// Books both background runs for when a refresh is due (4 days before expiry), or soon
    /// when it already is. iOS picks the moment; whichever runs first renews.
    static func scheduleBackground() {
        let dueAt = AutoRefresh.shared.expiry.map { $0.addingTimeInterval(-4 * 86400) }
        let soon = Date().addingTimeInterval(15 * 60)
        let at = max(dueAt ?? soon, soon)
        let quick = BGAppRefreshTaskRequest(identifier: taskId)
        quick.earliestBeginDate = at
        try? BGTaskScheduler.shared.submit(quick)
        let long = BGProcessingTaskRequest(identifier: longTaskId)
        long.earliestBeginDate = at
        long.requiresNetworkConnectivity = true
        long.requiresExternalPower = false
        try? BGTaskScheduler.shared.submit(long)
    }

    /// Two days and one day before expiry: reminders in case nothing else refreshed Muse
    /// (a successful refresh moves them forward).
    func scheduleReminder() {
        guard enabled, let exp = expiry else { return }
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
        center.removePendingNotificationRequests(withIdentifiers: ["ar.reminder", "ar.reminder2"])
        for (id, days, title) in [("ar.reminder2", 2.0, tr("Το Muse λήγει σε 2 μέρες")), ("ar.reminder", 1.0, tr("Το Muse λήγει αύριο"))] {
            let at = exp.addingTimeInterval(-days * 86400)
            guard at > Date() else { continue }
            let c = UNMutableNotificationContent()
            c.title = title
            c.body = tr("Άνοιξε το WireGuard και μετά το Muse για να ανανεωθεί.")
            let trig = UNTimeIntervalNotificationTrigger(timeInterval: at.timeIntervalSinceNow, repeats: false)
            center.add(UNNotificationRequest(identifier: id, content: c, trigger: trig))
        }
    }

    private func notify(_ title: String, _ body: String) {
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = body
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "ar.fail", content: c, trigger: nil))
    }
}

/// True for the first caller only (thread-safe).
private final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if done { return false }
        done = true
        return true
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
    static var description = IntentDescription("Renews Muse's 7-day signature on this iPhone (the WireGuard tunnel “Muse” must be on).")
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
