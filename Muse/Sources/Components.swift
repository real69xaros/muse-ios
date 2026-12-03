import SwiftUI

enum Route: Hashable {
    case album(String)
    case artist(String)
    case playlist(String)
    case liked
    case genre(String, String)
    case settings
    case downloads
    case importPlaylist
}

enum Tab: Hashable { case home, search, library }

/// Navigation shared by every screen: the selected tab, each tab's stack, and app-wide sheets.
@MainActor
final class Router: ObservableObject {
    @Published var tab: Tab = .home
    @Published var home: [Route] = []
    @Published var search: [Route] = []
    @Published var library: [Route] = []
    /// Songs waiting for "Add to playlist".
    @Published var addToPlaylist: [String]?

    /// Replaces the screen on top (e.g. Import → the playlist it made).
    func replaceTop(_ r: Route) {
        switch tab {
        case .home: if !home.isEmpty { home.removeLast() }; home.append(r)
        case .search: if !search.isEmpty { search.removeLast() }; search.append(r)
        case .library: if !library.isEmpty { library.removeLast() }; library.append(r)
        }
    }

    func go(_ r: Route) {
        switch tab {
        case .home: home.append(r)
        case .search: search.append(r)
        case .library: library.append(r)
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
        case .genre(let k, let name): GenreView(key: k, name: name)
        case .settings: SettingsView()
        case .downloads: DownloadsView()
        case .importPlaylist: ImportView()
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

struct TrackRow: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var player: Player
    let track: Track
    var number: Int? = nil
    var showCover = true
    /// Own playlist this row belongs to (adds "Remove from this playlist").
    var playlistId: String? = nil
    var onRemove: (() -> Void)? = nil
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
            }
            Spacer(minLength: 4)
            if store.isLiked(track.id) {
                Image(systemName: "heart.fill").font(.caption).foregroundColor(Theme.accent)
            }
            Menu {
                TrackActions(track: track, playlistId: playlistId, onRemove: onRemove)
            } label: {
                Image(systemName: "ellipsis").foregroundColor(Theme.muted).frame(width: 34, height: 40).contentShape(Rectangle())
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
        .contextMenu { TrackActions(track: track, playlistId: playlistId, onRemove: onRemove) }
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

struct TrackActions: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var player: Player
    @EnvironmentObject var router: Router
    let track: Track
    var playlistId: String? = nil
    var onRemove: (() -> Void)? = nil

    var body: some View {
        Button { player.playNext([track.id]) } label: { Label(tr("Αναπαραγωγή μετά"), systemImage: "text.insert") }
        Button { player.addToQueue([track.id]) } label: { Label(tr("Προσθήκη στην ουρά"), systemImage: "text.badge.plus") }
        Button { router.addToPlaylist = [track.id] } label: { Label(tr("Προσθήκη σε playlist"), systemImage: "plus.square.on.square") }
        Button { store.toggleLike(track.id) } label: {
            store.isLiked(track.id)
                ? Label(tr("Αφαίρεση από τα Αγαπημένα"), systemImage: "heart.slash")
                : Label(tr("Προσθήκη στα Αγαπημένα"), systemImage: "heart")
        }
        Button { Downloads.shared.toggle("tr:" + track.id, store) } label: {
            Downloads.shared.isSet("tr:" + track.id)
                ? Label(tr("Αφαίρεση λήψης"), systemImage: "xmark.circle")
                : Label(tr("Λήψη"), systemImage: "arrow.down.circle")
        }
        if let onRemove, playlistId.map({ store.isOwn($0) }) ?? false {
            Button(role: .destructive, action: onRemove) { Label(tr("Αφαίρεση από αυτό το playlist"), systemImage: "minus.circle") }
        }
        Divider()
        ForEach(track.artists, id: \.self) { name in
            Button {
                player.showNowPlaying = false
                router.go(.artist(artistKey(name)))
            } label: { Label(track.artists.count > 1 ? name : tr("Μετάβαση στον καλλιτέχνη"), systemImage: "person") }
        }
        Button {
            player.showNowPlaying = false
            router.go(.album(track.albumKey))
        } label: { Label(tr("Μετάβαση στο album"), systemImage: "square.stack") }
        ShareLink(item: MuseLink.track(track.id).webURL) {
            Label(tr("Κοινοποίηση"), systemImage: "square.and.arrow.up")
        }
    }
}

/// Plain list of songs in a VStack (used inside ScrollViews with headers).
struct TrackList: View {
    @EnvironmentObject var player: Player
    let tracks: [Track]
    let context: String
    var numbered = false
    var showCover = true
    var playlistId: String? = nil
    var onRemove: ((Int) -> Void)? = nil
    @State private var limit = 150

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 4) {
            ForEach(Array(tracks.prefix(limit).enumerated()), id: \.offset) { i, t in
                TrackRow(
                    track: t, number: numbered ? (i + 1) : nil, showCover: showCover, playlistId: playlistId,
                    onRemove: onRemove.map { f in { f(i) } }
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
