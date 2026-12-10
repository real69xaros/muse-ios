import SwiftUI
import PhotosUI

/* ---------------- profile ---------------- */

struct ProfileView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var player: Player
    @EnvironmentObject var social: SocialStore
    @EnvironmentObject var router: Router
    let userId: String
    @State private var profile: Profile?
    @State private var failed = false
    @State private var busy = false
    @State private var editing = false
    @State private var pickPinned = false
    @State private var sendSong = false
    @State private var sendPlaylist = false
    @State private var confirmBlock = false

    var body: some View {
        Group {
            if let p = profile {
                content(p)
            } else if failed {
                SocialEmpty(icon: "person.fill.questionmark", title: tr("Το προφίλ δεν βρέθηκε"))
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.bg)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: social.tick) { await load() }
        .refreshable { await load() }
        .playerInset()
    }

    private func load() async {
        do {
            profile = try await social.profile(userId)
            failed = false
        } catch {
            if profile == nil { failed = true }
        }
    }

    @ViewBuilder
    private func content(_ p: Profile) -> some View {
        let lib = store.library
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header(p)
                if let l = p.listening, let t = lib.byId[l.trackId] {
                    SectionTitle(title: l.live ? tr("Ακούει τώρα") : tr("Άκουσε τελευταία"))
                    listeningCard(p, l, t)
                }
                let pinned = (p.isMe ? social.me.pinnedTrackId : nil) ?? p.pinnedTrackId
                if let pid = pinned, let t = lib.byId[pid] {
                    HStack {
                        SectionTitle(title: tr("Καρφιτσωμένο τραγούδι"))
                        if p.isMe {
                            Button(tr("Αλλαγή")) { pickPinned = true }
                                .font(.subheadline.weight(.semibold)).padding(.trailing, 16).padding(.top, 22)
                        }
                    }
                    TrackRow(track: t, onTap: { player.playTrack(t, in: [t], context: p.name) })
                        .padding(.horizontal, 16)
                } else if p.isMe {
                    Button { pickPinned = true } label: {
                        Label(tr("Καρφίτσωσε ένα τραγούδι στο προφίλ σου"), systemImage: "pin")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(14)
                            .background(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.muted.opacity(0.4), style: StrokeStyle(lineWidth: 1, dash: [5])))
                    }
                    .buttonStyle(.plain)
                    .foregroundColor(.white)
                    .padding(.horizontal, 16)
                    .padding(.top, 18)
                }
                let top = p.topTracks.compactMap { lib.byId[$0.trackId] }
                if !top.isEmpty {
                    SectionTitle(title: tr("Top 10 αυτόν τον μήνα"))
                    TrackList(tracks: top, context: p.name, numbered: true)
                }
                if !p.playlists.isEmpty {
                    Shelf(title: tr("Δημόσια playlists")) {
                        ForEach(p.playlists) { pl in
                            NavigationLink(value: Route.playlist(pl.id)) {
                                Tile(title: pl.name, subtitle: tr("\(pl.trackCount) τραγούδια"), width: 140) {
                                    Cover(path: pl.imageUrl ?? pl.coverTrackId.flatMap { lib.byId[$0]?.coverUrl }, seed: pl.id, size: 140, corner: 8)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                if !p.isMe && top.isEmpty && p.playlists.isEmpty && p.listening == nil {
                    SocialEmpty(icon: "music.note", title: tr("Τίποτα να δεις ακόμα"))
                }
            }
            .padding(.bottom, 24)
        }
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) { overflow(p) }
        }
        .sheet(isPresented: $editing) { EditProfileSheet(profile: p) }
        .sheet(isPresented: $pickPinned) {
            TrackPickerSheet(title: tr("Καρφιτσωμένο τραγούδι")) { t in social.pin(t.id) }
        }
        .sheet(isPresented: $sendSong) {
            TrackPickerSheet(title: tr("Στείλε ένα τραγούδι")) { t in
                Task { if await social.send(.track(t), toUser: p.id) { Haptics.success(); store.showToast(tr("Στάλθηκε")) } }
            }
        }
        .sheet(isPresented: $sendPlaylist) {
            PlaylistPickerSheet { pl in
                Task { if await social.send(.playlist(pl, cover: store.playlistCover(pl)), toUser: p.id) { Haptics.success(); store.showToast(tr("Στάλθηκε")) } }
            }
        }
        .confirmationDialog(p.blocked ? tr("Άρση αποκλεισμού του \(p.name);") : tr("Αποκλεισμός του \(p.name);"), isPresented: $confirmBlock, titleVisibility: .visible) {
            Button(p.blocked ? tr("Άρση αποκλεισμού") : tr("Αποκλεισμός"), role: p.blocked ? nil : .destructive) {
                Task { if await social.setBlocked(p.id, !p.blocked) { await load() } }
            }
        } message: {
            if !p.blocked { Text(tr("Δεν θα μπορεί να σου στέλνει μηνύματα ούτε να βλέπει τι ακούς.")) }
        }
    }

    private func header(_ p: Profile) -> some View {
        VStack(spacing: 12) {
            Avatar(name: p.name, path: p.avatarUrl, seed: p.id, size: 118)
                .shadow(color: .black.opacity(0.4), radius: 16, y: 8)
            Text(p.name).font(.title.weight(.heavy)).foregroundColor(.white).multilineTextAlignment(.center)
            if p.followsMe && !p.isMe {
                Text(tr("Σε ακολουθεί")).font(.caption.weight(.semibold)).foregroundColor(.white)
                    .padding(.horizontal, 10).padding(.vertical, 4).background(Capsule().fill(Theme.card2))
            }
            if !p.bio.isEmpty {
                Text(p.bio).font(.subheadline).foregroundColor(.white.opacity(0.85)).multilineTextAlignment(.center).padding(.horizontal, 24)
            }
            HStack(spacing: 26) {
                NavigationLink(value: Route.people(p.id, true)) { count(p.followers, tr("Ακόλουθοι")) }
                NavigationLink(value: Route.people(p.id, false)) { count(p.following, tr("Ακολουθεί")) }
            }
            .buttonStyle(.plain)
            if p.isMe {
                Button { editing = true } label: { pill(tr("Επεξεργασία προφίλ"), filled: false) }
                    .buttonStyle(.pressable)
            } else if p.blocked {
                Button { confirmBlock = true } label: { pill(tr("Άρση αποκλεισμού"), filled: false) }
                    .buttonStyle(.pressable)
            } else {
                HStack(spacing: 10) {
                    Button {
                        busy = true
                        Haptics.tap()
                        Task {
                            if await social.setFollow(p.id, !p.isFollowing) { await load() }
                            busy = false
                        }
                    } label: { pill(p.isFollowing ? tr("Ακολουθείς") : tr("Ακολούθησε"), filled: !p.isFollowing) }
                    .buttonStyle(.pressable)
                    .disabled(busy)
                    Button {
                        Task { if let c = await social.openDM(p.id) { router.go(.chat(c.id)) } }
                    } label: { pill(tr("Μήνυμα"), filled: false) }
                    .buttonStyle(.pressable)
                    if p.isFollowing && p.followsMe {
                        Button {
                            Task {
                                if let pl = await social.openBlend(p.id) {
                                    router.go(.playlist(pl.id))
                                }
                            }
                        } label: { pill(tr("Blend"), filled: false) }
                        .buttonStyle(.pressable)
                    }
                }
            }
        }
        .padding(.top, 16)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
        .background(LinearGradient(colors: [seedColor(p.id).opacity(0.6), Theme.bg], startPoint: .top, endPoint: .bottom).ignoresSafeArea(edges: .top))
    }

    private func count(_ n: Int, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text("\(n)").font(.headline).foregroundColor(.white)
            Text(label).font(.caption).foregroundColor(Theme.muted)
        }
    }

    private func pill(_ title: String, filled: Bool) -> some View {
        Text(title)
            .font(.subheadline.weight(.bold))
            .foregroundColor(filled ? .black : .white)
            .padding(.horizontal, 20)
            .padding(.vertical, 9)
            .background(Capsule().fill(filled ? Color.white : Color.clear))
            .overlay(Capsule().stroke(Color.white.opacity(filled ? 0 : 0.6), lineWidth: 1.2))
    }

    private func listeningCard(_ p: Profile, _ l: Listening, _ t: Track) -> some View {
        HStack(spacing: 12) {
            Cover(path: t.coverUrl, seed: t.albumKey, size: 56, corner: 6)
            VStack(alignment: .leading, spacing: 3) {
                Text(t.title).font(.headline).foregroundColor(.white).lineLimit(1)
                Text(t.artist).font(.subheadline).foregroundColor(Theme.muted).lineLimit(1)
                ListeningBadge(listening: l)
            }
            Spacer()
            if let jid = l.jamId, social.jam?.id != jid {
                Button(tr("Μπες")) { Task { _ = await social.joinJam(jid) } }
                    .buttonStyle(.borderedProminent)
            } else {
                Image(systemName: "play.circle.fill").font(.largeTitle).foregroundColor(.white)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.card))
        .padding(.horizontal, 16)
        .contentShape(Rectangle())
        .onTapGesture { social.playTrack(t.id, context: p.name) }
        .contextMenu { TrackActions(track: t) }
    }

    private func overflow(_ p: Profile) -> some View {
        Menu {
            if !p.isMe && !p.blocked {
                Section {
                    Button { sendSong = true } label: { Label(tr("Στείλε ένα τραγούδι"), systemImage: "music.note") }
                    Button { sendPlaylist = true } label: { Label(tr("Στείλε ένα playlist"), systemImage: "music.note.list") }
                }
                Section {
                    if social.jam != nil {
                        Button { Task { await social.inviteToJam(userIds: [p.id]) } } label: { Label(tr("Πρόσκληση στο Jam μου"), systemImage: "person.badge.plus") }
                    } else {
                        Button { Task { await social.startJam(userIds: [p.id]) } } label: { Label(tr("Ξεκίνα ένα Jam μαζί"), systemImage: "person.2.wave.2") }
                    }
                }
            }
            if p.isMe {
                Button { pickPinned = true } label: { Label(tr("Αλλαγή καρφιτσωμένου τραγουδιού"), systemImage: "pin") }
                Button { editing = true } label: { Label(tr("Επεξεργασία προφίλ"), systemImage: "pencil") }
            } else {
                Button(role: p.blocked ? nil : .destructive) { confirmBlock = true } label: {
                    p.blocked ? Label(tr("Άρση αποκλεισμού"), systemImage: "hand.raised.slash") : Label(tr("Αποκλεισμός"), systemImage: "hand.raised")
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
    }
}

struct EditProfileSheet: View {
    @EnvironmentObject var social: SocialStore
    @Environment(\.dismiss) var dismiss
    let profile: Profile
    @State private var bio = ""
    @State private var saving = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(tr("Λίγα λόγια για σένα"), text: $bio, axis: .vertical)
                        .lineLimit(3...6)
                        .onChange(of: bio) { v in if v.count > 160 { bio = String(v.prefix(160)) } }
                } header: {
                    Text(tr("Βιογραφικό"))
                } footer: {
                    Text("\(bio.count)/160")
                }
                Section {
                    Toggle(tr("Κοινοποίηση της δραστηριότητάς μου"), isOn: Binding(get: { social.me.shareActivity }, set: { social.setShareActivity($0) }))
                } footer: {
                    Text(tr("Όταν είναι ανενεργό, οι φίλοι σου δεν βλέπουν τι ακούς."))
                }
            }
            .navigationTitle(tr("Επεξεργασία προφίλ"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("Άκυρο")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("Αποθήκευση")) {
                        saving = true
                        Task {
                            await social.setBio(bio)
                            saving = false
                            dismiss()
                        }
                    }
                    .disabled(saving)
                }
            }
            .onAppear { bio = profile.bio }
        }
        .presentationDetents([.medium, .large])
    }
}

