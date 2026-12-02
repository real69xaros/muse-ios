import SwiftUI
import UIKit

@main
struct MuseApp: App {
    @StateObject private var store: Store
    @StateObject private var player: Player
    @StateObject private var router = Router()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        L10n.lang = L10n.initial()
        _store = StateObject(wrappedValue: Store())
        _player = StateObject(wrappedValue: Player())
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
                .preferredColorScheme(.dark)
                .tint(Theme.accent2)
                .task {
                    player.attach(store)
                    await store.boot()
                    player.libraryReady()
                }
                .onOpenURL { url in open(url) }
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active {
                Task { await store.syncNow() }
            }
        }
    }

    /// muse://playlist/<id> and https://usemuse.space/p/<id> links open the playlist.
    private func open(_ url: URL) {
        let parts = url.pathComponents.filter { $0 != "/" }
        var id: String?
        if url.scheme == "muse", url.host == "playlist" { id = parts.first }
        if url.host?.hasSuffix("usemuse.space") == true, parts.count >= 2, parts[0] == "p" { id = parts[1] }
        if let id {
            router.tab = .library
            router.library.append(.playlist(id))
        }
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

    /// iOS 26+: Liquid Glass tab bar that shrinks while scrolling, a separate search button, and the
    /// player docked above the tab bar like Apple Music. Older iOS: the classic tab bar + mini player.
    @ViewBuilder
    var tabs: some View {
        #if compiler(>=6.2)
        if #available(iOS 26, *) {
            TabView(selection: $router.tab) {
                SwiftUI.Tab(tr("Αρχική"), systemImage: "house.fill", value: Tab.home) { homeStack }
                SwiftUI.Tab(tr("Η βιβλιοθήκη σου"), systemImage: "books.vertical.fill", value: Tab.library) { libraryStack }
                SwiftUI.Tab(tr("Αναζήτηση"), systemImage: "magnifyingglass", value: Tab.search, role: .search) { searchStack }
            }
            .tabBarMinimizeBehavior(.onScrollDown)
            .tabViewBottomAccessory { NowPlayingAccessory() }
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
        }
        .overlay(alignment: .bottom) {
            if player.index != nil {
                MiniPlayer().padding(.bottom, 52)
            }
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
