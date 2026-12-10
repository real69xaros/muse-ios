import SwiftUI

@MainActor
func isPlaying(_ player: Player, context: String, ids: [String]) -> Bool {
    player.isPlaying && player.contextName == context && player.current.map { ids.contains($0.id) } == true
}

/// Collection Shuffle: if this list is already playing, only flip shuffle; otherwise shuffle-play it.
@MainActor
func shufflePlay(_ player: Player, ids: [String], context: String) {
    if isPlaying(player, context: context, ids: ids) {
        player.toggleShuffle()
    } else {
        player.setShuffle(.on)
        player.play(ids: ids, start: nil, context: context)
    }
}

/* ---------------- Album ---------------- */

struct AlbumView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var player: Player
    @EnvironmentObject var router: Router
    @EnvironmentObject var social: SocialStore
    let key: String
    @State private var color = Theme.card2

    var body: some View {
        if let al = store.library.albums[key] {
            let ids = al.tracks.map { $0.id }
            let ctx = al.title
            ScrollView {
                VStack(spacing: 0) {
                    CollectionHeader(
                        kind: al.kind, title: al.title,
                        subtitle: [al.artist, al.year.map(String.init), tr("\(al.tracks.count) τραγούδια"), fmtLong(al.duration)].compactMap { $0 }.joined(separator: " · "),
                        color: color
                    ) {
                        Cover(path: al.cover, seed: al.key, size: 230, corner: 8, loadSize: 600)
                    }
                    PlayRow(
                        shuffleOn: player.shuffle != .off, playing: isPlaying(player, context: ctx, ids: ids),
                        onShuffle: { shufflePlay(player, ids: ids, context: ctx) },
                        onPlay: { isPlaying(player, context: ctx, ids: ids) ? player.pause() : player.play(ids: ids, start: player.shuffle == .off ? 0 : nil, context: ctx) },
                        extra: AnyView(HStack(spacing: 18) {
                            DownloadButton(key: "al:" + al.key)
                            NavigationLink(value: Route.artist(al.artistKey)) {
                                Cover(path: store.library.artists[al.artistKey]?.cover, seed: al.artistKey, size: 30, circle: true)
                            }
                            if let link = MuseLink.forAlbum(al) {
                                ShareLink(item: link.webURL) {
                                    Image(systemName: "square.and.arrow.up").font(.title3).foregroundColor(Theme.muted)
                                }
                            }
                            Menu {
                                Button { player.playNext(ids) } label: { Label(tr("Αναπαραγωγή μετά"), systemImage: "text.insert") }
                                Button { player.addToQueue(ids) } label: { Label(tr("Προσθήκη στην ουρά"), systemImage: "text.badge.plus") }
                                Button { router.addToPlaylist = ids } label: { Label(tr("Προσθήκη σε playlist"), systemImage: "plus.square.on.square") }
                                Divider()
                                Button { social.sendItem = .album(al) } label: { Label(tr("Αποστολή σε φίλο"), systemImage: "paperplane") }
                            } label: {
                                Image(systemName: "ellipsis").font(.title3).foregroundColor(Theme.muted)
                            }
                        })
                    )
                    TrackList(tracks: al.tracks, context: ctx, numbered: true, showCover: false, showStreams: true)
                    let more = (store.library.artists[al.artistKey]?.albums ?? []).filter { $0 != al.key }.compactMap { store.library.albums[$0] }
                    if !more.isEmpty {
                        Shelf(title: tr("Περισσότερα από \(al.artist)")) {
                            ForEach(more) { a in AlbumTile(album: a, width: 130) }
                        }
                    }
                }
                .padding(.bottom, 24)
            }
            .task(id: ids) { await store.watchStreams(ids) }
            .modifier(CoverColor(path: al.cover, color: $color))
            .background(Theme.bg)
            .navigationBarTitleDisplayMode(.inline)
            .playerInset()
        } else {
            Text(tr("Το album δεν βρέθηκε")).foregroundColor(Theme.muted)
        }
    }
}

/* ---------------- Artist ---------------- */

