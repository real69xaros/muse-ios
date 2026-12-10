import SwiftUI
import UniformTypeIdentifiers

/// Settings → Auto-refresh: keeps Muse signed every 7 days without a PC.
struct AutoRefreshView: View {
    @ObservedObject var ar = AutoRefresh.shared
    @AppStorage("ar.enabled") private var enabled = false
    @AppStorage("ar.email") private var email = ""
    @State private var password = AutoRefresh.shared.password
    @State private var importing = false
    @State private var checkResult: String?
    @State private var showAdvanced = false
    @AppStorage("ar.anisette") private var anisette = ""
    @AppStorage("ar.autoUpdate") private var autoUpdate = true
    @State private var update: IOSRelease?
    @State private var checkingUpdate = false

    var body: some View {
        Form {
            Section {
                statusRow
                if let last = ar.lastRefresh {
                    LabeledContent(tr("Τελευταία ανανέωση"), value: last.formatted(date: .abbreviated, time: .shortened))
                }
                vpnRow
                if !ar.lastError.isEmpty {
                    errorBlock
                }
                Button {
                    Task { await ar.refresh(force: true) }
                } label: {
                    HStack {
                        Label(ar.running ? tr("Ανανέωση…") : tr("Ανανέωση τώρα"), systemImage: "arrow.clockwise")
                        if ar.running { Spacer(); ProgressView() }
                    }
                }
                .disabled(ar.running || !ar.ready)
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text(tr("Με δωρεάν Apple ID το Muse θέλει νέα υπογραφή κάθε 7 ημέρες. Αυτό γίνεται εδώ στο κινητό, χωρίς υπολογιστή."))
                    if let u = URL(string: "sidestore://"), UIApplication.shared.canOpenURL(u) {
                        Text(tr("Έχεις SideStore: αυτό ήδη ανανεώνει και ενημερώνει το Muse, οπότε δεν χρειάζεται να ενεργοποιήσεις τίποτα εδώ."))
                    }
                }
            }

            Section {
                Toggle(tr("Αυτόματη ανανέωση"), isOn: $enabled)
                    .onChange(of: enabled) { on in
                        if on { ar.scheduleReminder(); AutoRefresh.scheduleBackground() }
                    }
                TextField(tr("Apple ID (email)"), text: $email)
                    .textContentType(.username).keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                if let fix = AutoRefresh.emailTypo(email) {
                    Button {
                        email = fix
                    } label: {
                        Label(tr("Μήπως εννοείς \(fix); Πάτα για διόρθωση."), systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote).foregroundColor(.orange)
                    }
                }
                SecureField(tr("Κωδικός Apple ID"), text: $password)
                    .textContentType(.password)
                    .onSubmit { ar.password = password }
                    .onChange(of: password) { ar.password = $0 }
            } header: {
                Text("Apple ID")
            } footer: {
                Text(tr("Το ίδιο Apple ID με το οποίο εγκαταστάθηκε το Muse. Ο κωδικός μένει μόνο στο Keychain του κινητού και πηγαίνει μόνο στην Apple."))
            }

            Section {
                if let url = AutoRefresh.wireGuardFile() {
                    ShareLink(item: url) {
                        Label(tr("Πρόσθεσε το tunnel στο WireGuard"), systemImage: "plus.circle.fill")
                    }
                }
                Link(destination: AutoRefresh.wireGuardAppStore) {
                    Label(tr("Κατέβασε το WireGuard (δωρεάν)"), systemImage: "arrow.down.app")
                }
            } header: {
                Text("WireGuard")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(tr("1. Κατέβασε το WireGuard από το App Store."))
                    Text(tr("2. Πάτα «Πρόσθεσε το tunnel στο WireGuard», διάλεξε WireGuard και μετά «Allow»."))
                    Text(tr("3. Στο WireGuard άνοιξε τον διακόπτη του «Muse». Μπορεί να μένει μόνιμα ανοιχτό: περνάει από εκεί μόνο η σύνδεση του Muse με το iPhone, όχι το internet."))
                }
            }

            Section {
                if let kind = ar.pairingKind {
                    Label(tr("Pairing file: \(kind)"), systemImage: "checkmark.seal.fill").foregroundColor(.green)
                } else {
                    Label(tr("Δεν υπάρχει pairing file"), systemImage: "exclamationmark.triangle.fill").foregroundColor(.orange)
                }
                Button { importing = true } label: { Label(tr("Εισαγωγή pairing file"), systemImage: "doc.badge.plus") }
                Button {
                    checkResult = tr("Έλεγχος…")
                    Task { checkResult = await checkDevice() }
                } label: { Label(tr("Έλεγχος σύνδεσης με το iPhone"), systemImage: "antenna.radiowaves.left.and.right") }
                .disabled(ar.pairingFile == nil)
                if let r = checkResult { Text(r).font(.footnote).foregroundColor(Theme.muted) }
            } header: {
                Text(tr("Σύνδεση"))
            } footer: {
                Text(tr("Χρειάζεται το tunnel «Muse» ανοιχτό στη δωρεάν εφαρμογή WireGuard. Το pairing file το βάζει μόνο του το Muse Installer στο PC, αλλιώς εισάγεται από εδώ."))
            }

