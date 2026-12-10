import SwiftUI
import UIKit
import Combine

@main
struct MuseApp: App {
    @StateObject private var store: Store
    @StateObject private var player: Player
    @StateObject private var router = Router()
    @StateObject private var social = SocialStore()
    /// A shared link waiting for the library (opened before sign-in or before the library loaded).
    @State private var pendingLink: MuseLink?
    @State private var booted = false
    @Environment(\.scenePhase) private var scenePhase

    init() {
        L10n.lang = L10n.initial()
        _store = StateObject(wrappedValue: Store())
        _player = StateObject(wrappedValue: Player())
        // 7-day signature refresh without a PC (Settings → Auto-refresh)
        AutoRefresh.registerBackground()
        // WireGuard loopback reflector for the tunnel "Muse" (replaces LocalDevVPN)
        AutoRefresh.startTunnel()
        // iOS 26+: the system's Liquid Glass bars. Before that: dark, Muse-coloured bars.
        guard !Native.glass else { return }
        let nav = UINavigationBarAppearance()
        nav.configureWithTransparentBackground()
        nav.titleTextAttributes = [.foregroundColor: UIColor.white]
        nav.largeTitleTextAttributes = [.foregroundColor: UIColor.white]
        UINavigationBar.appearance().standardAppearance = nav
        UINavigationBar.appearance().scrollEdgeAppearance = nav
        UINavigationBar.appearance().tintColor = .white
        let tab = UITabBarAppearance()
        tab.configureWithDefaultBackground()
        tab.backgroundColor = UIColor(red: 0.07, green: 0.06, blue: 0.09, alpha: 0.92)
        UITabBar.appearance().standardAppearance = tab
        UITabBar.appearance().scrollEdgeAppearance = tab
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .environmentObject(player)
                .environmentObject(router)
                .environmentObject(social)
                .preferredColorScheme(.dark)
                .tint(Theme.accent2)
                .task {
                    player.attach(store)
                    let p = player
                    AutoRefresh.isMusicPlaying = { p.isPlaying }
                    social.attach(store: store, player: player)
                    await store.boot()
                    player.libraryReady()
                    booted = true
                    retryPending()
                }
                .onOpenURL { url in open(url) }
                // a link that came before the library: open it as soon as the library (re)loads
                .onReceive(store.$library.receive(on: DispatchQueue.main)) { _ in retryPending() }
                .onChange(of: store.loadingLibrary) { _ in retryPending() }
                .onChange(of: store.phase) { _ in retryPending() }
                // Apple's 2FA prompt for an auto-refresh, over whatever is on screen
                .modifier(AutoRefreshPrompt())
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active {
                Task {
                    await store.syncNow()
                    await social.refreshAll()
                }
                Task {
                    await AutoRefresh.shared.refresh()
                    // still close to expiry (e.g. VPN was off): tell the user now, not when it stops opening
                    AutoRefresh.shared.checkExpiryWarning()
                    // a newer Muse on the server: sign + install it here (Settings → Auto-refresh)
                    // never while music plays: iOS closes Muse during the install
                    if !player.isPlaying { await AutoRefresh.shared.autoUpdateIfNeeded(interactive: true) }
                }
            }
        }
    }

    /// Shared links (muse://… and https://usemuse.space/…): songs, albums, artists, playlists.
    /// Songs / albums / artists need the library: until it is loaded the link waits in `pendingLink`.
    private func open(_ url: URL) {
        guard let link = MuseLink(url) else { return }
        if case .playlist(let id) = link {
            // the playlist screen fetches it by itself
            show(.playlist(id))
            return
        }
        if case .jam(let id, let token) = link {
            Task {
                guard store.phase == .signedIn else { pendingLink = link; return }
                _ = await social.joinJam(id, inviteToken: token)
            }
            return
        }
        if !handle(link) { pendingLink = link }
    }

    /// Opens a pending link once the library is there.
    private func retryPending() {
        guard let link = pendingLink else { return }
        if handle(link) { pendingLink = nil }
    }

    /// The library is final once the app has booted, the user is signed in and no reload is running;
    /// before that a link that is not found yet stays pending (no "not found" toast).
    private var libraryFinal: Bool {
        booted && store.phase == .signedIn && !store.loadingLibrary
    }

    /// true = done (opened, or "not found" shown); false = keep it pending.
    private func handle(_ link: MuseLink) -> Bool {
        guard store.phase == .signedIn else { return false }
        if case .jam(let id, let token) = link {
            Task { _ = await social.joinJam(id, inviteToken: token) }
            return true
        }
        let lib = store.library
        let final = libraryFinal
        switch link {
        case .track(let id):
            guard let t = lib.byId[id], let al = lib.albums[t.albumKey] else {
                if final { store.showToast(tr("Το τραγούδι δεν βρέθηκε")) }
                return final
            }
            show(.album(al.key))
            player.playTrack(t, in: al.tracks, context: al.title)
        case .album(let id):
            guard let t = lib.byId[id], lib.albums[t.albumKey] != nil else {
                if final { store.showToast(tr("Το album δεν βρέθηκε")) }
                return final
            }
            show(.album(t.albumKey))
        case .artist(let name):
            let key = artistKey(name)
            guard lib.artists[key] != nil else {
                if final { store.showToast(tr("Ο καλλιτέχνης δεν βρέθηκε")) }
                return final
            }
            show(.artist(key))
        case .playlist(let id):
            show(.playlist(id))
        case .jam:
            break
        }
        return true
    }

    private func show(_ r: Route) {
        player.showNowPlaying = false
        router.tab = .library
        router.library.append(r)
    }
}

