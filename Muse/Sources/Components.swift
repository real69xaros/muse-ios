import SwiftUI

enum Route: Hashable {
    case album(String)
    case artist(String)
    case playlist(String)
    case liked
    case mixSmart
    case mixDiscover
    case genre(String, String)
    case settings
    case downloads
    case importPlaylist
    // social
    case profile(String)
    case chat(String)
    case groupInfo(String)
    /// followers (true) / following (false) of a user
    case people(String, Bool)
    case invites
}

enum Tab: Hashable { case home, search, library, friends }

/// Navigation shared by every screen: the selected tab, each tab's stack, and app-wide sheets.
@MainActor
final class Router: ObservableObject {
    @Published var tab: Tab = .home
    @Published var home: [Route] = []
    @Published var search: [Route] = []
    @Published var library: [Route] = []
    @Published var friends: [Route] = []
    /// Songs waiting for "Add to playlist".
    @Published var addToPlaylist: [String]?

    /// Replaces the screen on top (e.g. Import → the playlist it made).
    func replaceTop(_ r: Route) {
        switch tab {
        case .home: if !home.isEmpty { home.removeLast() }; home.append(r)
        case .search: if !search.isEmpty { search.removeLast() }; search.append(r)
        case .library: if !library.isEmpty { library.removeLast() }; library.append(r)
        case .friends: if !friends.isEmpty { friends.removeLast() }; friends.append(r)
        }
    }

    func go(_ r: Route) {
        switch tab {
        case .home: home.append(r)
        case .search: search.append(r)
        case .library: library.append(r)
        case .friends: friends.append(r)
        }
    }
}

struct RouteView: View {
    let route: Route
    var body: some View {
        switch route {
        case .album(let k): AlbumView(key: k)
        case .artist(let k): ArtistView(key: k)
        case .playlist(let id): PlaylistView(id: id)
        case .liked: LikedView()
        case .mixSmart: MixSmartView()
        case .mixDiscover: MixDiscoverView()
        case .genre(let k, let name): GenreView(key: k, name: name)
        case .settings: SettingsView()
        case .downloads: DownloadsView()
        case .importPlaylist: ImportView()
        case .profile(let id): ProfileView(userId: id)
        case .chat(let id): ChatView(chatId: id)
        case .groupInfo(let id): GroupInfoView(chatId: id)
        case .people(let id, let followers): PeopleListView(userId: id, followers: followers)
        case .invites: InvitesView()
        }
    }
}

/* ---------------- cached derived data ---------------- */

/// Keeps the last result of an expensive computation (search, sorting, home shelves) and
/// recomputes it only when its inputs change, not on every render of the view.
/// Hold it in `@State` (it is a plain class: reading it never triggers a re-render).
final class Memo<Value> {
    private var key: [AnyHashable]?
    private var value: Value?

    func get(_ key: [AnyHashable], _ make: () -> Value) -> Value {
        if let v = value, self.key == key { return v }
        let v = make()
        self.key = key
        value = v
        return v
    }
}

/* ---------------- song rows ---------------- */

func fmtStreams(_ n: Int64?) -> String {
    guard let n else { return "—" }
    if n < 100 { return "<100" }
    let f = NumberFormatter()
    f.numberStyle = .decimal
    f.locale = Locale(identifier: "el_GR")
    return f.string(from: NSNumber(value: n)) ?? "\(n)"
}

struct StreamLabel: View {
    @EnvironmentObject var store: Store
    let id: String
    var body: some View {
        Text(fmtStreams(store.streams[id]))
            .font(.caption.monospacedDigit())
            .foregroundColor(Theme.muted)
            .contentTransition(.numericText())
            .animation(.easeOut(duration: 0.42), value: store.streams[id])
    }
}