            Section {
                Toggle(tr("Αυτόματες ενημερώσεις"), isOn: $autoUpdate)
                if ar.signing != nil {
                    Label(tr("Κλειδί υπογραφής: εντάξει"), systemImage: "key.fill").foregroundColor(.green)
                } else {
                    Label(tr("Λείπει το κλειδί υπογραφής"), systemImage: "key").foregroundColor(.orange)
                }
                if let u = update {
                    Button {
                        Task { await ar.installUpdate(u) }
                    } label: {
                        Label(tr("Εγκατάσταση του Muse \(u.version)"), systemImage: "arrow.down.app.fill")
                    }
                    .disabled(ar.running || !ar.canUpdate)
                } else {
                    Button {
                        Task {
                            checkingUpdate = true
                            update = await ar.availableUpdate()
                            checkingUpdate = false
                            if update == nil { checkResult = tr("Έχεις την τελευταία έκδοση") }
                        }
                    } label: {
                        Label(checkingUpdate ? tr("Έλεγχος…") : tr("Έλεγχος για ενημέρωση"), systemImage: "arrow.triangle.2.circlepath")
                    }
                    .disabled(checkingUpdate || ar.running)
                }
                if ar.running, !ar.status.isEmpty { Text(ar.status).font(.footnote).foregroundColor(Theme.muted) }
            } header: {
                Text(tr("Ενημερώσεις"))
            } footer: {
                Text(tr("Οι νέες εκδόσεις υπογράφονται και εγκαθίστανται εδώ στο κινητό, όταν δεν παίζει μουσική. Το Muse κλείνει για λίγο και ανοίγει στη νέα έκδοση. Το κλειδί υπογραφής το βάζει το Muse Installer στο PC."))
            }

            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text(tr("Για να γίνεται τελείως μόνο του:")).font(.subheadline.weight(.semibold))
                    Text(tr("1. Συντομεύσεις → Αυτοματισμός → Νέος → Ώρα της ημέρας (π.χ. 04:00, κάθε μέρα)."))
                    Text(tr("2. Ενέργεια: «Refresh Muse». Το tunnel «Muse» στο WireGuard μπορεί να μένει μόνιμα ανοιχτό."))
                    Text(tr("3. Διάλεξε «Εκτέλεση αμέσως»."))
                }
                .font(.footnote)
            } header: {
                Text(tr("Συντομεύσεις"))
            }

            Section {
                DisclosureGroup(tr("Για προχωρημένους"), isExpanded: $showAdvanced) {
                    TextField(tr("Anisette server (κενό = προεπιλογή)"), text: $anisette)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().font(.footnote)
                    LabeledContent("Bundle ID", value: Bundle.main.bundleIdentifier ?? "-").font(.footnote)
                }
            }
        }
        .navigationTitle(tr("Αυτόματη ανανέωση"))
        .task {
            _ = await ar.checkVPN()
            update = await ar.availableUpdate()
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.propertyList, .xml, .data]) { res in
            if case .success(let url) = res {
                checkResult = ar.importPairing(from: url) ? tr("Το pairing file αποθηκεύτηκε") : tr("Δεν είναι έγκυρο pairing file")
            }
        }
    }

    @ViewBuilder private var vpnRow: some View {
        if let on = ar.vpnOn {
            Label(on ? tr("WireGuard: συνδεδεμένο") : tr("WireGuard: δεν είναι ανοιχτό"),
                  systemImage: on ? "lock.shield.fill" : "exclamationmark.triangle.fill")
                .foregroundColor(on ? .green : .orange).font(.subheadline)
        }
    }

    /// Guided message, details for support, and the Discord button.
    @ViewBuilder private var errorBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            let lines = ar.lastError.components(separatedBy: "\n")
            Text(lines.first ?? "").font(.subheadline.weight(.semibold)).foregroundColor(.red)
            ForEach(Array(lines.dropFirst().enumerated()), id: \.offset) { _, l in
                Text(l).font(.footnote)
            }
            if !ar.lastDetail.isEmpty {
                DisclosureGroup(tr("Λεπτομέρειες")) {
                    Text(ar.lastDetail).font(.caption2.monospaced()).foregroundColor(Theme.muted).textSelection(.enabled)
                    Button(tr("Αντιγραφή λεπτομερειών")) {
                        UIPasteboard.general.string = "Muse \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "") · \(ar.lastStage)\n\(ar.lastDetail)"
                    }.font(.footnote)
                }.font(.footnote)
            }
            Link(destination: AutoRefresh.supportURL) {
                Label(tr("Υποστήριξη στο Discord"), systemImage: "bubble.left.and.bubble.right.fill")
            }.font(.footnote.weight(.semibold))
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder private var statusRow: some View {
        if let d = ar.daysLeft, let exp = ar.expiry {
            let color: Color = d > 3 ? .green : d > 1 ? .orange : .red
            VStack(alignment: .leading, spacing: 4) {
                Label(d > 0 ? tr("Ισχύει για \(Int(d.rounded(.down))) ημέρες ακόμα") : tr("Έληξε"), systemImage: d > 0 ? "checkmark.shield.fill" : "xmark.shield.fill")
                    .foregroundColor(color).font(.headline)
                Text(tr("Λήγει: \(exp.formatted(date: .abbreviated, time: .shortened))")).font(.footnote).foregroundColor(Theme.muted)
            }
        } else {
            Label(tr("Άγνωστη λήξη (εγκατάσταση χωρίς profile)"), systemImage: "questionmark.circle")
        }
    }

    private func checkDevice() async -> String {
        let port = await AutoRefresh.discoverRPPort(timeout: 2) ?? 49152
        let cfg: [String: Any] = ["data_dir": AutoRefresh.dataDir.path, "email": "", "password": "", "bundle_id": "",
                                  "pairing_file": ar.pairingFile ?? "", "device_ip": "10.7.0.1", "rp_port": port]
        let json = String(data: try! JSONSerialization.data(withJSONObject: cfg), encoding: .utf8)!
        let r: [String: Any] = await Task.detached {
            let out = json.withCString { mr_check_device($0) }
            let s = String(cString: out)
            mr_free(out)
            return (try? JSONSerialization.jsonObject(with: Data(s.utf8))) as? [String: Any] ?? [:]
        }.value
        if r["ok"] as? Bool == true { return tr("Η σύνδεση δουλεύει ✓") }
        return AutoRefresh.explain(stage: "device", error: r["error"] as? String ?? "")
    }
}