/// Links shared to others (Discord shows rich embeds for the https form) and the app's deep links.
/// Song: /t/<trackId> · Album: /a/<id of the album's first track> · Artist: /ar/<lowercase name> · Playlist: /p/<id>
enum MuseLink: Equatable {
    case track(String)
    case album(String)
    case artist(String)
    case playlist(String)
    case jam(id: String, token: String)

    static let web = "https://usemuse.space"

    /// Artist link from a display name (same normalisation as `artistKey`).
    static func forArtist(named name: String) -> MuseLink {
        .artist(name.trimmingCharacters(in: .whitespaces).lowercased())
    }

    /// Album link: shared through the album's first track.
    static func forAlbum(_ al: Album) -> MuseLink? {
        al.tracks.first.map { .album($0.id) }
    }

    var webURL: URL {
        let s: String
        switch self {
        case .track(let id): s = "\(Self.web)/t/\(Self.encode(id))"
        case .album(let id): s = "\(Self.web)/a/\(Self.encode(id))"
        case .artist(let name): s = "\(Self.web)/ar/\(Self.encode(name))"
        case .playlist(let id): s = "\(Self.web)/p/\(Self.encode(id))"
        case .jam(let id, let token): s = "\(Self.web)/j/\(Self.encode(id))?t=\(Self.encode(token))"
        }
        return URL(string: s) ?? URL(string: Self.web)!
    }

    /// Parses muse://track|album|artist|playlist|jam/<…> and https://usemuse.space/t|a|ar|p|j/<…>.
    init?(_ url: URL) {
        guard let c = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = c.scheme?.lowercased() else { return nil }
        // split before decoding, so an artist name with an encoded "/" stays one piece
        var segs = c.percentEncodedPath.split(separator: "/").map { String($0).removingPercentEncoding ?? String($0) }
        let kind: String
        if scheme == "muse" {
            guard let h = c.host?.lowercased(), !h.isEmpty else { return nil }
            kind = h
        } else if scheme == "https" || scheme == "http", let h = c.host?.lowercased(), h == "usemuse.space" || h.hasSuffix(".usemuse.space") {
            guard !segs.isEmpty else { return nil }
            kind = segs.removeFirst().lowercased()
        } else {
            return nil
        }
        guard let value = segs.first else { return nil }
        switch kind {
        case "track", "t":
            guard Self.validId(value) else { return nil }
            self = .track(value)
        case "album", "a":
            guard Self.validId(value) else { return nil }
            self = .album(value)
        case "artist", "ar":
            let name = value.trimmingCharacters(in: .whitespaces).lowercased()
            guard !name.isEmpty else { return nil }
            self = .artist(name)
        case "playlist", "p":
            guard Self.validId(value) else { return nil }
            self = .playlist(value)
        case "jam", "j":
            guard Self.validId(value) else { return nil }
            let token = (c.queryItems?.first(where: { $0.name == "t" })?.value ?? "")
                .trimmingCharacters(in: .whitespaces)
            guard !token.isEmpty, token.count <= 128,
                  token.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }) else { return nil }
            self = .jam(id: value, token: token)
        default:
            return nil
        }
    }

    private static func validId(_ s: String) -> Bool {
        !s.isEmpty && s.count <= 64 && s.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
    }

    /// Strict percent-encoding: only ASCII letters, digits and -._~ stay as they are
    /// (Greek or other non-ASCII names are encoded too, so the URL is valid everywhere).
    static func encode(_ s: String) -> String {
        var allowed = CharacterSet()
        allowed.insert(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }
}

struct RootView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var player: Player
    @EnvironmentObject var router: Router

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            switch store.phase {
            case .starting:
                Image("Logo").resizable().scaledToFit().frame(width: 110)
            case .signedOut:
                AuthView()
            case .signedIn:
                MainView().id(store.theme)
            }
        }
        .overlay(alignment: .top) {
            if let t = store.toast {
                Text(t)
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(Native.glass ? .white : .black)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 11)
                    .background { if !Native.glass { Capsule().fill(Color.white) } }
                    .modifier(GlassToast())
                    .shadow(color: .black.opacity(Native.glass ? 0.15 : 0.3), radius: 10)
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .id(t)
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: store.toast)
    }
}

