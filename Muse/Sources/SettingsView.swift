import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var social: SocialStore
    @EnvironmentObject var router: Router
    @EnvironmentObject var player: Player
    @ObservedObject var dl = Downloads.shared
    @Environment(\.openURL) var openURL
    @State private var name = ""
    @State private var editingName = false
    @State private var confirmLogout = false
    @State private var confirmClear = false
    @State private var checking = false
    @State private var cacheCleared = false
    @State private var showEQ = false
    @State private var exportURL: ExportFile?
    @State private var exporting = false
    @ObservedObject private var eq = Equalizer.shared

    /// The sideloading store on this phone: SideStore if installed, else AltStore (same source format).
    private var sideStore: (name: String, scheme: String) {
        if let u = URL(string: "sidestore://"), UIApplication.shared.canOpenURL(u) { return ("SideStore", "sidestore") }
        return ("AltStore", "altstore")
    }

    var body: some View {
        Form {
            // ---------- account ----------
            Section(tr("Λογαριασμός")) {
                HStack(spacing: 14) {
                    Cover(path: store.avatarUrl, seed: store.user?.id ?? "u", size: 58, circle: true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(store.user?.name ?? "").font(.headline)
                        Text(store.user?.email ?? "").font(.subheadline).foregroundColor(Theme.muted)
                    }
                    Spacer()
                    Button(tr("Επεξεργασία")) {
                        name = store.user?.name ?? ""
                        editingName = true
                    }
                    .font(.subheadline.weight(.semibold))
                }
            }

            // ---------- friends ----------
            Section {
                NavigationLink(value: Route.profile(store.user?.id ?? "me")) {
                    Label(tr("Το προφίλ μου"), systemImage: "person.crop.circle")
                }
                Toggle(tr("Κοινοποίηση της δραστηριότητάς μου"), isOn: Binding(get: { social.me.shareActivity }, set: { social.setShareActivity($0) }))
            } header: {
                Text(tr("Φίλοι"))
            } footer: {
                Text(tr("Όταν είναι ανενεργό, οι φίλοι σου δεν βλέπουν τι ακούς."))
            }

            // ---------- Discord (status shown from PC / Android, also with Discord closed) ----------
            Section {
                switch store.discordLinked {
                case nil:
                    Text(tr("Έλεγχος…")).foregroundColor(Theme.muted)
                case .some(let name) where !name.isEmpty:
                    Toggle(tr("Δείξε στο Discord τι ακούω"), isOn: Binding(get: { store.discordStatusOn }, set: { store.setDiscordStatus($0) }))
                    Text(name == "-" ? tr("Συνδεδεμένος. Το status σου φαίνεται και με κλειστό το Discord, σε όλες τις συσκευές.") : tr("Συνδεδεμένος ως \(name). Το status σου φαίνεται και με κλειστό το Discord, σε όλες τις συσκευές."))
                        .font(.subheadline)
                    Button(tr("Αποσύνδεση"), role: .destructive) { store.unlinkDiscord() }
                default:
                    if store.discordLinking {
                        Text(tr("Ολοκλήρωσε τη σύνδεση στον browser που άνοιξε…")).foregroundColor(Theme.muted)
                    } else {
                        Button { store.linkDiscord { openURL($0) } } label: { Label(tr("Σύνδεση λογαριασμού Discord"), systemImage: "link") }
                    }
                }
            } header: {
                Text("Discord")
            } footer: {
                Text(tr("Σύνδεσε τον λογαριασμό σου στο Discord για να φαίνεται τι ακούς και με κλειστό το Discord, από υπολογιστή και κινητό."))
            }
            .task { await store.refreshDiscordLink() }

            // ---------- Prentzas ID (extra sign-in method, same flow as Discord link) ----------
            Section {
                switch store.prentzasLinked {
                case nil:
                    Text(tr("Έλεγχος…")).foregroundColor(Theme.muted)
                case .some(true):
                    Text(tr("Συνδεδεμένο. Μπορείς να συνδέεσαι στο Muse με Prentzas ID."))
                        .font(.subheadline)
                    Button(tr("Αποσύνδεση"), role: .destructive) { store.unlinkPrentzas() }
                default:
                    if store.prentzasLinking {
                        Text(tr("Ολοκλήρωσε τη σύνδεση στον browser που άνοιξε…")).foregroundColor(Theme.muted)
                    } else {
                        Button { store.linkPrentzas { openURL($0) } } label: {
                            Label(tr("Σύνδεση Prentzas ID"), systemImage: "link")
                        }
                    }
                }
            } header: {
                Text("Prentzas ID")
            } footer: {
                Text(tr("Σύνδεσε το Prentzas ID σου ως επιπλέον τρόπο σύνδεσης σε αυτόν τον λογαριασμό."))
            }
            .task { await store.refreshPrentzasLink() }

            // ---------- updates ----------
            Section(tr("Ενημερώσεις")) {
                if let u = store.update {
                    VStack(alignment: .leading, spacing: 6) {
                        Label(tr("Νέα έκδοση \(u.version)"), systemImage: "arrow.down.app.fill").font(.headline).foregroundColor(Theme.accent2)
                        if let n = u.notes, !n.isEmpty { Text(n).font(.subheadline).foregroundColor(Theme.muted) }
                    }
                    if let src = u.altstore, let url = URL(string: sideStore.scheme + "://source?url=" + enc(src)) {
                        Button { openURL(url) } label: { Label(tr("Ενημέρωση με \(sideStore.name)"), systemImage: "square.and.arrow.down") }
                    }
                    if let url = URL(string: API.shared.urlString(u.url)) {
                        Button { openURL(url) } label: { Label(tr("Λήψη του .ipa"), systemImage: "arrow.down.circle") }
                    }
                } else {
                    LabeledContent(tr("Έκδοση"), value: store.appVersion)
                }
                Button {
                    checking = true
                    Task {
                        await store.checkUpdate()
                        checking = false
                        if store.update == nil { store.showToast(tr("Έχεις την τελευταία έκδοση")) }
                    }
                } label: {
                    HStack {
                        Text(checking ? tr("Έλεγχος…") : tr("Έλεγχος για ενημερώσεις"))
                        if checking { Spacer(); ProgressView() }
                    }
                }
                .disabled(checking)
                Text(tr("Με το SideStore ή το AltStore οι νέες εκδόσεις εγκαθίστανται μόνες τους: πρόσθεσε μία φορά την πηγή του Muse από το κουμπί «Ενημέρωση με…».")).font(.footnote).foregroundColor(Theme.muted)
            }

            // ---------- appearance ----------
            Section(tr("Εμφάνιση")) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 14) {
                    ForEach(Theme.presets, id: \.id) { p in
                        Button {
                            store.setTheme(ThemePref(preset: p.id, a1: p.a1, a2: p.a2, tint: store.theme.tint))
                        } label: {
                            VStack(spacing: 6) {
                                ZStack {
                                    Circle().fill(LinearGradient(colors: [Color(hex: p.a1), Color(hex: p.a2)], startPoint: .topLeading, endPoint: .bottomTrailing))
                                        .frame(width: 44, height: 44)
                                    if store.theme.preset == p.id {
                                        Image(systemName: "checkmark").font(.headline.weight(.bold)).foregroundColor(.white)
                                    }
                                }
                                .overlay(Circle().stroke(Color.white, lineWidth: store.theme.preset == p.id ? 2 : 0).padding(-3))
                                Text(tr(p.name)).font(.caption2).foregroundColor(Theme.muted).lineLimit(1)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 6)
                customAccents
                Toggle(tr("Χρώμα και στο φόντο"), isOn: Binding(get: { store.theme.tint }, set: { v in
                    var t = store.theme
                    t.tint = v
                    store.setTheme(t)
                }))
                Picker(tr("Γλώσσα"), selection: Binding(get: { store.lang }, set: { store.setLanguage($0) })) {
                    ForEach(L10n.languages, id: \.code) { l in Text(l.name).tag(l.code) }
                }
            }
    
            // ---------- sound ----------
            Section(tr("Ήχος")) {
                Button { showEQ = true } label: {
                    HStack {
                        Label("Equalizer", systemImage: "slider.vertical.3")
                        Spacer()
                        Text(eq.enabled ? eq.presetName : tr("Ανενεργό")).foregroundColor(Theme.muted)
                    }
                }
            }
            .sheet(isPresented: $showEQ) { EqualizerView() }
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label("Crossfade", systemImage: "wave.3.right")
                        Spacer()
                        Text(player.crossfade == 0 ? tr("Ανενεργό") : "\(Int(player.crossfade)) s").foregroundColor(Theme.muted).monospacedDigit()
                    }
                    Slider(value: Binding(get: { player.crossfade }, set: { player.setCrossfade($0) }), in: 0...12, step: 1)
                }
            } footer: {
                Text(tr("Τα τραγούδια μπλέκονται ομαλά σαν DJ: το ένα σβήνει σιγά σιγά ενώ ξεκινάει το επόμενο. Όταν αλλάζεις τραγούδι μόνος σου, γίνεται μια γρήγορη μετάβαση."))
            }
            Section {
                Toggle(isOn: Binding(get: { store.radio }, set: { store.setRadio($0) })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Label(tr("Ραδιόφωνο"), systemImage: "dot.radiowaves.left.and.right")
                        Text(tr("Ανοιχτό από προεπιλογή: η μουσική δεν σταματάει ποτέ. Όταν τελειώνει η ουρά μπαίνουν παρόμοια τραγούδια με smart επιλογή. Κλείσ' το για να σταματάει στο τέλος. Η επιλογή συγχρονίζεται σε όλες τις συσκευές σου.")).font(.footnote).foregroundColor(Theme.muted)
                    }
                }
            }

            // ---------- downloads ----------
            Section(tr("Λήψεις & offline")) {
                Button { router.go(.downloads) } label: {
                    HStack {
                        Label(tr("Λήψεις"), systemImage: "arrow.down.circle.fill")
                        Spacer()
                        Text(tr("\(dl.count) τραγούδια · \(fmtBytes(dl.bytes))")).foregroundColor(Theme.muted)
                    }
                }
                if let p = dl.progressText {
                    Text(p).font(.subheadline).foregroundColor(Theme.accent2)
                }
                Toggle(isOn: Binding(get: { store.offlineForced }, set: { store.setOfflineForced($0) })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Offline mode")
                        Text(tr("Παίζουν μόνο τα κατεβασμένα τραγούδια, χωρίς καμία σύνδεση, μέχρι να το κλείσεις (και μετά από επανεκκίνηση).")).font(.footnote).foregroundColor(Theme.muted)
                    }
                }
                Toggle(isOn: Binding(get: { store.dataSaver }, set: { store.setDataSaver($0) })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(tr("Εξοικονόμηση δεδομένων"))
                        Text(tr("Τα τραγούδια που δεν έχεις κατεβάσει παίζουν σε 128 kbps αντί για την αρχική ποιότητα: περίπου 1 MB ανά λεπτό. Τα κατεβασμένα παίζουν πάντα από τη συσκευή.")).font(.footnote).foregroundColor(Theme.muted)
                    }
                }
                Text(tr("Κατέβασε albums, playlists ή τα Αγαπημένα με το ⬇. Τα τραγούδια μένουν στον ιδιωτικό χώρο της εφαρμογής και παίζουν και χωρίς internet.")).font(.footnote).foregroundColor(Theme.muted)
                if dl.count > 0 || dl.busy {
                    Button(tr("Διαγραφή όλων"), role: .destructive) { confirmClear = true }
                }
            }

            // ---------- library ----------
            Section(tr("Βιβλιοθήκη")) {
                LabeledContent(tr("Τραγούδια"), value: "\(store.library.tracks.count)")
                LabeledContent(tr("Καλλιτέχνες"), value: "\(store.library.artists.count)")
                LabeledContent("Albums", value: "\(store.library.albums.count)")
                Button(tr("Επαναφόρτωση βιβλιοθήκης")) { Task { await store.loadLibrary() } }
                Button(cacheCleared ? tr("Έγινε") : tr("Καθαρισμός προσωρινής μνήμης εικόνων")) {
                    API.shared.session.configuration.urlCache?.removeAllCachedResponses()
                    ImageLoader.shared.clear()
                    cacheCleared = true
                }
                Button {
                    guard !exporting else { return }
                    exporting = true
                    Task {
                        defer { exporting = false }
                        do {
                            let data = try await API.shared.exportData()
                            let url = FileManager.default.temporaryDirectory.appendingPathComponent("muse-data.json")
                            try data.write(to: url, options: .atomic)
                            exportURL = ExportFile(url: url)
                        } catch {
                            store.showToast(error.localizedDescription)
                        }
                    }
                } label: {
                    HStack {
                        Label(tr("Τα δεδομένα σου (GDPR JSON)"), systemImage: "square.and.arrow.down")
                        if exporting { Spacer(); ProgressView() }
                    }
                }
                .disabled(exporting)
            }

            // ---------- legal & support (pages on usemuse.space) ----------
            Section {
                Link(destination: URL(string: "https://usemuse.space/terms")!) { Label(tr("Όροι χρήσης"), systemImage: "doc.text") }
                Link(destination: URL(string: "https://usemuse.space/privacy")!) { Label(tr("Απόρρητο"), systemImage: "hand.raised") }
                Link(destination: URL(string: "https://usemuse.space/copyright")!) { Label(tr("Πνευματικά δικαιώματα"), systemImage: "c.circle") }
                Link(destination: URL(string: "https://usemuse.space/contact")!) { Label(tr("Επικοινωνία & υποστήριξη"), systemImage: "envelope") }
                Link(destination: URL(string: "https://usemuse.space/delete-account")!) { Label(tr("Διαγραφή λογαριασμού"), systemImage: "trash") }
                    .foregroundStyle(.red)
            } header: {
                Text(tr("Νομικά & υποστήριξη"))
            } footer: {
                Text(tr("Σβήνει τον λογαριασμό και όλα τα δεδομένα του σε όλες τις συσκευές. Εκεί μπορείς να κατεβάσεις και αντίγραφο των δεδομένων σου."))
            }

            // ---------- 7-day signature (free Apple ID) ----------
            Section {
                NavigationLink { AutoRefreshView() } label: {
                    HStack {
                        Label(tr("Αυτόματη ανανέωση"), systemImage: "arrow.triangle.2.circlepath")
                        Spacer()
                        if let d = AutoRefresh.shared.daysLeft {
                            Text(d > 0 ? tr("\(Int(d.rounded(.down))) ημ.") : tr("Έληξε"))
                                .foregroundColor(d > 3 ? Theme.muted : .orange)
                        }
                    }
                }
            } footer: {
                Text(tr("Ανανεώνει την υπογραφή των 7 ημερών εδώ στο κινητό, χωρίς υπολογιστή."))
            }

            // ---------- about ----------
            Section(tr("Σχετικά")) {
                LabeledContent("Muse για iPhone", value: store.appVersion)
                Link(destination: URL(string: "https://usemuse.space")!) { Label("usemuse.space", systemImage: "globe") }
                Button(tr("Αποσύνδεση"), role: .destructive) { confirmLogout = true }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.bg)
        .navigationTitle(tr("Ρυθμίσεις"))
        .alert(tr("Το όνομά σου"), isPresented: $editingName) {
            TextField(tr("Όνομα"), text: $name)
            Button(tr("Αποθήκευση")) { store.rename(name) }
            Button(tr("Άκυρο"), role: .cancel) {}
        }
        .confirmationDialog(tr("Αποσύνδεση από το Muse;"), isPresented: $confirmLogout, titleVisibility: .visible) {
            Button(tr("Αποσύνδεση"), role: .destructive) { store.logout() }
        }
        .confirmationDialog(tr("Θα διαγραφούν όλα τα κατεβασμένα τραγούδια από το κινητό. Μπορείς να τα κατεβάσεις ξανά όποτε θέλεις."), isPresented: $confirmClear, titleVisibility: .visible) {
            Button(tr("Διαγραφή"), role: .destructive) { dl.removeAll() }
        }
        .sheet(item: $exportURL) { f in ActivityShareSheet(items: [f.url]) }
        .playerInset()
    }

    /// "Δικό σου": two hue sliders (degrees, mapped to the fixed saturation/lightness of the PC),
    /// a preview of the gradient, and the tint switch — the same block as on desktop and Android.
    @ViewBuilder
    private var customAccents: some View {
        let th = store.theme
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text(tr("Δικό σου")).font(.subheadline.weight(.semibold)).foregroundColor(.white)
                Spacer()
                RoundedRectangle(cornerRadius: 13).fill(LinearGradient(colors: [Color(hex: th.a1), Color(hex: th.a2)], startPoint: .leading, endPoint: .trailing))
                    .frame(width: 96, height: 26)
                    .overlay(RoundedRectangle(cornerRadius: 13).stroke(Color.white.opacity(0.15)))
                if th.preset == "custom" { Image(systemName: "checkmark.circle.fill").foregroundColor(Theme.accent2) }
            }
            hueRow(tr("Χρώμα 1"), hue: Theme.hue(of: th.a1), color: Color(hex: th.a1)) { h in
                var t = th; t.a1 = Theme.hex(hue: h); t.preset = "custom"; store.setTheme(t)
            }
            hueRow(tr("Χρώμα 2"), hue: Theme.hue(of: th.a2), color: Color(hex: th.a2)) { h in
                var t = th; t.a2 = Theme.hex(hue: h); t.preset = "custom"; store.setTheme(t)
            }
        }
        .padding(.vertical, 4)
    }

    private func hueRow(_ label: String, hue: Double, color: Color, onChange: @escaping (Double) -> Void) -> some View {
        VStack(spacing: 2) {
            HStack {
                Text(label).font(.caption).foregroundColor(Theme.muted).frame(width: 74, alignment: .leading)
                Text("\(Int(hue))°").font(.caption2).foregroundColor(Theme.muted).monospacedDigit()
            }
            Slider(
                value: Binding(get: { hue }, set: { onChange($0) }),
                in: 0...360, step: 1
            )
            .tint(color)
        }
    }
}

/// `URL` isn't `Identifiable`; this lets `.sheet(item:)` present the system share sheet.
struct ExportFile: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

/// `UIActivityViewController` in SwiftUI (save to Files, AirDrop, Mail…) — used for the GDPR export.
struct ActivityShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}