/// Apple's 2FA code prompt during a refresh.
struct CodeSheet: View {
    let prompt: AutoRefresh.CodePrompt
    @State private var code = ""
    @ObservedObject var ar = AutoRefresh.shared

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(tr("Κωδικός 6 ψηφίων"), text: $code)
                        .keyboardType(.numberPad).textContentType(.oneTimeCode).font(.title2.monospacedDigit())
                    Button(tr("Συνέχεια")) { ar.submitCode(code) }.disabled(code.count < 6)
                } footer: {
                    Text(prompt.sms ? tr("Η Apple έστειλε κωδικό με SMS.") : tr("Η Apple έστειλε κωδικό στις συσκευές σου."))
                }
                if let e = prompt.lastError, !e.isEmpty {
                    Text(e).foregroundColor(.red).font(.footnote)
                }
                Section {
                    Button(tr("Στείλε στις συσκευές μου")) { ar.sendToDevices() }
                    ForEach(prompt.numbers, id: \.id) { n in
                        Button(tr("SMS στο \(n.number)")) { ar.sendSMS(n.id) }
                    }
                }
            }
            .navigationTitle(tr("Κωδικός Apple ID"))
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(tr("Άκυρο")) { ar.cancelCode() } } }
        }
        .interactiveDismissDisabled()
    }
}

/// Shows Apple's 2FA prompt whenever an auto-refresh needs it.
struct AutoRefreshPrompt: ViewModifier {
    @ObservedObject var ar = AutoRefresh.shared
    func body(content: Content) -> some View {
        content
            .background(Color.clear.sheet(item: $ar.codePrompt) { p in CodeSheet(prompt: p) })
            .alert(tr("Το Muse λήγει σύντομα"), isPresented: $ar.expiryWarning) {
                Button(tr("Ανανέωση τώρα")) { Task { await ar.refresh(force: true) } }
                Button(tr("Αργότερα"), role: .cancel) {}
            } message: {
                Text(ar.lastError.isEmpty
                     ? tr("Άνοιξε το tunnel «Muse» στο WireGuard και πάτα «Ανανέωση τώρα», αλλιώς το Muse θα σταματήσει να ανοίγει όταν λήξει.")
                     : ar.lastError)
            }
    }
}
