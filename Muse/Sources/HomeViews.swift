import SwiftUI

/* ---------------- Home ---------------- */

struct HomeView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var player: Player
    // shelves that walk the whole library: computed once per library / plays / day, not per render
    @State private var topArtistsMemo = Memo<[Artist]>()
    @State private var rediscoverMemo = Memo<[Album]>()
    @State private var showRewind = false
    private let rewindYear = Store.rewindYear()

    private var greeting: String {
        let h = Calendar.current.component(.hour, from: Date())
        let first = store.user?.name.split(separator: " ").first.map(String.init) ?? ""
        let base = h < 12 ? tr("Καλημέρα") : (h < 18 ? tr("Καλησπέρα") : tr("Καλό βράδυ"))
        return first.isEmpty ? base : "\(base), \(first)"
    }

    private var quick: [QuickItem] {
        var out: [QuickItem] = [.liked]
        for p in store.playlists.prefix(3) { out.append(.playlist(p)) }
        for k in store.recentAlbums where out.count < 6 {
            if let a = store.library.albums[k] { out.append(.album(a)) }
        }
        for p in store.saved where out.count < 6 { out.append(.playlist(p)) }
        return out
    }

    private var recentAlbums: [Album] { store.recentAlbums.compactMap { store.library.albums[$0] }.prefix(12).map { $0 } }

    private var topArtists: [Artist] {
        let plays = store.plays
        return topArtistsMemo.get([ObjectIdentifier(store.library), plays]) { computeTopArtists(plays) }
    }
    private func computeTopArtists(_ plays: [String: Int]) -> [Artist] {
        var scored: [(artist: Artist, plays: Int)] = []
        for a in store.library.artists.values {
            var n = 0
            for t in a.tracks { n += plays[t.id] ?? 0 }
            scored.append((artist: a, plays: n))
        }
        scored.sort { x, y in
            if x.plays != y.plays { return x.plays > y.plays }
            return x.artist.tracks.count > y.artist.tracks.count
        }
        return scored.prefix(12).map { $0.artist }
    }

    /// Stable "random" albums that change once a day.
    private var rediscover: [Album] {
        let day = Int(Date().timeIntervalSince1970 / 86400)
        let lib = store.library
        return rediscoverMemo.get([ObjectIdentifier(lib), day]) {
            // hash each album once (not inside the sort comparator)
            let ranked = lib.albumOrder.map { (key: $0, h: hash($0, day)) }.sorted { $0.h < $1.h }
            return ranked.prefix(12).compactMap { lib.albums[$0.key] }
        }
    }
    private func hash(_ s: String, _ salt: Int) -> UInt64 {
        var h: UInt64 = 1469598103934665603 ^ UInt64(salt)
        for b in s.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        return h
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(greeting).font(.title.weight(.heavy)).foregroundColor(.white)
                    Spacer()
                    NavigationLink(value: Route.settings) {
                        Image(systemName: "gearshape").font(.title3).foregroundColor(.white)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)

                if let u = store.update {
                    NavigationLink(value: Route.settings) {
                        HStack(spacing: 10) {
                            Image(systemName: "arrow.down.app.fill").font(.title3)
                            Text(tr("Νέα έκδοση \(u.version) διαθέσιμη")).font(.subheadline.weight(.semibold))
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption.weight(.bold))
                        }
                        .foregroundColor(.white)
                        .padding(12)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.gradient))
                        .padding(.horizontal, 16)
                        .padding(.top, 10)
                    }
                    .buttonStyle(.plain)
                }
                if store.rewindEnabled {
                    RewindBanner(year: rewindYear) { showRewind = true }
                        .padding(.horizontal, 16)
                        .padding(.top, 12)
                }
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    ForEach(quick) { q in QuickCard(item: q) }
                }
                .padding(.horizontal, 16)
                .padding(.top, 14)

                if store.loadingLibrary && store.library.tracks.isEmpty {
                    ProgressView().frame(maxWidth: .infinity).padding(40)
                }

                Shelf(title: tr("Φτιαγμένα για σένα")) {
                    MixCard(
                        title: "Smart Mix ✦",
                        sub: tr("Τα αγαπημένα σου και παρόμοια τραγούδια, ανακατεμένα έξυπνα"),
                        colors: [Color(red: 0.545, green: 0.271, blue: 0.710), Color(red: 0.769, green: 0.353, blue: 0.557), Color(red: 0.949, green: 0.451, blue: 0.361)],
                        route: .mixSmart
                    )
                    MixCard(
                        title: "Discover",
                        sub: tr("Τραγούδια που δεν έχεις ακούσει ακόμα"),
                        colors: [Color(red: 0.094, green: 0.392, blue: 0.671), Color(red: 0.047, green: 0.651, blue: 0.471)],
                        route: .mixDiscover
                    )
                }
                if !store.charts.isEmpty {
                    Shelf(title: tr("Φτιαγμένα από το Muse")) {
                        ForEach(store.charts) { c in PlaylistTile(p: c) }
                    }
                }
                if !recentAlbums.isEmpty {
                    Shelf(title: tr("Παίχτηκαν πρόσφατα")) {
                        ForEach(recentAlbums) { a in AlbumTile(album: a) }
                    }
                }
                let top = topArtists
                if !top.isEmpty {
                    Shelf(title: tr("Οι καλλιτέχνες σου")) {
                        ForEach(top) { a in ArtistTile(artist: a) }
                    }
                }
                let again = rediscover
                if !again.isEmpty {
                    Shelf(title: tr("Ανακάλυψε ξανά")) {
                        ForEach(again) { a in AlbumTile(album: a) }
                    }
                }
                let mine = store.playlists + store.saved.filter { !$0.muse }
                if !mine.isEmpty {
                    Shelf(title: tr("Τα playlists σου")) {
                        ForEach(mine) { p in PlaylistTile(p: p) }
                    }
                }
            }
            .padding(.bottom, 20)
        }
        .background(
            LinearGradient(colors: [Theme.accent.opacity(0.35), Theme.bg], startPoint: .top, endPoint: .center).ignoresSafeArea()
        )
        .refreshable { await store.loadLibrary() }
        .playerInset()
        .navigationBarHidden(true)
        .fullScreenCover(isPresented: $showRewind) {
            RewindView(year: rewindYear).environmentObject(store).environmentObject(player)
        }
    }
}

