import SwiftUI
import UIKit

/// Light haptics for social actions (send, follow, join).
enum Haptics {
    static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
}

/* ---------------- Friends tab: Activity / Messages ---------------- */

struct FriendsView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var social: SocialStore
    @EnvironmentObject var router: Router
    @AppStorage("friendsSegment") private var segment = 0
    @State private var query = ""
    @State private var results: [UserCard] = []
    @State private var searching = false
    @State private var newMessage = false
    @State private var newGroup = false

    var body: some View {
        Group {
            if !query.trimmingCharacters(in: .whitespaces).isEmpty {
                PeopleResults(people: results, searching: searching)
            } else if segment == 0 {
                ActivityList()
            } else {
                ChatListView()
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if query.isEmpty {
                Picker("", selection: $segment) {
                    Text(tr("Δραστηριότητα")).tag(0)
                    Text(social.unread > 0 ? tr("Μηνύματα (\(social.unread))") : tr("Μηνύματα")).tag(1)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(Theme.bg.opacity(0.95))
            }
        }
        .background(Theme.bg)
        .navigationTitle(tr("Φίλοι"))
        .searchable(text: $query, prompt: tr("Βρες άτομα"))
        .autocorrectionDisabled()
        .task(id: query) {
            let q = query.trimmingCharacters(in: .whitespaces)
            guard !q.isEmpty else {
                results = []
                return
            }
            searching = true
            try? await Task.sleep(nanoseconds: 250_000_000)
            if Task.isCancelled { return }
            results = await social.searchPeople(q)
            searching = false
        }
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                Button { router.friends.append(.profile(store.user?.id ?? "me")) } label: {
                    Avatar(name: store.user?.name ?? "", path: store.avatarUrl, seed: store.user?.id ?? "me", size: 30)
                }
                .accessibilityLabel(tr("Το προφίλ μου"))
            }
            ToolbarItem(placement: .navigationBarTrailing) {
                Menu {
                    Button { newMessage = true } label: { Label(tr("Νέο μήνυμα"), systemImage: "square.and.pencil") }
                    Button { newGroup = true } label: { Label(tr("Νέα ομάδα"), systemImage: "person.3") }
                    Divider()
                    Button { social.showJam = true } label: { Label(social.jam == nil ? tr("Ξεκίνα ένα Jam") : "Jam", systemImage: "person.2.wave.2") }
                } label: {
                    Image(systemName: "square.and.pencil")
                }
            }
        }
        .sheet(isPresented: $newMessage) {
            UserPickerSheet(title: tr("Νέο μήνυμα"), multiple: false) { users in
                guard let u = users.first else { return }
                Task {
                    if let c = await social.openDM(u.id) {
                        segment = 1
                        router.friends.append(.chat(c.id))
                    }
                }
            }
        }
        .sheet(isPresented: $newGroup) { NewGroupSheet() }
        .playerInset()
    }
}

/* ---------------- activity ---------------- */