struct TrackRow: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var player: Player
    let track: Track
    var number: Int? = nil
    var showCover = true
    var showStreams = false
    /// Own playlist this row belongs to (adds "Remove from this playlist").
    var playlistId: String? = nil
    var onRemove: (() -> Void)? = nil
    /// Move up (-1) / Move down (+1) inside an editable playlist.
    var onMove: ((Int) -> Void)? = nil
    let onTap: () -> Void

    var body: some View {
        let isCurrent = player.current?.id == track.id
        HStack(spacing: 12) {
            if let number {
                Group {
                    if isCurrent {
                        Image(systemName: player.isPlaying ? "speaker.wave.2.fill" : "speaker.fill").foregroundColor(Theme.accent2)
                    } else {
                        Text("\(number)").foregroundColor(Theme.muted)
                    }
                }
                .font(.subheadline)
                .frame(width: 26)
            }
            if showCover {
                Cover(path: track.coverUrl, seed: track.albumKey, size: 46, corner: 5)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(track.title).font(.body.weight(.medium)).foregroundColor(isCurrent ? Theme.accent2 : .white).lineLimit(1)
                HStack(spacing: 4) {
                    DownloadedMark(id: track.id)
                    Text(track.artist).font(.subheadline).foregroundColor(Theme.muted).lineLimit(1)
                }
                if showStreams { StreamLabel(id: track.id) }
            }
            Spacer(minLength: 4)
            if store.isLiked(track.id) {
                Image(systemName: "heart.fill").font(.caption).foregroundColor(Theme.accent)
            }
            Menu {
                TrackActions(track: track, playlistId: playlistId, onRemove: onRemove, onMove: onMove)
            } label: {
                Image(systemName: "ellipsis").foregroundColor(Theme.muted).frame(width: 34, height: 40).contentShape(Rectangle())
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
        .contextMenu {
            TrackActions(track: track, playlistId: playlistId, onRemove: onRemove, onMove: onMove)
        } preview: {
            TrackPreview(track: track)
        }
    }
}

/// Long-press preview of a song: big cover, title, artist.
struct TrackPreview: View {
    let track: Track
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Cover(path: track.coverUrl, seed: track.albumKey, size: 260, corner: 10, loadSize: 600)
            Text(track.title).font(.headline).foregroundColor(.white).lineLimit(2)
            Text([track.artist, track.album].joined(separator: " · ")).font(.subheadline).foregroundColor(Theme.muted).lineLimit(2)
        }
        .padding(16)
        .frame(width: 292, alignment: .leading)
        .background(Theme.card)
    }
}

/// The "downloaded" mark of a song row. It alone observes Downloads, so download progress
/// (published every few percent) doesn't re-render whole rows.
private struct DownloadedMark: View {
    @ObservedObject private var dl = Downloads.shared
    let id: String

    var body: some View {
        if dl.has(id) {
            Image(systemName: "arrow.down.circle.fill").font(.caption2).foregroundColor(Theme.accent2)
        }
    }
}

/// The song menu (⋯ and long-press): short groups, most used first, rarer items in submenus.
struct TrackActions: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var player: Player
    @EnvironmentObject var router: Router
    @EnvironmentObject var social: SocialStore
    let track: Track
    var playlistId: String? = nil
    var onRemove: (() -> Void)? = nil
    var onMove: ((Int) -> Void)? = nil

    var body: some View {
        Section {
            Button { player.playNext([track.id]) } label: { Label(tr("Αναπαραγωγή μετά"), systemImage: "text.insert") }
            Button { player.addToQueue([track.id]) } label: { Label(tr("Προσθήκη στην ουρά"), systemImage: "text.badge.plus") }
            Button { player.showNowPlaying = false; player.startRadio(track) } label: { Label(tr("Ραδιόφωνο τραγουδιού"), systemImage: "dot.radiowaves.left.and.right") }
        }
        Section {
            Menu {
                Button { router.addToPlaylist = [track.id] } label: { Label(tr("Νέο playlist"), systemImage: "plus") }
                Divider()
                ForEach(store.playlists) { p in
                    Button { store.addToPlaylist(p.id, [track.id]) } label: { Label(p.name, systemImage: "music.note.list") }
                }
                ForEach(social.collab) { p in
                    Button { Task { await social.playlistAdd(p.id, [track.id], name: p.name) } } label: { Label(p.name, systemImage: "person.2") }
                }
            } label: { Label(tr("Προσθήκη σε playlist"), systemImage: "plus.square.on.square") }
            Button { store.toggleLike(track.id) } label: {
                store.isLiked(track.id)
                    ? Label(tr("Αφαίρεση από τα Αγαπημένα"), systemImage: "heart.slash")
                    : Label(tr("Προσθήκη στα Αγαπημένα"), systemImage: "heart")
            }
        }
        Section {
            if track.artists.count > 1 {
                Menu {
                    ForEach(track.artists, id: \.self) { name in
                        Button(name) { goArtist(name) }
                    }
                } label: { Label(tr("Μετάβαση στον καλλιτέχνη"), systemImage: "person") }
            } else {
                Button { goArtist(track.artists.first ?? track.artist) } label: { Label(tr("Μετάβαση στον καλλιτέχνη"), systemImage: "person") }
            }
            Button {
                player.showNowPlaying = false
                router.go(.album(track.albumKey))
            } label: { Label(tr("Μετάβαση στο album"), systemImage: "square.stack") }
        }
        if onMove != nil || onRemove != nil {
            Section {
                if let onMove {
                    Button { onMove(-1) } label: { Label(tr("Μετακίνηση πάνω"), systemImage: "arrow.up") }
                    Button { onMove(1) } label: { Label(tr("Μετακίνηση κάτω"), systemImage: "arrow.down") }
                }
                if let onRemove {
                    Button(role: .destructive, action: onRemove) { Label(tr("Αφαίρεση από αυτό το playlist"), systemImage: "minus.circle") }
                }
            }
        }
        Section {
            Menu {
                Button { social.sendItem = .track(track) } label: { Label(tr("Αποστολή σε φίλο"), systemImage: "paperplane") }
                Button {
                    UIPasteboard.general.string = MuseLink.track(track.id).webURL.absoluteString
                    store.showToast(tr("Ο σύνδεσμος αντιγράφηκε"))
                } label: { Label(tr("Αντιγραφή συνδέσμου"), systemImage: "link") }
                ShareLink(item: MuseLink.track(track.id).webURL) { Label(tr("Κοινοποίηση…"), systemImage: "square.and.arrow.up") }
            } label: { Label(tr("Κοινοποίηση"), systemImage: "square.and.arrow.up") }
            if social.me.pinnedTrackId == track.id {
                Button { social.pin(nil) } label: { Label(tr("Ξεκαρφίτσωμα από το προφίλ"), systemImage: "pin.slash") }
            } else {
                Button { social.pin(track.id) } label: { Label(tr("Καρφίτσωμα στο προφίλ"), systemImage: "pin") }
            }
            Menu {
                Button { Downloads.shared.toggle("tr:" + track.id, store) } label: {
                    Downloads.shared.isSet("tr:" + track.id)
                        ? Label(tr("Αφαίρεση λήψης"), systemImage: "xmark.circle")
                        : Label(tr("Λήψη"), systemImage: "arrow.down.circle")
                }
                if social.jam != nil {
                    Button { social.jamEnqueue([track.id], next: false) } label: { Label(tr("Προσθήκη στην ουρά του Jam"), systemImage: "headphones") }
                }
            } label: { Label(tr("Περισσότερα"), systemImage: "ellipsis.circle") }
        }
    }

    private func goArtist(_ name: String) {
        player.showNowPlaying = false
        router.go(.artist(artistKey(name)))
    }
}