struct ArtistView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var player: Player
    @EnvironmentObject var router: Router
    @EnvironmentObject var social: SocialStore
    let key: String
    @State private var color = Theme.card2
    @State private var showAllPopular = false
    @State private var showBio = false
    /// Songs by plays: sorted once per library / plays change, not on every render.
    @State private var popularMemo = Memo<[Track]>()

    var body: some View {
        if let ar = store.library.artists[key] {
            let plays = store.plays
            let popular = popularMemo.get([ObjectIdentifier(store.library), key, plays]) {
                ar.tracks.sorted { (plays[$0.id] ?? 0, $0.year ?? 0) > (plays[$1.id] ?? 0, $1.year ?? 0) }
            }
            let ids = ar.tracks.map { $0.id }
            let shown = Array(popular.prefix(showAllPopular ? 30 : 5))
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ZStack(alignment: .bottomLeading) {
                        Cover(path: ar.cover, seed: ar.key, size: UIScreen.main.bounds.width, corner: 0, loadSize: 900)
                            .frame(height: 300)
                            .clipped()
                        LinearGradient(colors: [.clear, Theme.bg], startPoint: .center, endPoint: .bottom)
                        Text(ar.name).font(.system(size: 42, weight: .heavy)).foregroundColor(.white).padding(16).lineLimit(2).minimumScaleFactor(0.5)
                    }
                    .frame(height: 300)

                    Text(tr("\(ar.tracks.count) τραγούδια στη βιβλιοθήκη σου")).font(.subheadline).foregroundColor(Theme.muted).padding(.horizontal, 16)

                    PlayRow(
                        shuffleOn: player.shuffle != .off, playing: isPlaying(player, context: ar.name, ids: ids),
                        onShuffle: { shufflePlay(player, ids: popular.map { $0.id }, context: ar.name) },
                        onPlay: { isPlaying(player, context: ar.name, ids: ids) ? player.pause() : player.play(ids: popular.map { $0.id }, start: player.shuffle == .off ? 0 : nil, context: ar.name) },
                        extra: AnyView(HStack(spacing: 16) {
                            Button { store.toggleFollow(ar.name) } label: {
                                let on = store.isFollowed(ar.name)
                                Text(on ? tr("Ακολουθείς") : tr("Ακολούθησε"))
                                    .font(.subheadline.weight(.bold))
                                    .foregroundColor(on ? Theme.accent2 : .white)
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 7)
                                    .overlay(Capsule().stroke(on ? Theme.accent2 : Color.white.opacity(0.6), lineWidth: 1.2))
                            }
                            .buttonStyle(.plain)
                            // all of the artist's songs offline (new songs download by themselves)
                            DownloadButton(key: "ar:" + ar.key)
                            ShareLink(item: MuseLink.forArtist(named: ar.name).webURL) {
                                Image(systemName: "square.and.arrow.up").font(.title3).foregroundColor(Theme.muted)
                            }
                            Menu {
                                Button {
                                    var seen = Set<String>()
                                    let all = ids.filter { seen.insert($0).inserted }
                                    router.go(.playlist(store.createPlaylist(ar.name, ids: all)))
                                } label: { Label(tr("Playlist με όλα"), systemImage: "music.note.list") }
                                Button { player.addToQueue(ids) } label: { Label(tr("Προσθήκη στην ουρά"), systemImage: "text.badge.plus") }
                                Button { router.addToPlaylist = ids } label: { Label(tr("Προσθήκη σε playlist"), systemImage: "plus.square.on.square") }
                                Divider()
                                Button { social.sendItem = .artist(ar) } label: { Label(tr("Αποστολή σε φίλο"), systemImage: "paperplane") }
                            } label: {
                                Image(systemName: "ellipsis").font(.title3).foregroundColor(Theme.muted)
                            }
                        })
                    )

                    SectionTitle(title: tr("Δημοφιλή"))
                    TrackList(tracks: shown, context: ar.name, numbered: true, showStreams: true)
                    if popular.count > 5 {
                        Button(showAllPopular ? tr("Λιγότερα") : tr("Δες περισσότερα")) { showAllPopular.toggle() }
                            .font(.subheadline.weight(.bold)).foregroundColor(Theme.muted).padding(.horizontal, 16).padding(.top, 6)
                    }

                    let albums = ar.albums.compactMap { store.library.albums[$0] }
                    if !albums.isEmpty {
                        Shelf(title: tr("Δισκογραφία")) {
                            ForEach(albums) { a in AlbumTile(album: a, width: 140) }
                        }
                    }
                    let appears = ar.appears.compactMap { store.library.albums[$0] }
                    if !appears.isEmpty {
                        Shelf(title: tr("Εμφανίζεται σε")) {
                            ForEach(appears) { a in AlbumTile(album: a, width: 140) }
                        }
                    }

                    SectionTitle(title: tr("Σχετικά"))
                    let bio = store.artistInfo[ar.name]?.bio.flatMap { $0.isEmpty ? nil : $0 } ?? fallbackBio(ar)
                    Button { showBio = true } label: {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(tr("\(ar.tracks.count) τραγούδια στη βιβλιοθήκη σου")).font(.headline).foregroundColor(.white)
                            Text(bio).font(.subheadline).foregroundColor(.white.opacity(0.85)).lineLimit(4).multilineTextAlignment(.leading)
                        }
                        .padding(18)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 14).fill(LinearGradient(colors: [color.opacity(0.7), Theme.card], startPoint: .topLeading, endPoint: .bottomTrailing)))
                        .padding(.horizontal, 16)
                    }
                    .buttonStyle(.plain)
                    .sheet(isPresented: $showBio) {
                        ScrollView { Text(bio).padding(20).foregroundColor(.white) }
                            .background(Theme.bg)
                            .presentationDetents([.medium, .large])
                    }
                }
                .padding(.bottom, 24)
            }
            .ignoresSafeArea(edges: .top)
            .task(id: shown.map(\.id)) { await store.watchStreams(shown.map(\.id)) }
            .modifier(CoverColor(path: ar.cover, color: $color))
            .background(Theme.bg)
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { store.loadArtistInfo(ar.name) }
            .playerInset()
        } else {
            Text(tr("Ο καλλιτέχνης δεν βρέθηκε")).foregroundColor(Theme.muted)
        }
    }

    private func fallbackBio(_ ar: Artist) -> String {
        let years = ar.albums.compactMap { store.library.albums[$0]?.year }
        var s = tr("\(ar.name): \(ar.tracks.count) τραγούδια σε \(ar.albums.count) κυκλοφορίες στη βιβλιοθήκη σου")
        if !ar.genres.isEmpty { s += tr(", κυρίως \(ar.genres.prefix(3).joined(separator: ", "))") }
        if let a = years.min(), let b = years.max() { s += tr(". Κυκλοφορίες από \(a) έως \(b)") }
        return s + "."
    }
}