struct ActivityList: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var social: SocialStore
    @EnvironmentObject var router: Router

    var body: some View {
        List {
            if social.invitesCount > 0 || !social.invites.isEmpty {
                Section {
                    NavigationLink(value: Route.invites) {
                        Label {
                            Text(tr("Προσκλήσεις"))
                        } icon: {
                            Image(systemName: "envelope.badge").foregroundColor(Theme.accent2)
                        }
                        .badge(social.invites.groups.count + social.invites.jams.count)
                    }
                }
                .listRowBackground(Theme.card)
            }
            if social.jam != nil {
                Section {
                    JamCapsule().frame(maxWidth: .infinity)
                }
                .listRowBackground(Color.clear)
            }
            Section {
                if social.activity.isEmpty {
                    if social.activityLoaded {
                        SocialEmpty(icon: "person.2.wave.2", title: tr("Ακολούθησε φίλους για να βλέπεις τι ακούνε"), text: tr("Βρες άτομα με την αναζήτηση εδώ πάνω."))
                            .listRowBackground(Color.clear)
                    } else {
                        ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear)
                    }
                }
                ForEach(social.activity) { a in
                    FriendActivityRow(item: a)
                        .listRowBackground(Color.clear)
                        .swipeActions(edge: .trailing) {
                            Button {
                                Task { if let c = await social.openDM(a.user.id) { router.go(.chat(c.id)) } }
                            } label: { Label(tr("Μήνυμα"), systemImage: "message") }
                            .tint(Theme.accent)
                        }
                }
            } header: {
                if !social.activity.isEmpty { Text(tr("Τι ακούνε οι φίλοι σου")) }
            }
            let others = social.friends.filter { f in !social.activity.contains { $0.user.id == f.id } }
            if !others.isEmpty {
                Section(tr("Ακολουθείς")) {
                    ForEach(others) { u in
                        NavigationLink(value: Route.profile(u.id)) { UserRow(user: u) }
                            .listRowBackground(Color.clear)
                    }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .refreshable {
            await social.refreshAll()
            await social.loadFriends()
        }
        // friend activity every ~30 s while this is on screen (and on every pulse)
        .task {
            await social.loadFriends()
            while !Task.isCancelled {
                await social.loadActivity()
                try? await Task.sleep(nanoseconds: 30_000_000_000)
            }
        }
    }
}

/// A friend and what they play: tap the song = play it, tap the name = their profile.
struct FriendActivityRow: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var social: SocialStore
    @EnvironmentObject var router: Router
    let item: ActivityItem

    var body: some View {
        let l = item.listening
        let t = store.library.byId[l.trackId]
        HStack(spacing: 12) {
            Button { router.go(.profile(item.user.id)) } label: {
                Avatar(item.user, size: 46)
                    .overlay(alignment: .bottomTrailing) {
                        if l.live {
                            Circle().fill(Theme.accent2).frame(width: 12, height: 12).overlay(Circle().stroke(Theme.bg, lineWidth: 2))
                        }
                    }
            }
            .buttonStyle(.borderless)
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Button { router.go(.profile(item.user.id)) } label: {
                        Text(item.user.name).font(.subheadline.weight(.semibold)).foregroundColor(.white).lineLimit(1)
                    }
                    .buttonStyle(.borderless)
                    Spacer(minLength: 4)
                    ListeningBadge(listening: l)
                }
                Button { social.playTrack(l.trackId, context: item.user.name) } label: {
                    HStack(spacing: 8) {
                        Cover(path: t?.coverUrl, seed: t?.albumKey ?? l.trackId, size: 34, corner: 4)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(t?.title ?? tr("Άγνωστο τραγούδι")).font(.footnote.weight(.medium)).foregroundColor(.white).lineLimit(1)
                            Text(t?.artist ?? "").font(.caption).foregroundColor(Theme.muted).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
            }
            if let jid = l.jamId, social.jam?.id != jid {
                Button(tr("Μπες")) {
                    Haptics.tap()
                    Task { await social.joinJam(jid) }
                }
                .font(.caption.weight(.bold))
                .foregroundColor(.black)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Capsule().fill(Color.white))
                .buttonStyle(.borderless)
            }
        }
        .padding(.vertical, 4)
        .contextMenu {
            Button { social.playTrack(l.trackId, context: item.user.name) } label: { Label(tr("Αναπαραγωγή"), systemImage: "play") }
            if let t {
                Button { social.sendItem = .track(t) } label: { Label(tr("Αποστολή σε φίλο"), systemImage: "paperplane") }
            }
            Divider()
            Button { router.go(.profile(item.user.id)) } label: { Label(tr("Προβολή προφίλ"), systemImage: "person.crop.circle") }
            Button {
                Task { if let c = await social.openDM(item.user.id) { router.go(.chat(c.id)) } }
            } label: { Label(tr("Μήνυμα"), systemImage: "message") }
        }
    }
}

/* ---------------- people ---------------- */

/// Avatar, name and what they play now.
struct UserRow: View {
    @EnvironmentObject var store: Store
    let user: UserCard
    var subtitle: String? = nil

    var body: some View {
        HStack(spacing: 12) {
            Avatar(user, size: 42)
            VStack(alignment: .leading, spacing: 2) {
                Text(user.name).font(.body.weight(.medium)).foregroundColor(.white).lineLimit(1)
                if let subtitle {
                    Text(subtitle).font(.caption).foregroundColor(Theme.muted).lineLimit(1)
                } else if let l = user.listening, let t = store.library.byId[l.trackId] {
                    HStack(spacing: 4) {
                        if l.live { LiveBars(height: 9) }
                        Text("\(t.title) · \(t.artist)").font(.caption).foregroundColor(Theme.muted).lineLimit(1)
                    }
                }
            }
            Spacer(minLength: 0)
            if user.role == "admin" {
                Text(tr("Διαχειριστής")).font(.caption2.weight(.semibold)).foregroundColor(Theme.accent2)
            }
        }
    }
}

/// Follow / Following button with its own state.
struct FollowButton: View {
    @EnvironmentObject var social: SocialStore
    let userId: String
    @State var following: Bool
    @State private var busy = false

    var body: some View {
        Button {
            let on = !following
            busy = true
            Haptics.tap()
            Task {
                if await social.setFollow(userId, on) { following = on }
                busy = false
            }
        } label: {
            Text(following ? tr("Ακολουθείς") : tr("Ακολούθησε"))
                .font(.caption.weight(.bold))
                .foregroundColor(following ? .white : .black)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Capsule().fill(following ? Theme.card2 : Color.white))
        }
        .buttonStyle(.borderless)
        .disabled(busy)
    }
}