/// Plain list of songs in a VStack (used inside ScrollViews with headers).
struct TrackList: View {
    @EnvironmentObject var player: Player
    let tracks: [Track]
    let context: String
    var numbered = false
    var showCover = true
    var showStreams = false
    var playlistId: String? = nil
    var onRemove: ((Int) -> Void)? = nil
    /// (row, -1 | +1): Move up / Move down.
    var onMove: ((Int, Int) -> Void)? = nil
    @State private var limit = 150

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 4) {
            ForEach(Array(tracks.prefix(limit).enumerated()), id: \.offset) { i, t in
                TrackRow(
                    track: t, number: numbered ? (i + 1) : nil, showCover: showCover, showStreams: showStreams, playlistId: playlistId,
                    onRemove: onRemove.map { f in { f(i) } },
                    onMove: onMove.map { f in { d in f(i, d) } }
                ) {
                    player.playTrack(t, in: tracks, context: context)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 3)
                .onAppear {
                    if i == limit - 1 && limit < tracks.count { limit += 150 }
                }
            }
        }
    }
}

/* ---------------- tiles + sections ---------------- */

struct SectionTitle: View {
    let title: String
    var body: some View {
        Text(title).font(.title2.weight(.bold)).foregroundColor(.white).padding(.horizontal, 16).padding(.top, 22).padding(.bottom, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct Tile<Art: View>: View {
    let title: String
    let subtitle: String
    var width: CGFloat = 148
    @ViewBuilder let art: () -> Art

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            art()
            Text(title).font(.subheadline.weight(.semibold)).foregroundColor(.white).lineLimit(1)
            Text(subtitle).font(.caption).foregroundColor(Theme.muted).lineLimit(1)
        }
        .frame(width: width, alignment: .leading)
    }
}

struct AlbumTile: View {
    let album: Album
    var width: CGFloat = 148
    var body: some View {
        NavigationLink(value: Route.album(album.key)) {
            Tile(title: album.title, subtitle: album.year.map { "\($0) · \(album.artist)" } ?? album.artist, width: width) {
                Cover(path: album.cover, seed: album.key, size: width, corner: 8)
            }
        }
        .buttonStyle(.plain)
    }
}

struct ArtistTile: View {
    let artist: Artist
    var width: CGFloat = 130
    var body: some View {
        NavigationLink(value: Route.artist(artist.key)) {
            VStack(spacing: 8) {
                Cover(path: artist.cover, seed: artist.key, size: width, circle: true)
                Text(artist.name).font(.subheadline.weight(.semibold)).foregroundColor(.white).lineLimit(1)
                Text(tr("Καλλιτέχνης")).font(.caption).foregroundColor(Theme.muted)
            }
            .frame(width: width)
        }
        .buttonStyle(.plain)
    }
}

struct PlaylistTile: View {
    @EnvironmentObject var store: Store
    let p: Playlist
    var width: CGFloat = 148
    var body: some View {
        NavigationLink(value: Route.playlist(p.id)) {
            Tile(title: playlistTitle(p), subtitle: p.muse ? "Playlist · Muse" : (p.ownerName.isEmpty || store.isOwn(p.id) ? tr("Playlist · \(p.trackIds.count) τραγούδια") : "Playlist · \(p.ownerName)"), width: width) {
                PlaylistArt(p: p, size: width)
            }
        }
        .buttonStyle(.plain)
    }
}

struct Shelf<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionTitle(title: title)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) { content() }.padding(.horizontal, 16)
            }
        }
    }
}

