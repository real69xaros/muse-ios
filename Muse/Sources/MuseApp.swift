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
        // dark, Muse-coloured bars everywhere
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
        if url.scheme == "muse", url.host == "nowplaying" {
            // tapped a widget
            if player.index != nil { player.showNowPlaying = true }
            return
        }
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
                    .foregroundColor(.black)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(Capsule().fill(Color.white))
                    .shadow(radius: 10)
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
        TabView(selection: $router.tab) {
            NavigationStack(path: $router.home) {
                HomeView().navigationDestination(for: Route.self) { RouteView(route: $0) }
            }
            .tabItem { Label(tr("Αρχική"), systemImage: "house.fill") }
            .tag(Tab.home)

            NavigationStack(path: $router.search) {
                SearchView().navigationDestination(for: Route.self) { RouteView(route: $0) }
            }
            .tabItem { Label(tr("Αναζήτηση"), systemImage: "magnifyingglass") }
            .tag(Tab.search)

            NavigationStack(path: $router.library) {
                LibraryView().navigationDestination(for: Route.self) { RouteView(route: $0) }
            }
            .tabItem { Label(tr("Η βιβλιοθήκη σου"), systemImage: "books.vertical.fill") }
            .tag(Tab.library)
        }
        .overlay(alignment: .bottom) {
            if player.index != nil {
                MiniPlayer().padding(.bottom, 52)
            }
        }
        .overlay(alignment: .top) {
            if store.offline {
                Label(tr("Είσαι offline"), systemImage: "wifi.slash")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(Color.orange.opacity(0.85)))
            }
        }
        .fullScreenCover(isPresented: $player.showNowPlaying) { NowPlayingView() }
        .sheet(item: Binding(get: { router.addToPlaylist.map { IdList(ids: $0) } }, set: { router.addToPlaylist = $0?.ids })) { l in
            AddToPlaylistSheet(ids: l.ids)
        }
    }
}

struct IdList: Identifiable {
    let ids: [String]
    var id: String { ids.joined(separator: ",") }
}