/* ---------------- Playlist ---------------- */

struct PlaylistView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var player: Player
    @EnvironmentObject var router: Router
    @EnvironmentObject var social: SocialStore
    @State private var showCollaborators = false
    @State private var showOrder = false
    @Environment(\.dismiss) var dismiss
    let id: String
    @State private var fetched: Playlist?
    @State private var color = Theme.card2
    @State private var renaming = false
    @State private var newName = ""
    @State private var confirmDelete = false
    @State private var notFound = false
    @State private var editingDetails = false

    private var playlist: Playlist? { store.playlist(id) ?? social.collabPlaylist(id) ?? fetched }

    var body: some View {
        Group {
            if let p = playlist {
                content(p)
            } else if notFound {
                Text(tr("Το playlist δεν βρέθηκε")).foregroundColor(Theme.muted)
            } else {
                ProgressView()
            }
        }
        // reloads when a collaborator changes it (pulse)
        .task(id: "\(id)#\(social.tick)") {
            if store.playlist(id) == nil || !(store.isOwn(id)) {
                if let p = await store.fetchPlaylist(id) { fetched = p } else if store.playlist(id) == nil { notFound = true }
            }
        }
    }

    @ViewBuilder
    private func content(_ p: Playlist) -> some View {
        let tracks = store.playlistTracks(p)
        let ids = tracks.map { $0.id }
        let own = store.isOwn(p.id)
        let editable = !p.blend && (own || social.canEdit(p))
        let ctx = playlistTitle(p)
        let owner = p.muse && !p.blend ? "Muse" : (own ? (store.user?.name ?? "") : p.ownerName)
        let blendSub: String = {
            if !p.blend { return "" }
            var parts: [String] = p.users.map(\.name).filter { !$0.isEmpty }
            if let m = p.matchPercent { parts.append("\(m)% match") }
            parts.append(tr("\(tracks.count) τραγούδια"))
            let dur = fmtLong(tracks.reduce(0) { $0 + $1.duration })
            if !dur.isEmpty && !tracks.isEmpty { parts.append(dur) }
            return parts.joined(separator: " · ")
        }()
        let removeAt: ((Int) -> Void)? = !editable ? nil : { (i: Int) -> Void in
            if own {
                removeTrack(p, tracks: tracks, at: i)
            } else if tracks.indices.contains(i) {
                let tid = tracks[i].id
                Task { await social.playlistRemove(p.id, [tid]) }
            }
        }
        let moveAt: ((Int, Int) -> Void)? = !editable ? nil : { (i: Int, d: Int) -> Void in
            guard tracks.indices.contains(i) else { return }
            let tid = tracks[i].id
            Task { await social.playlistMove(p.id, trackId: tid, delta: d) }
        }
        ScrollView {
            VStack(spacing: 0) {
                CollectionHeader(
                    kind: p.blend ? tr("Blend · τελευταίες 30 μέρες") : (p.collaborative ? tr("Συνεργατικό playlist") : (p.isPublic || p.muse ? tr("Δημόσιο playlist") : tr("Ιδιωτικό playlist"))),
                    title: ctx,
                    subtitle: p.blend ? blendSub : [owner, tr("\(tracks.count) τραγούδια"), fmtLong(tracks.reduce(0) { $0 + $1.duration })].filter { !$0.isEmpty }.joined(separator: " · "),
                    color: color
                ) {
                    PlaylistArt(p: p, size: 230)
                }
                if p.blend, let m = p.message, !m.isEmpty {
                    Text(m).font(.subheadline).foregroundColor(Theme.muted).padding(.horizontal, 16).frame(maxWidth: .infinity, alignment: .leading)
                } else if p.muse && !p.blend {
                    Text(chartDesc(p)).font(.subheadline).foregroundColor(Theme.muted).padding(.horizontal, 16).frame(maxWidth: .infinity, alignment: .leading)
                } else if own || !p.desc.isEmpty {
                    descriptionRow(p, own: own)
                }
                PlayRow(
                    shuffleOn: player.shuffle != .off, playing: isPlaying(player, context: ctx, ids: ids),
                    onShuffle: { shufflePlay(player, ids: ids, context: ctx) },
                    onPlay: { isPlaying(player, context: ctx, ids: ids) ? player.pause() : player.play(ids: ids, start: player.shuffle == .off ? 0 : nil, context: ctx) },
                    extra: AnyView(HStack(spacing: 20) {
                        if !p.blend { DownloadButton(key: "pl:" + p.id) }
                        if p.blend || !own {
                            Button { store.toggleSave(p) } label: {
                                Image(systemName: store.isSaved(p.id) ? "checkmark.circle.fill" : "plus.circle")
                                    .font(.title2).foregroundColor(store.isSaved(p.id) ? Theme.accent2 : Theme.muted)
                            }
                        }
                        if !p.blend {
                            ShareLink(item: MuseLink.playlist(p.id).webURL) {
                                Image(systemName: "square.and.arrow.up").font(.title3).foregroundColor(Theme.muted)
                            }
                            Menu {
                                Section {
                                    Button { social.sendItem = .playlist(p, cover: store.playlistCover(p)) } label: { Label(tr("Αποστολή σε φίλο"), systemImage: "paperplane") }
                                    if !p.muse {
                                        Button { showCollaborators = true } label: { Label(tr("Συνεργάτες"), systemImage: "person.2") }
                                    }
                                    if editable && tracks.count > 1 {
                                        Button { showOrder = true } label: { Label(tr("Αλλαγή σειράς"), systemImage: "arrow.up.arrow.down") }
                                    }
                                }
                                if own {
                                    Section {
                                        Button { newName = p.name; renaming = true } label: { Label(tr("Μετονομασία"), systemImage: "pencil") }
                                        Button { editingDetails = true } label: { Label(tr("Επεξεργασία περιγραφής & φωτογραφίας"), systemImage: "text.alignleft") }
                                        Button { store.setPublic(p.id, !p.isPublic) } label: {
                                            p.isPublic ? Label(tr("Κάνε το ιδιωτικό"), systemImage: "lock") : Label(tr("Κάνε το δημόσιο"), systemImage: "globe")
                                        }
                                    }
                                    Button(role: .destructive) { confirmDelete = true } label: { Label(tr("Διαγραφή playlist"), systemImage: "trash") }
                                } else if social.canEdit(p) {
                                    Button(role: .destructive) {
                                        Task {
                                            if await social.removeCollaborator(p.id, "me") { dismiss() }
                                        }
                                    } label: { Label(tr("Αποχώρηση από το playlist"), systemImage: "rectangle.portrait.and.arrow.right") }
                                }
                            } label: {
                                Image(systemName: "ellipsis").font(.title3).foregroundColor(Theme.muted)
                            }
                        }
                    })
                )
                if tracks.isEmpty {
                    VStack(spacing: 8) {
                        Text(tr("Αυτό το playlist είναι άδειο")).font(.headline).foregroundColor(.white)
                        Text(p.blend ? (p.message ?? tr("Χρειάζεστε περισσότερες ακροάσεις τις τελευταίες 30 μέρες για Blend.")) : tr("Πρόσθεσε τραγούδια από το μενού ⋯ κάθε τραγουδιού.")).font(.subheadline).foregroundColor(Theme.muted)
                    }
                    .padding(30)
                }
                TrackList(tracks: tracks, context: ctx, playlistId: editable ? p.id : nil, onRemove: removeAt, onMove: moveAt)
            }
            .padding(.bottom, 24)
        }
        .modifier(CoverColor(path: p.muse && !p.blend ? nil : store.playlistCover(p), color: $color))
        .background(Theme.bg)
        .navigationBarTitleDisplayMode(.inline)
        .playerInset()
        .alert(tr("Μετονομασία"), isPresented: $renaming) {
            TextField(tr("Όνομα playlist"), text: $newName)
            Button(tr("Αποθήκευση")) { store.renamePlaylist(p.id, newName) }
            Button(tr("Άκυρο"), role: .cancel) {}
        }
        .confirmationDialog(tr("Διαγραφή του «\(p.name)»;"), isPresented: $confirmDelete, titleVisibility: .visible) {
            Button(tr("Διαγραφή"), role: .destructive) {
                store.deletePlaylist(p.id)
                dismiss()
            }
        }
        .sheet(isPresented: $showCollaborators) { CollaboratorsSheet(playlist: p) }
        .sheet(isPresented: $showOrder) { PlaylistOrderSheet(playlist: p) }
        .sheet(isPresented: $editingDetails) { PlaylistEditSheet(p: p) }
    }

    /// Description under the header: the owner taps to edit, everyone else just reads it.
    @ViewBuilder
    private func descriptionRow(_ p: Playlist, own: Bool) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text(p.desc.isEmpty ? tr("Πρόσθεσε περιγραφή") : p.desc)
                .font(.subheadline)
                .foregroundColor(p.desc.isEmpty ? Theme.muted : .white.opacity(0.82))
                .frame(maxWidth: .infinity, alignment: .leading)
            if own { Image(systemName: "pencil").font(.caption).foregroundColor(Theme.muted) }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .contentShape(Rectangle())
        .onTapGesture { if own { editingDetails = true } }
    }

    /// The row index is in the visible list (songs missing from the library are skipped there).
    private func removeTrack(_ p: Playlist, tracks: [Track], at i: Int) {
        guard tracks.indices.contains(i) else { return }
        let id = tracks[i].id
        var seen = 0
        for (j, t) in p.trackIds.enumerated() where store.library.byId[t] != nil {
            if seen == i && t == id {
                store.removeFromPlaylist(p.id, at: IndexSet(integer: j))
                return
            }
            seen += 1
        }
    }
}