/* ---------------- add to playlist ---------------- */

struct AddToPlaylistSheet: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var social: SocialStore
    @Environment(\.dismiss) var dismiss
    let ids: [String]
    @State private var newName = ""
    @State private var creating = false

    var body: some View {
        NavigationStack {
            List {
                Button {
                    creating = true
                } label: {
                    Label(tr("Νέο playlist"), systemImage: "plus")
                }
                ForEach(store.playlists) { p in
                    Button {
                        store.addToPlaylist(p.id, ids)
                        dismiss()
                    } label: {
                        HStack(spacing: 12) {
                            PlaylistArt(p: p, size: 44)
                            VStack(alignment: .leading) {
                                Text(p.name).foregroundColor(.white)
                                Text(tr("\(p.trackIds.count) τραγούδια")).font(.caption).foregroundColor(Theme.muted)
                            }
                        }
                    }
                }
                if !social.collab.isEmpty {
                    Section(tr("Συνεργατικά")) {
                        ForEach(social.collab) { p in
                            Button {
                                Task { await social.playlistAdd(p.id, ids, name: p.name) }
                                dismiss()
                            } label: {
                                HStack(spacing: 12) {
                                    PlaylistArt(p: p, size: 44)
                                    VStack(alignment: .leading) {
                                        Text(p.name).foregroundColor(.white)
                                        Text(tr("από \(p.ownerName)")).font(.caption).foregroundColor(Theme.muted)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle(tr("Προσθήκη σε playlist"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(tr("Άκυρο")) { dismiss() } } }
            .alert(tr("Νέο playlist"), isPresented: $creating) {
                TextField(tr("Όνομα playlist"), text: $newName)
                Button(tr("Δημιουργία")) {
                    store.createPlaylist(newName, ids: ids)
                    dismiss()
                }
                Button(tr("Άκυρο"), role: .cancel) {}
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/* ---------------- header used by album / playlist / artist pages ---------------- */

struct CollectionHeader<Art: View>: View {
    let kind: String
    let title: String
    let subtitle: String
    let color: Color
    @ViewBuilder let art: () -> Art

    var body: some View {
        VStack(spacing: 14) {
            art().shadow(color: .black.opacity(0.5), radius: 18, y: 8)
            VStack(spacing: 6) {
                Text(kind).font(.caption.weight(.semibold)).foregroundColor(.white.opacity(0.75))
                Text(title).font(.title.weight(.heavy)).foregroundColor(.white).multilineTextAlignment(.center).lineLimit(3)
                Text(subtitle).font(.subheadline).foregroundColor(.white.opacity(0.75)).multilineTextAlignment(.center)
            }
            .padding(.horizontal, 20)
        }
        .padding(.top, 12)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
        .background(LinearGradient(colors: [color.opacity(0.75), Theme.bg], startPoint: .top, endPoint: .bottom).ignoresSafeArea(edges: .top))
    }
}

struct PlayRow: View {
    var shuffleOn: Bool
    var playing: Bool
    var onShuffle: () -> Void
    var onPlay: () -> Void
    var extra: AnyView? = nil

    var body: some View {
        HStack(spacing: 18) {
            if let extra { extra }
            Spacer()
            Button(action: onShuffle) {
                Image(systemName: "shuffle").font(.title3.weight(.semibold)).foregroundColor(shuffleOn ? Theme.accent2 : Theme.muted)
            }
            PlayFab(playing: playing, size: 54, action: onPlay)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
    }
}

/// Average colour of a cover (for page headers); grey until it is loaded.
struct CoverColor: ViewModifier {
    let path: String?
    @Binding var color: Color
    func body(content: Content) -> some View {
        content.task(id: path) {
            guard let url = API.shared.coverURL(path, size: 300), let img = await ImageLoader.shared.image(url), let c = img.averageColor else { return }
            withAnimation(.easeOut(duration: 0.4)) { color = c }
        }
    }
}