/* ---------------- pickers ---------------- */

/// Search the library and pick a song (send a song, pinned song).
struct TrackPickerSheet: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var player: Player
    @Environment(\.dismiss) var dismiss
    let title: String
    let onPick: (Track) -> Void
    @State private var query = ""

    var body: some View {
        NavigationStack {
            let q = query.trimmingCharacters(in: .whitespaces)
            let list = tracks(q)
            List {
                if list.isEmpty {
                    SocialEmpty(icon: "magnifyingglass", title: tr("Δεν βρέθηκε τίποτα")).listRowBackground(Color.clear)
                }
                Section(q.isEmpty ? tr("Πρόσφατα") : tr("Τραγούδια")) {
                    ForEach(list) { t in
                        Button {
                            dismiss()
                            onPick(t)
                        } label: {
                            HStack(spacing: 12) {
                                Cover(path: t.coverUrl, seed: t.albumKey, size: 44, corner: 5)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(t.title).foregroundColor(.white).lineLimit(1)
                                    Text(t.artist).font(.subheadline).foregroundColor(Theme.muted).lineLimit(1)
                                }
                            }
                        }
                    }
                }
                .listRowBackground(Color.clear)
            }
            .listStyle(.plain)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: tr("Καλλιτέχνης ή τραγούδι"))
            .autocorrectionDisabled()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(tr("Άκυρο")) { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }

    /// Empty query: the current song, then recently played. Otherwise library search.
    private func tracks(_ q: String) -> [Track] {
        if !q.isEmpty { return Array(store.library.search(q).prefix(60)) }
        var out: [Track] = []
        var seen = Set<String>()
        if let c = player.current {
            out.append(c)
            seen.insert(c.id)
        }
        for id in store.recentTracks.prefix(40) where !seen.contains(id) {
            if let t = store.library.byId[id] {
                out.append(t)
                seen.insert(id)
            }
        }
        return out
    }
}