/* ---------------- Liked songs ---------------- */

struct LikedView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var player: Player

    var body: some View {
        let tracks = store.likedTracks()
        let ids = tracks.map { $0.id }
        let ctx = tr("Αγαπημένα τραγούδια")
        ScrollView {
            VStack(spacing: 0) {
                CollectionHeader(kind: "Playlist", title: ctx, subtitle: tr("\(tracks.count) τραγούδια"), color: Theme.accent) {
                    LikedArt(size: 200)
                }
                PlayRow(
                    shuffleOn: player.shuffle != .off, playing: isPlaying(player, context: ctx, ids: ids),
                    onShuffle: { shufflePlay(player, ids: ids, context: ctx) },
                    onPlay: { isPlaying(player, context: ctx, ids: ids) ? player.pause() : player.play(ids: ids, start: player.shuffle == .off ? 0 : nil, context: ctx) },
                    extra: AnyView(DownloadButton(key: "liked"))
                )
                if tracks.isEmpty {
                    Text(tr("Τα τραγούδια που σου αρέσουν μπαίνουν εδώ. Πάτα την καρδιά σε ένα τραγούδι.")).font(.subheadline).foregroundColor(Theme.muted).padding(30)
                }
                TrackList(tracks: tracks, context: ctx)
            }
            .padding(.bottom, 24)
        }
        .background(Theme.bg)
        .navigationBarTitleDisplayMode(.inline)
        .playerInset()
    }
}