struct PeopleResults: View {
    @EnvironmentObject var store: Store
    let people: [UserCard]
    let searching: Bool

    var body: some View {
        List {
            if people.isEmpty {
                if searching {
                    ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear)
                } else {
                    SocialEmpty(icon: "person.fill.questionmark", title: tr("Δεν βρέθηκε κανείς")).listRowBackground(Color.clear)
                }
            }
            ForEach(people) { u in
                HStack {
                    NavigationLink(value: Route.profile(u.id)) { UserRow(user: u) }
                    if u.id != store.user?.id {
                        FollowButton(userId: u.id, following: u.following ?? false)
                    }
                }
                .listRowBackground(Color.clear)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.immediately)
    }
}

/// Followers / following of someone.
struct PeopleListView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var social: SocialStore
    let userId: String
    let followers: Bool
    @State private var people: [UserCard] = []
    @State private var loaded = false

    var body: some View {
        List {
            if loaded && people.isEmpty {
                SocialEmpty(icon: "person.2", title: followers ? tr("Κανένας ακόλουθος ακόμα") : tr("Δεν ακολουθεί κανέναν ακόμα"))
                    .listRowBackground(Color.clear)
            }
            ForEach(people) { u in
                HStack {
                    NavigationLink(value: Route.profile(u.id)) { UserRow(user: u) }
                    if u.id != store.user?.id {
                        FollowButton(userId: u.id, following: u.following ?? false)
                    }
                }
                .listRowBackground(Color.clear)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Theme.bg)
        .navigationTitle(followers ? tr("Ακόλουθοι") : tr("Ακολουθεί"))
        .navigationBarTitleDisplayMode(.inline)
        .overlay { if !loaded { ProgressView() } }
        .task {
            if followers {
                people = await social.followers(userId)
            } else {
                people = await social.following(userId)
            }
            loaded = true
        }
        .playerInset()
    }
}

/* ---------------- invites ---------------- */

struct InvitesView: View {
    @EnvironmentObject var social: SocialStore
    @EnvironmentObject var router: Router

    var body: some View {
        List {
            if social.invites.isEmpty {
                SocialEmpty(icon: "envelope.open", title: tr("Δεν έχεις προσκλήσεις")).listRowBackground(Color.clear)
            }
            if !social.invites.jams.isEmpty {
                Section("Jam") {
                    ForEach(social.invites.jams) { j in
                        HStack(spacing: 12) {
                            Image(systemName: "headphones").font(.title3).foregroundColor(.white)
                                .frame(width: 42, height: 42).background(Circle().fill(Theme.gradient))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(tr("Jam του \(j.host?.name ?? j.inviter?.name ?? "")")).font(.subheadline.weight(.semibold)).foregroundColor(.white)
                                Text(tr("\(j.memberCount) άτομα ακούνε μαζί")).font(.caption).foregroundColor(Theme.muted)
                            }
                            Spacer()
                            Button(tr("Μπες")) {
                                Haptics.tap()
                                Task { await social.joinJam(j.jamId) }
                            }
                            .buttonStyle(.borderedProminent)
                        }
                        .swipeActions {
                            Button(role: .destructive) { social.declineJam(j.jamId) } label: { Label(tr("Απόρριψη"), systemImage: "xmark") }
                        }
                    }
                }
                .listRowBackground(Theme.card)
            }
            if !social.invites.groups.isEmpty {
                Section(tr("Ομάδες")) {
                    ForEach(social.invites.groups) { g in
                        HStack(spacing: 12) {
                            Avatar(name: g.name, path: nil, seed: g.chatId, size: 42)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(g.name).font(.subheadline.weight(.semibold)).foregroundColor(.white)
                                Text(tr("Από \(g.inviter?.name ?? "")") + " · " + tr("\(g.memberCount) μέλη")).font(.caption).foregroundColor(Theme.muted)
                            }
                            Spacer()
                            Button(tr("Αποδοχή")) {
                                Haptics.tap()
                                Task { if let c = await social.acceptGroup(g.chatId) { router.go(.chat(c.id)) } }
                            }
                            .buttonStyle(.borderedProminent)
                        }
                        .swipeActions {
                            Button(role: .destructive) { social.declineGroup(g.chatId) } label: { Label(tr("Απόρριψη"), systemImage: "xmark") }
                        }
                    }
                }
                .listRowBackground(Theme.card)
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.bg)
        .navigationTitle(tr("Προσκλήσεις"))
        .navigationBarTitleDisplayMode(.inline)
        .task { await social.loadInvites() }
        .refreshable { await social.loadInvites() }
        .playerInset()
    }
}