enum QuickItem: Identifiable {
    case liked
    case playlist(Playlist)
    case album(Album)
    var id: String {
        switch self {
        case .liked: return "liked"
        case .playlist(let p): return "p:" + p.id
        case .album(let a): return "a:" + a.key
        }
    }
}

struct QuickCard: View {
    @EnvironmentObject var store: Store
    let item: QuickItem

    var body: some View {
        NavigationLink(value: route) {
            HStack(spacing: 10) {
                art.frame(width: 54, height: 54)
                Text(title).font(.footnote.weight(.bold)).foregroundColor(.white).lineLimit(2).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .frame(height: 54)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.09)))
            .clipShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
    }

    private var route: Route {
        switch item {
        case .liked: return .liked
        case .playlist(let p): return .playlist(p.id)
        case .album(let a): return .album(a.key)
        }
    }
    private var title: String {
        switch item {
        case .liked: return tr("Αγαπημένα τραγούδια")
        case .playlist(let p): return playlistTitle(p)
        case .album(let a): return a.title
        }
    }
    @ViewBuilder private var art: some View {
        switch item {
        case .liked: LikedArt(size: 54)
        case .playlist(let p): PlaylistArt(p: p, size: 54)
        case .album(let a): Cover(path: a.cover, seed: a.key, size: 54, corner: 0)
        }
    }
}

/* ---------------- Search ---------------- */