/* ---------------- Made for you ---------------- */

struct MixArt: View {
    let title: String
    let colors: [Color]
    var size: CGFloat = 200
    var body: some View {
        LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
            .overlay(alignment: .topLeading) {
                Text(tr("ΓΙΑ ΣΕΝΑ")).font(.system(size: size * 0.08, weight: .bold)).foregroundColor(.white.opacity(0.85)).padding(size * 0.08)
            }
            .overlay(alignment: .bottomLeading) {
                Text(title).font(.system(size: size * 0.16, weight: .black)).foregroundColor(.white).padding(size * 0.08).lineLimit(2)
            }
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: max(6, size * 0.04), style: .continuous))
    }
}

struct MixCard: View {
    let title: String
    let sub: String
    let colors: [Color]
    let route: Route
    var width: CGFloat = 148
    var body: some View {
        NavigationLink(value: route) {
            Tile(title: title.replacingOccurrences(of: " ✦", with: ""), subtitle: sub, width: width) {
                MixArt(title: title, colors: colors, size: width)
            }
        }
        .buttonStyle(.plain)
    }
}

struct MixSmartView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var player: Player
    @State private var memo = Memo<[Track]>()

    private var day: Int { Int(Date().timeIntervalSince1970 / 86400) }

    var body: some View {
        let tracks = memo.get([ObjectIdentifier(store.library), store.liked, store.plays, day]) {
            let liked = store.likedTracks()
            let taste = SmartShuffle.Taste(liked: Set(store.liked), recent: store.recentTracks, seenRecs: [])
            let seeds = SmartShuffle.mixSeeds(liked: liked, recentIds: store.recentTracks, lib: store.library)
            return SmartShuffle.smartMixPlaylist(seeds: seeds, lib: store.library, taste: taste)
        }
        let ids = tracks.map(\.id)
        let ctx = "Smart Mix"
        ScrollView {
            VStack(spacing: 0) {
                CollectionHeader(kind: tr("Mix · Φτιαγμένο για σένα"), title: ctx, subtitle: tr("\(tracks.count) τραγούδια"), color: Color(red: 0.545, green: 0.271, blue: 0.710)) {
                    MixArt(title: "Smart Mix ✦", colors: [Color(red: 0.545, green: 0.271, blue: 0.710), Color(red: 0.769, green: 0.353, blue: 0.557), Color(red: 0.949, green: 0.451, blue: 0.361)], size: 200)
                }
                PlayRow(
                    shuffleOn: player.shuffle != .off, playing: isPlaying(player, context: ctx, ids: ids),
                    onShuffle: {
                        player.setShuffle(.smart)
                        if !isPlaying(player, context: ctx, ids: ids) { player.play(ids: ids, start: nil, context: ctx) }
                    },
                    onPlay: {
                        if isPlaying(player, context: ctx, ids: ids) { player.pause() }
                        else if ids.isEmpty { store.showToast(tr("Κάνε like ή άκουσε μερικά τραγούδια πρώτα")) }
                        else { player.setShuffle(.smart); player.play(ids: ids, start: nil, context: ctx) }
                    }
                )
                if tracks.isEmpty {
                    Text(tr("Κάνε like ή άκουσε μερικά τραγούδια για να φτιαχτεί το Smart Mix σου.")).font(.subheadline).foregroundColor(Theme.muted).padding(30)
                }
                TrackList(tracks: tracks, context: ctx)
            }
            .padding(.bottom, 24)
        }
        .background(Theme.bg)
        .navigationBarTitleDisplayMode(.inline)
        .playerInset()
    }
}