/// Pick one of my playlists (send a playlist).
struct PlaylistPickerSheet: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var social: SocialStore
    @Environment(\.dismiss) var dismiss
    let onPick: (Playlist) -> Void

    var body: some View {
        NavigationStack {
            List {
                ForEach(store.playlists + social.collab + store.saved) { p in
                    Button {
                        dismiss()
                        onPick(p)
                    } label: {
                        HStack(spacing: 12) {
                            PlaylistArt(p: p, size: 44)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(playlistTitle(p)).foregroundColor(.white).lineLimit(1)
                                Text(tr("\(p.trackIds.count) τραγούδια")).font(.caption).foregroundColor(Theme.muted)
                            }
                        }
                    }
                }
                .listRowBackground(Color.clear)
            }
            .listStyle(.plain)
            .navigationTitle(tr("Στείλε ένα playlist"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(tr("Άκυρο")) { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

/* ---------------- collaborative playlists ---------------- */

/// Who can edit a playlist: add friends as editors or admins, change roles, remove, leave.
struct CollaboratorsSheet: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var social: SocialStore
    @Environment(\.dismiss) var dismiss
    let playlist: Playlist
    @State private var data: Collaborators?
    @State private var adding = false
    @State private var addAsAdmin = false

    /// Owner, or a playlist admin (they manage editors).
    private var canManage: Bool {
        store.isOwn(playlist.id) || data?.myRole == "owner" || data?.myRole == "admin"
    }

    var body: some View {
        NavigationStack {
            List {
                if let d = data {
                    if let o = d.owner {
                        Section(tr("Ιδιοκτήτης")) { UserRow(user: o) }
                            .listRowBackground(Theme.card)
                    }
                    Section {
                        if d.collaborators.isEmpty {
                            Text(tr("Πρόσθεσε φίλους για να προσθέτουν και να αφαιρούν τραγούδια μαζί σου.")).font(.subheadline).foregroundColor(Theme.muted)
                        }
                        ForEach(d.collaborators) { u in
                            UserRow(user: u, subtitle: u.role == "admin" ? tr("Διαχειριστής") : tr("Μπορεί να επεξεργαστεί"))
                                .contextMenu {
                                    if canManage {
                                        if store.isOwn(playlist.id) || data?.myRole == "owner" {
                                            Button {
                                                Task { if await social.setCollaborator(playlist.id, u.id, admin: u.role != "admin") { await load() } }
                                            } label: {
                                                u.role == "admin" ? Label(tr("Κάνε συντάκτη"), systemImage: "pencil") : Label(tr("Κάνε διαχειριστή"), systemImage: "star")
                                            }
                                        }
                                        Button(role: .destructive) {
                                            Task { if await social.removeCollaborator(playlist.id, u.id) { await load() } }
                                        } label: { Label(tr("Αφαίρεση"), systemImage: "person.fill.xmark") }
                                    }
                                }
                                .swipeActions {
                                    if canManage {
                                        Button(role: .destructive) {
                                            Task { if await social.removeCollaborator(playlist.id, u.id) { await load() } }
                                        } label: { Label(tr("Αφαίρεση"), systemImage: "person.fill.xmark") }
                                    }
                                }
                        }
                        if canManage {
                            Button { addAsAdmin = false; adding = true } label: { Label(tr("Προσθήκη συνεργάτη"), systemImage: "person.badge.plus") }
                            if store.isOwn(playlist.id) || d.myRole == "owner" {
                                Button { addAsAdmin = true; adding = true } label: { Label(tr("Προσθήκη διαχειριστή"), systemImage: "star") }
                            }
                        }
                    } header: {
                        Text(tr("Συνεργάτες"))
                    }
                    .listRowBackground(Theme.card)
                    if !store.isOwn(playlist.id) && (d.myRole == "editor" || d.myRole == "admin") {
                        Section {
                            Button(role: .destructive) {
                                Task { if await social.removeCollaborator(playlist.id, "me") { dismiss() } }
                            } label: { Label(tr("Αποχώρηση από το playlist"), systemImage: "rectangle.portrait.and.arrow.right") }
                        }
                        .listRowBackground(Theme.card)
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.bg)
            .navigationTitle(tr("Συνεργάτες"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(tr("Τέλος")) { dismiss() } } }
            .task { await load() }
            .sheet(isPresented: $adding) {
                UserPickerSheet(title: addAsAdmin ? tr("Προσθήκη διαχειριστή") : tr("Προσθήκη συνεργάτη"), multiple: true,
                                exclude: Set((data?.collaborators ?? []).map { $0.id } + [data?.owner?.id ?? ""])) { users in
                    Task {
                        for u in users { _ = await social.setCollaborator(playlist.id, u.id, admin: addAsAdmin) }
                        await load()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func load() async {
        data = await social.collaborators(playlist.id)
    }
}

/// Drag the songs into a new order (edit mode with .onMove), then save.
struct PlaylistOrderSheet: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var social: SocialStore
    @Environment(\.dismiss) var dismiss
    let playlist: Playlist
    @State private var ids: [String] = []

    var body: some View {
        NavigationStack {
            List {
                ForEach(ids, id: \.self) { id in
                    if let t = store.library.byId[id] {
                        HStack(spacing: 12) {
                            Cover(path: t.coverUrl, seed: t.albumKey, size: 40, corner: 4)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(t.title).foregroundColor(.white).lineLimit(1)
                                Text(t.artist).font(.caption).foregroundColor(Theme.muted).lineLimit(1)
                            }
                        }
                    } else {
                        Text(tr("Μη διαθέσιμο τραγούδι")).foregroundColor(Theme.muted)
                    }
                }
                .onMove { ids.move(fromOffsets: $0, toOffset: $1) }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle(tr("Αλλαγή σειράς"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("Άκυρο")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("Αποθήκευση")) {
                        let order = ids
                        dismiss()
                        if order != playlist.trackIds { Task { await social.playlistOrder(playlist.id, order) } }
                    }
                }
            }
            .onAppear { ids = playlist.trackIds }
        }
    }
}

/* ---------------- playlist details: name, description, custom cover ---------------- */

/// Same sheet as on the PC and macOS: rename, description (max 500) and a custom cover from the
/// photo library. Apple's `PhotosPicker` needs no Info.plist usage string.
struct PlaylistEditSheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    let playlist: Playlist
    @State private var name: String
    @State private var desc: String
    @State private var photo: PhotosPickerItem?

    init(p: Playlist) {
        self.playlist = p
        _name = State(initialValue: p.name)
        _desc = State(initialValue: p.desc)
    }

    /// Always the latest copy (the cover upload updates it while the sheet is open).
    private var current: Playlist? { store.playlists.first(where: { $0.id == playlist.id }) ?? store.playlist(playlist.id) }
    private var isOwn: Bool { store.isOwn(playlist.id) }
    private var left: Int { max(0, 500 - desc.count) }
    private var changed: Bool {
        name.trimmingCharacters(in: .whitespaces) != (current?.name ?? "") || desc.trimmingCharacters(in: .whitespacesAndNewlines) != (current?.desc ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(alignment: .top, spacing: 16) {
                        ZStack(alignment: .bottomTrailing) {
                            if let p = current { PlaylistArt(p: p, size: 104) }
                            if isOwn {
                                PhotosPicker(selection: $photo, matching: .images, photoLibrary: .shared()) {
                                    Image(systemName: "camera.fill")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundColor(.white)
                                        .padding(7)
                                        .background(Circle().fill(Color.black.opacity(0.55)))
                                }
                                .buttonStyle(.plain)
                                .padding(6)
                            }
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            Text(isOwn ? tr("Πάτα την κάμερα για φωτογραφία από τη βιβλιοθήκη σου.") : tr("Μόνο ο ιδιοκτήτης μπορεί να αλλάξει τη φωτογραφία."))
                                .font(.caption).foregroundColor(Theme.muted)
                            if isOwn && current?.imageUrl != nil {
                                Button(tr("Αφαίρεση φωτογραφίας"), role: .destructive) { store.removePlaylistCover(playlist.id) }
                                    .font(.caption.weight(.semibold))
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
                Section(tr("Όνομα")) {
                    TextField(tr("Όνομα playlist"), text: $name)
                        .disabled(!isOwn)
                        .onChange(of: name) { v in if v.count > 100 { name = String(v.prefix(100)) } }
                }
                Section {
                    ZStack(alignment: .topLeading) {
                        if desc.isEmpty {
                            Text(tr("Γράψε λίγα λόγια για αυτό το playlist…"))
                                .foregroundColor(Theme.muted.opacity(0.7)).padding(.top, 8).padding(.leading, 5)
                        }
                        TextEditor(text: $desc)
                            .frame(minHeight: 96)
                            .opacity(desc.isEmpty ? 0.25 : 1)
                            .scrollContentBackground(.hidden)
                            .disabled(!isOwn)
                            .onChange(of: desc) { v in if v.count > 500 { desc = String(v.prefix(500)) } }
                    }
                } header: {
                    Text(tr("Περιγραφή playlist"))
                } footer: {
                    Text(tr("{} χαρακτήρες ακόμα").replacingOccurrences(of: "{}", with: String(left)))
                }
            }
            .navigationTitle(tr("Λεπτομέρειες playlist"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("Άκυρο")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("Αποθήκευση")) {
                        if !name.trimmingCharacters(in: .whitespaces).isEmpty { store.renamePlaylist(playlist.id, name) }
                        store.setPlaylistDescription(playlist.id, desc)
                        dismiss()
                    }
                    .disabled(!isOwn || !changed)
                }
            }
        }
        .task(id: photo) {
            guard let photo, let data = try? await photo.loadTransferable(type: Data.self) else { return }
            store.uploadPlaylistCover(playlist.id, data)
        }
    }
}