struct SearchView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var player: Player
    @EnvironmentObject var social: SocialStore
    @State private var query = ""
    @State private var remote: [Playlist] = []
    /// "People" row (GET /users/search).
    @State private var people: [UserCard] = []
    // the library search runs once per query (not again on every unrelated re-render)
    @State private var resultsMemo = Memo<Found>()
    @State private var genresMemo = Memo<[(key: String, name: String, count: Int)]>()

    private struct Found {
        var songs: [Track]
        var artists: [Artist]
        var albums: [Album]
    }

    private let colors: [Color] = [Color(hex: "#E13300"), Color(hex: "#1E3264"), Color(hex: "#8D67AB"), Color(hex: "#148A08"), Color(hex: "#BA5D07"), Color(hex: "#E8115B"), Color(hex: "#509BF5"), Color(hex: "#27856A")]

    var body: some View {
        ScrollView {
            if query.trimmingCharacters(in: .whitespaces).isEmpty {
                browse
            } else {
                results
            }
        }
        .navigationTitle(tr("Αναζήτηση"))
        .searchable(text: $query, placement: Native.glass ? .automatic : .navigationBarDrawer(displayMode: .always), prompt: tr("Τι θέλεις να ακούσεις;"))
        .autocorrectionDisabled()
        .task(id: query) {
            let q = query.trimmingCharacters(in: .whitespaces)
            guard q.count >= 2 else {
                remote = []
                people = []
                return
            }
            try? await Task.sleep(nanoseconds: 300_000_000)
            if Task.isCancelled { return }
            remote = (try? await API.shared.searchPlaylists(q)) ?? []
            people = await social.searchPeople(q)
        }
        .playerInset()
        .background(Theme.bg)
    }

    private var browse: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionTitle(title: tr("Περιήγηση σε όλα"))
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                let lib = store.library
                let genres = genresMemo.get([ObjectIdentifier(lib)]) { Array(lib.genres().prefix(24)) }
                ForEach(0..<genres.count, id: \.self) { i in
                    let g = genres[i]
                    NavigationLink(value: Route.genre(g.key, g.name)) {
                        ZStack(alignment: .topLeading) {
                            colors[i % colors.count]
                            Text(g.name).font(.headline.weight(.bold)).foregroundColor(.white).padding(12).lineLimit(2)
                        }
                        .frame(height: 96)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private var results: some View {
        let q = query
        let lib = store.library
        let found = resultsMemo.get([q, ObjectIdentifier(lib)]) {
            // only the first 30 songs are shown: no need to keep the whole match list
            Found(songs: Array(lib.search(q).prefix(30)), artists: lib.searchArtists(q), albums: lib.searchAlbums(q))
        }
        let songs = found.songs
        let artists = found.artists
        let albums = found.albums
        return VStack(alignment: .leading, spacing: 0) {
            if songs.isEmpty && artists.isEmpty && albums.isEmpty && remote.isEmpty && people.isEmpty {
                Text(tr("Δεν βρέθηκε τίποτα για «\(q)»")).foregroundColor(Theme.muted).padding(30).frame(maxWidth: .infinity)
            }
            if let a = artists.first {
                SectionTitle(title: tr("Κορυφαίο αποτέλεσμα"))
                NavigationLink(value: Route.artist(a.key)) {
                    HStack(spacing: 14) {
                        Cover(path: a.cover, seed: a.key, size: 84, circle: true)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(a.name).font(.title2.weight(.bold)).foregroundColor(.white)
                            Text(tr("Καλλιτέχνης")).font(.subheadline).foregroundColor(Theme.muted)
                        }
                        Spacer()
                    }
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Theme.card))
                    .padding(.horizontal, 16)
                }
                .buttonStyle(.plain)
            }
            if !songs.isEmpty {
                SectionTitle(title: tr("Τραγούδια"))
                TrackList(tracks: Array(songs.prefix(30)), context: tr("Αναζήτηση: \(q)"))
            }
            if artists.count > 1 {
                Shelf(title: tr("Καλλιτέχνες")) {
                    ForEach(artists.prefix(15)) { a in ArtistTile(artist: a, width: 110) }
                }
            }
            if !albums.isEmpty {
                Shelf(title: "Albums") {
                    ForEach(albums.prefix(15)) { a in AlbumTile(album: a, width: 130) }
                }
            }
            if !remote.isEmpty {
                Shelf(title: "Playlists") {
                    ForEach(remote) { p in PlaylistTile(p: p, width: 130) }
                }
            }
            if !people.isEmpty {
                Shelf(title: tr("Άτομα")) {
                    ForEach(people) { u in
                        NavigationLink(value: Route.profile(u.id)) {
                            VStack(spacing: 8) {
                                Avatar(u, size: 96)
                                Text(u.name).font(.subheadline.weight(.semibold)).foregroundColor(.white).lineLimit(1)
                                Text(u.following == true ? tr("Ακολουθείς") : tr("Προφίλ")).font(.caption).foregroundColor(Theme.muted)
                            }
                            .frame(width: 104)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(.bottom, 20)
    }
}

/* ---------------- Library ---------------- */

struct LibraryView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var social: SocialStore
    @ObservedObject private var downloads = Downloads.shared
    @EnvironmentObject var router: Router
    @State private var filter = 0
    @State private var az = false
    @State private var creating = false
    @State private var newName = ""

    private struct Entry: Identifiable {
        let id: String
        let name: String
        let sub: String
        let route: Route
        let art: AnyView
    }

    private var entries: [Entry] {
        var out: [Entry] = []
        if filter == 0 || filter == 1 {
            out.append(Entry(id: "liked", name: tr("Αγαπημένα τραγούδια"), sub: tr("Playlist · \(store.liked.count) τραγούδια"), route: .liked, art: AnyView(LikedArt(size: 58))))
            let dl = Downloads.shared
            if dl.count > 0 || dl.busy || store.offline {
                let sub = dl.progressText ?? tr("\(dl.count) τραγούδια · \(fmtBytes(dl.bytes))")
                out.append(Entry(id: "downloads", name: tr("Λήψεις"), sub: sub, route: .downloads, art: AnyView(
                    Image(systemName: "arrow.down.circle.fill").font(.system(size: 26)).foregroundColor(.white).frame(width: 58, height: 58)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Theme.gradient))
                )))
            }
            for p in store.playlists + store.saved {
                let sub = p.muse ? "Playlist · Muse" : (store.isOwn(p.id) ? tr("Playlist · \(p.trackIds.count) τραγούδια") : "Playlist · \(p.ownerName)")
                out.append(Entry(id: "p" + p.id, name: playlistTitle(p), sub: sub, route: .playlist(p.id), art: AnyView(PlaylistArt(p: p, size: 58))))
            }
            // other people's playlists I can edit: "by <owner>" with the collab mark
            for p in social.collab where !store.isOwn(p.id) {
                out.append(Entry(id: "c" + p.id, name: p.name, sub: tr("Συνεργατικό · από \(p.ownerName)"), route: .playlist(p.id), art: AnyView(
                    PlaylistArt(p: p, size: 58).overlay(alignment: .bottomTrailing) {
                        Image(systemName: "person.2.fill").font(.system(size: 10, weight: .bold)).foregroundColor(.white)
                            .padding(4).background(Circle().fill(Theme.accent)).offset(x: 4, y: 4)
                    }
                )))
            }
        }
        if filter == 0 || filter == 2 {
            for name in store.followed {
                if let a = store.library.artists[artistKey(name)] {
                    out.append(Entry(id: "a" + a.key, name: a.name, sub: tr("Καλλιτέχνης"), route: .artist(a.key), art: AnyView(Cover(path: a.cover, seed: a.key, size: 58, circle: true))))
                }
            }
        }
        if filter == 0 || filter == 3 {
            for k in store.recentAlbums {
                if let al = store.library.albums[k] {
                    out.append(Entry(id: "al" + k, name: al.title, sub: "Album · \(al.artist)", route: .album(k), art: AnyView(Cover(path: al.cover, seed: k, size: 58))))
                }
            }
        }
        if az { out.sort { fold($0.name) < fold($1.name) } }
        return out
    }

    var body: some View {
        List {
            Section {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        if filter != 0 {
                            Button { filter = 0 } label: {
                                Image(systemName: "xmark").font(.caption.weight(.bold)).foregroundColor(.white).frame(width: 32, height: 32).background(Circle().fill(Theme.card2))
                            }
                            .buttonStyle(.plain)
                        }
                        ForEach([1, 2, 3], id: \.self) { f in
                            if filter == 0 || filter == f {
                                Chip(title: f == 1 ? "Playlists" : (f == 2 ? tr("Καλλιτέχνες") : "Albums"), on: filter == f) { filter = filter == f ? 0 : f }
                            }
                        }
                    }
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))

                HStack {
                    Spacer()
                    Button { az.toggle() } label: {
                        Label(az ? tr("Α-Ω") : tr("Πρόσφατα"), systemImage: "arrow.up.arrow.down").font(.footnote.weight(.semibold)).foregroundColor(Theme.muted)
                    }
                    .buttonStyle(.plain)
                }
                .listRowBackground(Color.clear)

                ForEach(entries) { e in
                    NavigationLink(value: e.route) {
                        HStack(spacing: 12) {
                            e.art
                            VStack(alignment: .leading, spacing: 3) {
                                Text(e.name).foregroundColor(.white).lineLimit(1)
                                Text(e.sub).font(.subheadline).foregroundColor(Theme.muted).lineLimit(1)
                            }
                        }
                    }
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }
                if entries.count <= 1 && filter != 3 {
                    Text(tr("Ακολούθησε καλλιτέχνες ή φτιάξε ένα playlist με το + και θα εμφανίζονται εδώ.")).font(.subheadline).foregroundColor(Theme.muted)
                        .listRowBackground(Color.clear)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Theme.bg)
        .navigationTitle(tr("Η βιβλιοθήκη σου"))
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button { router.library.append(.importPlaylist) } label: { Image(systemName: "square.and.arrow.down") }
                    .accessibilityLabel(tr("Εισαγωγή playlist"))
            }
            ToolbarItem(placement: .navigationBarTrailing) {
                Button { creating = true } label: { Image(systemName: "plus") }
            }
        }
        .alert(tr("Νέο playlist"), isPresented: $creating) {
            TextField(tr("Όνομα playlist"), text: $newName)
            Button(tr("Δημιουργία")) {
                let id = store.createPlaylist(newName)
                newName = ""
                router.library.append(.playlist(id))
            }
            Button(tr("Άκυρο"), role: .cancel) {}
        }
        .refreshable { await store.loadLibrary() }
        .playerInset()
    }
}