struct MixDiscoverView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var player: Player
    @State private var memo = Memo<[Track]>()

    private var day: Int { Int(Date().timeIntervalSince1970 / 86400) }

    var body: some View {
        let tracks = memo.get([ObjectIdentifier(store.library), store.liked, store.plays, day]) {
            let liked = store.likedTracks()
            let taste = SmartShuffle.Taste(liked: Set(store.liked), recent: store.recentTracks, seenRecs: [])
            let seeds = SmartShuffle.mixSeeds(liked: liked, recentIds: store.recentTracks, lib: store.library)
            return SmartShuffle.discoverPlaylist(seeds: seeds, lib: store.library, taste: taste, plays: store.plays, day: day)
        }
        let ids = tracks.map(\.id)
        let ctx = "Discover"
        ScrollView {
            VStack(spacing: 0) {
                CollectionHeader(kind: tr("Mix · Φτιαγμένο για σένα"), title: ctx, subtitle: tr("\(tracks.count) τραγούδια"), color: Color(red: 0.094, green: 0.392, blue: 0.671)) {
                    MixArt(title: "Discover", colors: [Color(red: 0.094, green: 0.392, blue: 0.671), Color(red: 0.047, green: 0.651, blue: 0.471)], size: 200)
                }
                PlayRow(
                    shuffleOn: player.shuffle != .off, playing: isPlaying(player, context: ctx, ids: ids),
                    onShuffle: { shufflePlay(player, ids: ids, context: ctx) },
                    onPlay: {
                        if isPlaying(player, context: ctx, ids: ids) { player.pause() }
                        else if ids.isEmpty { store.showToast(tr("Δεν υπάρχουν τραγούδια ακόμα")) }
                        else { player.play(ids: ids, start: 0, context: ctx) }
                    }
                )
                if tracks.isEmpty {
                    Text(tr("Δεν βρέθηκαν νέες προτάσεις. Άκουσε λίγο ακόμα και δοκίμασε ξανά.")).font(.subheadline).foregroundColor(Theme.muted).padding(30)
                }
                TrackList(tracks: tracks, context: ctx)
            }
            .padding(.bottom, 24)
        }
        .background(Theme.bg)
        .navigationBarTitleDisplayMode(.inline)
        .playerInset()
    }
}

/* ---------------- Genre ---------------- */

struct GenreView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var player: Player
    let key: String
    let name: String
    /// The genre filter walks the whole library: once per library, not on every render.
    @State private var tracksMemo = Memo<[Track]>()

    var body: some View {
        let lib = store.library
        let tracks = tracksMemo.get([ObjectIdentifier(lib), key]) { lib.genreTracks(key) }
        let ids = tracks.map { $0.id }
        ScrollView {
            VStack(spacing: 0) {
                CollectionHeader(kind: tr("Είδος"), title: name, subtitle: tr("\(tracks.count) τραγούδια"), color: seedColor(key)) {
                    EmptyView()
                }
                PlayRow(
                    shuffleOn: player.shuffle != .off, playing: isPlaying(player, context: name, ids: ids),
                    onShuffle: { shufflePlay(player, ids: ids, context: name) },
                    onPlay: { isPlaying(player, context: name, ids: ids) ? player.pause() : player.play(ids: ids, start: nil, context: name) }
                )
                TrackList(tracks: tracks, context: name)
            }
            .padding(.bottom, 24)
        }
        .background(Theme.bg)
        .navigationBarTitleDisplayMode(.inline)
        .playerInset()
    }
}