struct MainView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var player: Player
    @EnvironmentObject var router: Router
    @EnvironmentObject var social: SocialStore

    var body: some View {
        tabs
        .overlay(alignment: .top) {
            if store.offline {
                Label(tr("Είσαι offline"), systemImage: "wifi.slash")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .museGlass(tint: Color.orange.opacity(0.7))
            }
        }
        .fullScreenCover(isPresented: $player.showNowPlaying) { NowPlayingView() }
        // while the full-screen player is open, it shows this sheet itself (else it opens behind it)
        .sheet(item: Binding(get: { player.showNowPlaying ? nil : router.addToPlaylist.map { IdList(ids: $0) } }, set: { router.addToPlaylist = $0?.ids })) { l in
            AddToPlaylistSheet(ids: l.ids)
        }
        // "Send to…" and the Jam sheet (the full-screen player shows its own while it is open)
        .background {
            Color.clear.sheet(item: Binding(get: { player.showNowPlaying ? nil : social.sendItem }, set: { social.sendItem = $0 })) { item in
                SendToSheet(item: item)
            }
        }
        .background {
            Color.clear.sheet(isPresented: Binding(get: { !player.showNowPlaying && social.showJam }, set: { social.showJam = $0 })) {
                JamSheet()
            }
        }
    }
}

extension MainView {
    private var homeStack: some View {
        NavigationStack(path: $router.home) {
            HomeView().navigationDestination(for: Route.self) { RouteView(route: $0) }
        }
    }

    private var searchStack: some View {
        NavigationStack(path: $router.search) {
            SearchView().navigationDestination(for: Route.self) { RouteView(route: $0) }
        }
    }

    private var libraryStack: some View {
        NavigationStack(path: $router.library) {
            LibraryView().navigationDestination(for: Route.self) { RouteView(route: $0) }
        }
    }

    private var friendsStack: some View {
        NavigationStack(path: $router.friends) {
            FriendsView().navigationDestination(for: Route.self) { RouteView(route: $0) }
        }
    }

    /// iOS 26+: Liquid Glass tab bar that shrinks while scrolling, a separate search button, and the
    /// player docked above the tab bar like Apple Music. Older iOS: the classic tab bar + mini player.
    @ViewBuilder
    var tabs: some View {
        #if compiler(>=6.2)
        if #available(iOS 26, *) {
            TabView(selection: $router.tab) {
                SwiftUI.Tab(tr("Αρχική"), systemImage: "house.fill", value: Tab.home) { homeStack }
                SwiftUI.Tab(tr("Η βιβλιοθήκη σου"), systemImage: "books.vertical.fill", value: Tab.library) { libraryStack }
                SwiftUI.Tab(tr("Φίλοι"), systemImage: "person.2.fill", value: Tab.friends) { friendsStack }
                    .badge(social.badge)
                SwiftUI.Tab(tr("Αναζήτηση"), systemImage: "magnifyingglass", value: Tab.search, role: .search) { searchStack }
            }
            .tabBarMinimizeBehavior(.onScrollDown)
            .tabViewBottomAccessory { NowPlayingAccessory() }
            .overlay(alignment: .bottom) {
                if social.jam != nil {
                    JamCapsule().padding(.bottom, 118)
                }
            }
        } else {
            legacyTabs
        }
        #else
        legacyTabs
        #endif
    }

    private var legacyTabs: some View {
        TabView(selection: $router.tab) {
            homeStack
                .tabItem { Label(tr("Αρχική"), systemImage: "house.fill") }
                .tag(Tab.home)
            searchStack
                .tabItem { Label(tr("Αναζήτηση"), systemImage: "magnifyingglass") }
                .tag(Tab.search)
            libraryStack
                .tabItem { Label(tr("Η βιβλιοθήκη σου"), systemImage: "books.vertical.fill") }
                .tag(Tab.library)
            friendsStack
                .tabItem { Label(tr("Φίλοι"), systemImage: "person.2.fill") }
                .badge(social.badge)
                .tag(Tab.friends)
        }
        .overlay(alignment: .bottom) {
            VStack(spacing: 6) {
                // the Jam pill sits right above the mini player
                if social.jam != nil { JamCapsule() }
                if player.index != nil { MiniPlayer() }
            }
            .padding(.bottom, 52)
        }
    }
}

/// The toast on a glass capsule (iOS 26+).
private struct GlassToast: ViewModifier {
    func body(content: Content) -> some View {
        if Native.glass { content.museGlass() } else { content }
    }
}

struct IdList: Identifiable {
    let ids: [String]
    var id: String { ids.joined(separator: ",") }
}
