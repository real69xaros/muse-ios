import SwiftUI
import UIKit

/* ---------------- chat list ---------------- */

struct ChatListView: View {
    @EnvironmentObject var social: SocialStore
    @EnvironmentObject var router: Router
    @State private var leaving: Chat?

    var body: some View {
        List {
            if social.chats.isEmpty {
                if social.chatsLoaded {
                    SocialEmpty(icon: "bubble.left.and.bubble.right", title: tr("Δεν έχεις μηνύματα ακόμα"), text: tr("Στείλε ένα τραγούδι σε έναν φίλο από το μενού του τραγουδιού → Κοινοποίηση → Αποστολή σε φίλο."))
                        .listRowBackground(Color.clear)
                } else {
                    ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear)
                }
            }
            ForEach(social.chats) { c in
                NavigationLink(value: Route.chat(c.id)) { ChatRow(chat: c) }
                    .listRowBackground(Color.clear)
                    .swipeActions(edge: .leading) {
                        Button { social.setMuted(c.id, !c.muted) } label: {
                            c.muted ? Label(tr("Κατάργηση σίγασης"), systemImage: "bell") : Label(tr("Σίγαση"), systemImage: "bell.slash")
                        }
                        .tint(.indigo)
                    }
                    .swipeActions(edge: .trailing) {
                        if c.isGroup {
                            Button(role: .destructive) { leaving = c } label: { Label(tr("Αποχώρηση"), systemImage: "rectangle.portrait.and.arrow.right") }
                        }
                        if c.unread > 0 {
                            Button { social.markRead(c.id, c.lastMessage?.id) } label: { Label(tr("Αναγνωσμένο"), systemImage: "envelope.open") }
                                .tint(Theme.accent)
                        }
                    }
                    .contextMenu {
                        Button { social.setMuted(c.id, !c.muted) } label: {
                            c.muted ? Label(tr("Κατάργηση σίγασης"), systemImage: "bell") : Label(tr("Σίγαση"), systemImage: "bell.slash")
                        }
                        if let o = c.other {
                            Button { router.go(.profile(o.id)) } label: { Label(tr("Προβολή προφίλ"), systemImage: "person.crop.circle") }
                        } else {
                            Button { router.go(.groupInfo(c.id)) } label: { Label(tr("Πληροφορίες ομάδας"), systemImage: "info.circle") }
                        }
                    }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .refreshable { await social.loadChats() }
        .task { await social.loadChats() }
        .confirmationDialog(tr("Αποχώρηση από την ομάδα;"), isPresented: Binding(get: { leaving != nil }, set: { if !$0 { leaving = nil } }), titleVisibility: .visible) {
            Button(tr("Αποχώρηση"), role: .destructive) {
                if let c = leaving { Task { _ = await social.removeMember(c.id, "me") } }
            }
        }
    }
}

struct ChatRow: View {
    @EnvironmentObject var social: SocialStore
    let chat: Chat

    var body: some View {
        HStack(spacing: 12) {
            if chat.isGroup && chat.imageUrl == nil {
                Image(systemName: "person.3.fill").font(.system(size: 17)).foregroundColor(.white)
                    .frame(width: 50, height: 50)
                    .background(Circle().fill(LinearGradient(colors: [seedColor(chat.id), Theme.accent], startPoint: .topLeading, endPoint: .bottomTrailing)))
            } else {
                Avatar(name: chat.name, path: chat.avatarPath, seed: chat.avatarSeed, size: 50)
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    Text(chat.name).font(.body.weight(chat.unread > 0 ? .bold : .medium)).foregroundColor(.white).lineLimit(1)
                    if chat.muted { Image(systemName: "bell.slash.fill").font(.caption2).foregroundColor(Theme.muted) }
                    Spacer(minLength: 4)
                    if let m = chat.lastMessage {
                        Text(chatTime(m.createdAt)).font(.caption).foregroundColor(chat.unread > 0 ? Theme.accent2 : Theme.muted)
                    }
                }
                HStack {
                    Text(chat.lastMessage.map { messagePreview($0, myId: social.myId) } ?? (chat.isGroup ? tr("\(chat.memberCount) μέλη") : ""))
                        .font(.subheadline)
                        .foregroundColor(chat.unread > 0 ? .white : Theme.muted)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if chat.unread > 0 {
                        Text("\(chat.unread)").font(.caption2.weight(.bold)).foregroundColor(.white)
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .background(Capsule().fill(chat.muted ? Theme.muted : Theme.accent))
                    }
                }
            }
        }
        .padding(.vertical, 3)
    }
}

/* ---------------- one chat ---------------- */

@MainActor
final class ChatModel: ObservableObject {
    @Published var chat: Chat?
    @Published var messages: [Message] = []
    @Published var reads: [ReadMark] = []
    @Published var loaded = false
    @Published var hasMore = false
    @Published var failed = false
    private var loadingOlder = false

    func load(_ social: SocialStore, _ id: String) async {
        if let c = try? await social.loadChat(id) { chat = c }
        do {
            let p = try await social.messages(id)
            messages = p.messages
            reads = p.reads
            hasMore = p.messages.count >= 60
            loaded = true
            failed = false
            social.markRead(id, messages.last?.id)
        } catch {
            failed = !loaded
            loaded = true
        }
    }

    func newer(_ social: SocialStore, _ id: String) async {
        guard loaded else { return }
        if let c = try? await social.loadChat(id) { chat = c }
        guard let p = try? await social.messages(id, after: messages.last?.id) else { return }
        reads = p.reads
        let have = Set(messages.map { $0.id })
        let new = p.messages.filter { !have.contains($0.id) }
        if !new.isEmpty {
            messages += new
            social.markRead(id, messages.last?.id)
        }
        // deletions of older messages show up on the next full load; refresh the visible tail
        if let full = try? await social.messages(id) {
            let byId = Dictionary(full.messages.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            for i in messages.indices { if let m = byId[messages[i].id], m != messages[i] { messages[i] = m } }
        }
    }

    func older(_ social: SocialStore, _ id: String) async {
        guard hasMore, !loadingOlder, let first = messages.first?.id else { return }
        loadingOlder = true
        defer { loadingOlder = false }
        guard let p = try? await social.messages(id, before: first) else { return }
        let have = Set(messages.map { $0.id })
        messages = p.messages.filter { !have.contains($0.id) } + messages
        hasMore = p.messages.count >= 60
    }

    func append(_ m: Message) {
        if !messages.contains(where: { $0.id == m.id }) { messages.append(m) }
    }

    func markDeleted(_ id: Int64) {
        if let i = messages.firstIndex(where: { $0.id == id }) {
            messages[i].kind = "deleted"
            messages[i].text = nil
        }
    }

    func member(_ id: String?) -> UserCard? {
        guard let id else { return nil }
        return chat?.members.first { $0.id == id } ?? (chat?.other?.id == id ? chat?.other : nil)
    }
}

struct ChatView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var social: SocialStore
    @EnvironmentObject var router: Router
    @EnvironmentObject var player: Player
    let chatId: String
    @StateObject private var model = ChatModel()
    @State private var text = ""
    @State private var pickSong = false
    @State private var pickPlaylist = false
    @State private var sending = false

    private var title: String { model.chat?.name ?? social.chat(chatId)?.name ?? "" }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 4) {
                    if model.hasMore {
                        ProgressView()
                            .padding(10)
                            .onAppear {
                                let first = model.messages.first?.id
                                Task {
                                    await model.older(social, chatId)
                                    if let first { proxy.scrollTo(first, anchor: .top) }
                                }
                            }
                    }
                    if model.loaded && model.messages.isEmpty {
                        SocialEmpty(icon: "hand.wave", title: tr("Πες ένα γεια ή στείλε ένα τραγούδι"))
                    }
                    ForEach(Array(model.messages.enumerated()), id: \.element.id) { i, m in
                        MessageRow(
                            message: m,
                            sender: model.member(m.senderId),
                            group: model.chat?.isGroup ?? false,
                            firstOfRun: i == 0 || model.messages[i - 1].senderId != m.senderId || model.messages[i - 1].kind == "system",
                            seen: seenText(for: m),
                            open: { openCard(m) },
                            delete: { delete(m) }
                        )
                        .id(m.id)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: model.messages.last?.id) { id in
                guard let id else { return }
                withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(id, anchor: .bottom) }
            }
        }
        .overlay {
            if !model.loaded { ProgressView() } else if model.failed { SocialEmpty(icon: "wifi.slash", title: tr("Δεν ήταν δυνατή η φόρτωση")) }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { inputBar }
        .background(Theme.bg)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Button {
                    if let o = model.chat?.other { router.go(.profile(o.id)) } else { router.go(.groupInfo(chatId)) }
                } label: {
                    HStack(spacing: 8) {
                        Avatar(name: title, path: model.chat?.avatarPath, seed: model.chat?.avatarSeed ?? chatId, size: 28)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(title).font(.subheadline.weight(.semibold)).foregroundColor(.white).lineLimit(1)
                            if let c = model.chat, c.isGroup {
                                Text(tr("\(c.memberCount) μέλη")).font(.caption2).foregroundColor(Theme.muted)
                            } else if let l = model.chat?.other.flatMap({ model.member($0.id)?.listening }), l.live {
                                Text(tr("Ακούει τώρα")).font(.caption2).foregroundColor(Theme.accent2)
                            }
                        }
                    }
                }
                .buttonStyle(.plain)
            }
            ToolbarItem(placement: .navigationBarTrailing) { jamMenu }
        }
        .task {
            social.openChat = chatId
            await model.load(social, chatId)
        }
        .onChange(of: social.tick) { _ in Task { await model.newer(social, chatId) } }
        .onDisappear { if social.openChat == chatId { social.openChat = nil } }
        .sheet(isPresented: $pickSong) {
            TrackPickerSheet(title: tr("Στείλε ένα τραγούδι")) { t in send(.track(t)) }
        }
        .sheet(isPresented: $pickPlaylist) {
            PlaylistPickerSheet { p in send(.playlist(p, cover: store.playlistCover(p))) }
        }
    }

    @ViewBuilder
    private var jamMenu: some View {
        Menu {
            if let j = model.chat?.jam, social.jam?.id != j.id {
                Button { Task { await social.joinJam(j.id) } } label: { Label(tr("Μπες στο Jam της ομάδας"), systemImage: "headphones") }
            }
            if social.jam != nil {
                Button {
                    Task {
                        if let c = model.chat, c.isGroup {
                            await social.inviteToJam(chatId: c.id)
                        } else if let o = model.chat?.other {
                            await social.inviteToJam(userIds: [o.id])
                        }
                    }
                } label: { Label(tr("Πρόσκληση στο Jam μου"), systemImage: "person.badge.plus") }
                Button { social.showJam = true } label: { Label(tr("Ρυθμίσεις Jam"), systemImage: "slider.horizontal.3") }
            } else {
                Button {
                    Haptics.tap()
                    Task {
                        if let c = model.chat, c.isGroup {
                            await social.startJam(chatId: c.id)
                        } else if let o = model.chat?.other {
                            await social.startJam(userIds: [o.id])
                        }
                    }
                } label: { Label(tr("Ξεκίνα ένα Jam"), systemImage: "person.2.wave.2") }
            }
            Divider()
            if let c = model.chat {
                Button { social.setMuted(c.id, !c.muted) } label: {
                    c.muted ? Label(tr("Κατάργηση σίγασης"), systemImage: "bell") : Label(tr("Σίγαση"), systemImage: "bell.slash")
                }
                if c.isGroup {
                    Button { router.go(.groupInfo(c.id)) } label: { Label(tr("Πληροφορίες ομάδας"), systemImage: "info.circle") }
                }
            }
        } label: {
            Image(systemName: social.jam != nil || model.chat?.jam != nil ? "person.2.wave.2.fill" : "person.2.wave.2")
        }
    }

    private var inputBar: some View {
        HStack(alignment: .bottom, spacing: 8) {
            Menu {
                Button { pickSong = true } label: { Label(tr("Στείλε ένα τραγούδι"), systemImage: "music.note") }
                Button { pickPlaylist = true } label: { Label(tr("Στείλε ένα playlist"), systemImage: "music.note.list") }
                if let t = player.current {
                    Button { send(.track(t)) } label: { Label(tr("Στείλε αυτό που παίζει"), systemImage: "play.circle") }
                }
            } label: {
                Image(systemName: "plus").font(.body.weight(.semibold)).foregroundColor(.white).glassCircle(size: 38)
            }
            TextField(tr("Μήνυμα…"), text: $text, axis: .vertical)
                .lineLimit(1...5)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .museGlass(RoundedRectangle(cornerRadius: 19, style: .continuous))
            if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button(action: sendText) {
                    Image(systemName: "arrow.up").font(.body.weight(.bold)).foregroundColor(.white)
                        .frame(width: 38, height: 38)
                        .background(Circle().fill(Theme.gradient))
                }
                .disabled(sending)
                .transition(.scale.combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: text.isEmpty)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Theme.bg.opacity(0.92))
    }

    private func sendText() {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !sending else { return }
        sending = true
        text = ""
        Task {
            if let m = await social.send(chatId, kind: "text", text: t) {
                model.append(m)
                Haptics.tap()
            } else {
                text = t
            }
            sending = false
        }
    }

    private func send(_ item: ShareItem) {
        Task {
            if let m = await social.send(chatId, kind: item.kind, ref: item.ref, meta: item.meta) {
                model.append(m)
                Haptics.success()
            }
        }
    }

    private func delete(_ m: Message) {
        Task { if await social.deleteMessage(chatId, m.id) { model.markDeleted(m.id) } }
    }

    /// "Seen" under my last message (1-on-1) / "Seen by N" (group).
    private func seenText(for m: Message) -> String? {
        let me = social.myId
        guard m.senderId == me, let lastMine = model.messages.last(where: { $0.senderId == me }), lastMine.id == m.id else { return nil }
        let seenBy = model.reads.filter { $0.userId != me && $0.lastRead >= m.id }
        if seenBy.isEmpty { return nil }
        if model.chat?.isGroup == true { return tr("Το είδαν \(seenBy.count)") }
        return tr("Το είδε")
    }

    private func openCard(_ m: Message) {
        openMessageCard(m, store: store, social: social, router: router)
    }
}

/// What tapping a card does: play the song, open the playlist / album / artist, join the Jam / group.
@MainActor
func openMessageCard(_ m: Message, store: Store, social: SocialStore, router: Router) {
    guard let ref = m.ref else { return }
    let lib = store.library
    switch m.kind {
    case "track":
        social.playTrack(ref, context: m.meta?.title ?? "")
    case "playlist":
        router.go(.playlist(ref))
    case "album":
        let title = fold(ref)
        let artist = m.meta?.subtitle.map { fold($0) }
        let all = lib.albums.values.filter { fold($0.title) == title }
        if let a = all.first(where: { artist == nil || fold($0.artist) == artist }) ?? all.first {
            router.go(.album(a.key))
        } else {
            store.showToast(tr("Το album δεν βρέθηκε"))
        }
    case "artist":
        let key = artistKey(ref)
        if lib.artists[key] != nil { router.go(.artist(key)) } else { store.showToast(tr("Ο καλλιτέχνης δεν βρέθηκε")) }
    case "jam":
        Task { await social.joinJam(ref) }
    case "group_invite":
        Task { if let c = await social.acceptGroup(ref) { router.go(.chat(c.id)) } }
    default:
        break
    }
}

/// One message: bubble (mine right, theirs left), card, system line or "deleted".
struct MessageRow: View {
    @EnvironmentObject var social: SocialStore
    @EnvironmentObject var router: Router
    let message: Message
    let sender: UserCard?
    let group: Bool
    let firstOfRun: Bool
    let seen: String?
    let open: () -> Void
    let delete: () -> Void

    var body: some View {
        let m = message
        let mine = m.senderId == social.myId
        if m.kind == "system" {
            Text(m.text ?? "").font(.caption).foregroundColor(Theme.muted).multilineTextAlignment(.center)
                .frame(maxWidth: .infinity).padding(.vertical, 6)
        } else {
            VStack(alignment: mine ? .trailing : .leading, spacing: 2) {
                if group && !mine && firstOfRun {
                    Text(sender?.name ?? "").font(.caption2.weight(.semibold)).foregroundColor(Theme.muted).padding(.leading, 40)
                }
                HStack(alignment: .bottom, spacing: 6) {
                    if mine { Spacer(minLength: 50) }
                    if group && !mine {
                        if firstOfRun, let s = sender {
                            Button { router.go(.profile(s.id)) } label: { Avatar(s, size: 28) }.buttonStyle(.plain)
                        } else {
                            Color.clear.frame(width: 28, height: 1)
                        }
                    }
                    bubble(m, mine: mine)
                    if !mine { Spacer(minLength: 50) }
                }
                if let seen {
                    Text(seen).font(.caption2).foregroundColor(Theme.muted)
                }
            }
            .padding(.top, firstOfRun ? 6 : 0)
        }
    }

    @ViewBuilder
    private func bubble(_ m: Message, mine: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        // Short text hugs; long text wraps up to ~72% of the screen (no fixed bubble width).
        let maxBubble = min(UIScreen.main.bounds.width * 0.72, 320)
        let body = VStack(alignment: .trailing, spacing: 4) {
            if m.kind == "deleted" {
                Label(tr("Το μήνυμα διαγράφηκε"), systemImage: "nosign").font(.subheadline.italic()).foregroundColor(.white.opacity(0.6))
            } else if m.isCard {
                Button(action: open) {
                    MessageCardBody(message: m, width: 240, actionTitle: action(m), action: action(m) == nil ? nil : open)
                }
                .buttonStyle(.plain)
            }
            if let t = m.text, !t.isEmpty, m.kind != "deleted" {
                ViewThatFits(in: .horizontal) {
                    Text(t).font(.body).foregroundColor(.white).textSelection(.enabled).fixedSize()
                    Text(t).font(.body).foregroundColor(.white).multilineTextAlignment(.leading).textSelection(.enabled)
                        .frame(maxWidth: maxBubble, alignment: .leading)
                }
            }
            Text(chatTime(m.createdAt)).font(.caption2).foregroundColor(.white.opacity(0.55))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(shape.fill(mine ? AnyShapeStyle(Theme.gradient) : AnyShapeStyle(Theme.card2)))
        .contentShape(shape)
        body.contextMenu {
            if let t = m.text, !t.isEmpty, m.kind != "deleted" {
                Button { UIPasteboard.general.string = t } label: { Label(tr("Αντιγραφή"), systemImage: "doc.on.doc") }
            }
            if m.isCard && m.kind != "deleted" {
                Button(action: open) { Label(tr("Άνοιγμα"), systemImage: "arrow.up.forward") }
            }
            if mine && m.kind != "deleted" {
                Button(role: .destructive, action: delete) { Label(tr("Διαγραφή"), systemImage: "trash") }
            }
        }
    }

    private func action(_ m: Message) -> String? {
        switch m.kind {
        case "jam": return social.jam?.id == m.ref ? tr("Είσαι μέσα") : tr("Μπες")
        case "group_invite": return social.chats.contains { $0.id == m.ref } ? nil : tr("Μπες")
        default: return nil
        }
    }
}

/* ---------------- group info ---------------- */

struct GroupInfoView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var social: SocialStore
    @EnvironmentObject var router: Router
    @EnvironmentObject var player: Player
    @Environment(\.dismiss) var dismiss
    let chatId: String
    @State private var chat: Chat?
    @State private var top: [TopTrack] = []
    @State private var renaming = false
    @State private var newName = ""
    @State private var inviting = false
    @State private var confirmLeave = false

    var body: some View {
        List {
            if let c = chat {
                Section {
                    VStack(spacing: 10) {
                        Image(systemName: "person.3.fill").font(.system(size: 34)).foregroundColor(.white)
                            .frame(width: 96, height: 96)
                            .background(Circle().fill(LinearGradient(colors: [seedColor(c.id), Theme.accent], startPoint: .topLeading, endPoint: .bottomTrailing)))
                        Text(c.name).font(.title2.weight(.bold)).foregroundColor(.white).multilineTextAlignment(.center)
                        Text(tr("Ομάδα") + " · " + tr("\(c.memberCount) μέλη")).font(.subheadline).foregroundColor(Theme.muted)
                        HStack(spacing: 12) {
                            actionButton(c.jam != nil && social.jam?.id != c.jam?.id ? tr("Μπες στο Jam") : "Jam", icon: "person.2.wave.2") {
                                Haptics.tap()
                                Task {
                                    if let j = c.jam, social.jam?.id != j.id { await social.joinJam(j.id) } else if social.jam == nil { await social.startJam(chatId: c.id) } else { social.showJam = true }
                                }
                            }
                            actionButton(tr("Πρόσκληση"), icon: "person.badge.plus") { inviting = true }
                            actionButton(c.muted ? tr("Ήχος") : tr("Σίγαση"), icon: c.muted ? "bell" : "bell.slash") {
                                social.setMuted(c.id, !c.muted)
                                chat?.muted.toggle()
                            }
                        }
                        .padding(.top, 4)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                }
                .listRowBackground(Color.clear)

                if !top.isEmpty {
                    Section(tr("Top 10 της ομάδας αυτόν τον μήνα")) {
                        let tracks = top.compactMap { store.library.byId[$0.trackId] }
                        ForEach(Array(tracks.enumerated()), id: \.element.id) { i, t in
                            TrackRow(track: t, number: i + 1, onTap: { player.playTrack(t, in: tracks, context: c.name) })
                        }
                    }
                    .listRowBackground(Color.clear)
                }

                Section(tr("Μέλη")) {
                    ForEach(c.members) { u in
                        NavigationLink(value: Route.profile(u.id)) { UserRow(user: u) }
                            .contextMenu { memberMenu(c, u) }
                            .swipeActions {
                                if c.isAdmin && u.id != social.myId {
                                    Button(role: .destructive) { Task { if await social.removeMember(c.id, u.id) { await reload() } } } label: { Label(tr("Αφαίρεση"), systemImage: "person.badge.minus") }
                                }
                            }
                    }
                    if !c.invited.isEmpty {
                        ForEach(c.invited) { u in
                            UserRow(user: u, subtitle: tr("Έχει προσκληθεί")).opacity(0.6)
                        }
                    }
                }
                .listRowBackground(Color.clear)

                Section {
                    if c.isAdmin {
                        Button { newName = c.name; renaming = true } label: { Label(tr("Μετονομασία ομάδας"), systemImage: "pencil") }
                    }
                    Button(role: .destructive) { confirmLeave = true } label: { Label(tr("Αποχώρηση από την ομάδα"), systemImage: "rectangle.portrait.and.arrow.right") }
                }
                .listRowBackground(Theme.card)
            } else {
                ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear)
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.bg)
        .navigationTitle(tr("Πληροφορίες ομάδας"))
        .navigationBarTitleDisplayMode(.inline)
        .task(id: social.tick) { await reload() }
        .refreshable { await reload() }
        .alert(tr("Μετονομασία ομάδας"), isPresented: $renaming) {
            TextField(tr("Όνομα ομάδας"), text: $newName)
            Button(tr("Αποθήκευση")) { Task { if await social.renameGroup(chatId, newName) { await reload() } } }
            Button(tr("Άκυρο"), role: .cancel) {}
        }
        .confirmationDialog(tr("Αποχώρηση από την ομάδα;"), isPresented: $confirmLeave, titleVisibility: .visible) {
            Button(tr("Αποχώρηση"), role: .destructive) {
                Task {
                    if await social.removeMember(chatId, "me") {
                        router.friends = []
                    }
                }
            }
        }
        .sheet(isPresented: $inviting) {
            UserPickerSheet(title: tr("Πρόσκληση στην ομάδα"), multiple: true, exclude: Set((chat?.members ?? []).map { $0.id } + (chat?.invited ?? []).map { $0.id })) { users in
                Task { if await social.inviteToGroup(chatId, users.map { $0.id }) { await reload() } }
            }
        }
        .playerInset()
    }

    private func reload() async {
        if let c = try? await social.loadChat(chatId) { chat = c }
        top = await social.chatTop(chatId)
    }

    @ViewBuilder
    private func memberMenu(_ c: Chat, _ u: UserCard) -> some View {
        Button { router.go(.profile(u.id)) } label: { Label(tr("Προβολή προφίλ"), systemImage: "person.crop.circle") }
        if let l = u.listening {
            Button { social.playTrack(l.trackId, context: u.name) } label: { Label(tr("Παίξε αυτό που ακούει"), systemImage: "play") }
        }
        if c.isAdmin && u.id != social.myId {
            Divider()
            Button {
                Task { if await social.setRole(c.id, u.id, admin: !u.isAdmin) { await reload() } }
            } label: {
                u.isAdmin ? Label(tr("Αφαίρεση διαχειριστή"), systemImage: "person.badge.minus") : Label(tr("Κάνε διαχειριστή"), systemImage: "star")
            }
            Button(role: .destructive) {
                Task { if await social.removeMember(c.id, u.id) { await reload() } }
            } label: { Label(tr("Αφαίρεση από την ομάδα"), systemImage: "person.fill.xmark") }
        }
    }

    private func actionButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: icon).font(.title3)
                Text(title).font(.caption2.weight(.semibold)).lineLimit(1)
            }
            .foregroundColor(.white)
            .frame(width: 92, height: 62)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.card2))
        }
        .buttonStyle(.borderless)
    }
}

/* ---------------- pickers ---------------- */

/// Pick friends (or anyone, by search): new message, new group, invites, collaborators.
struct UserPickerSheet: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var social: SocialStore
    @Environment(\.dismiss) var dismiss
    let title: String
    var multiple = true
    var exclude: Set<String> = []
    let onDone: ([UserCard]) -> Void
    @State private var query = ""
    @State private var results: [UserCard] = []
    @State private var picked: [UserCard] = []

    private var shown: [UserCard] {
        let base = query.trimmingCharacters(in: .whitespaces).isEmpty ? social.friends : results
        return base.filter { !exclude.contains($0.id) && $0.id != store.user?.id }
    }

    var body: some View {
        NavigationStack {
            List {
                if shown.isEmpty {
                    SocialEmpty(icon: "person.2", title: query.isEmpty ? tr("Ακολούθησε άτομα για να τα βρίσκεις εδώ") : tr("Δεν βρέθηκε κανείς"))
                        .listRowBackground(Color.clear)
                }
                ForEach(shown) { u in
                    Button {
                        if multiple {
                            if let i = picked.firstIndex(where: { $0.id == u.id }) { picked.remove(at: i) } else { picked.append(u) }
                            Haptics.tap()
                        } else {
                            dismiss()
                            onDone([u])
                        }
                    } label: {
                        HStack {
                            UserRow(user: u)
                            if multiple {
                                Image(systemName: picked.contains { $0.id == u.id } ? "checkmark.circle.fill" : "circle")
                                    .font(.title3)
                                    .foregroundColor(picked.contains { $0.id == u.id } ? Theme.accent2 : Theme.muted)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .listStyle(.plain)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: tr("Αναζήτηση ατόμων"))
            .autocorrectionDisabled()
            .task(id: query) {
                let q = query.trimmingCharacters(in: .whitespaces)
                guard !q.isEmpty else { return }
                try? await Task.sleep(nanoseconds: 250_000_000)
                if Task.isCancelled { return }
                results = await social.searchPeople(q)
            }
            .task { await social.loadFriends() }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("Άκυρο")) { dismiss() } }
                if multiple {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(picked.isEmpty ? tr("Τέλος") : tr("Τέλος (\(picked.count))")) {
                            dismiss()
                            if !picked.isEmpty { onDone(picked) }
                        }
                        .disabled(picked.isEmpty)
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

struct NewGroupSheet: View {
    @EnvironmentObject var social: SocialStore
    @EnvironmentObject var router: Router
    @Environment(\.dismiss) var dismiss
    @State private var name = ""
    @State private var members: [UserCard] = []
    @State private var picking = false
    @State private var busy = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(tr("Όνομα ομάδας"), text: $name)
                }
                Section {
                    Button { picking = true } label: { Label(tr("Προσθήκη μελών"), systemImage: "person.badge.plus") }
                    ForEach(members) { u in UserRow(user: u) }
                        .onDelete { members.remove(atOffsets: $0) }
                } footer: {
                    Text(tr("Οι φίλοι σου θα πάρουν πρόσκληση και μπαίνουν όταν την αποδεχτούν."))
                }
            }
            .navigationTitle(tr("Νέα ομάδα"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("Άκυρο")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("Δημιουργία")) {
                        busy = true
                        Task {
                            if let c = await social.createGroup(name, members.map { $0.id }) {
                                dismiss()
                                router.go(.chat(c.id))
                            }
                            busy = false
                        }
                    }
                    .disabled(busy || name.trimmingCharacters(in: .whitespaces).isEmpty || members.isEmpty)
                }
            }
            .sheet(isPresented: $picking) {
                UserPickerSheet(title: tr("Προσθήκη μελών"), multiple: true, exclude: Set(members.map { $0.id })) { users in
                    members += users
                }
            }
        }
        .presentationDetents([.large])
    }
}

/* ---------------- Send to… ---------------- */

/// Share → Send to friend: recent chats and friends, with an optional message.
struct SendToSheet: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var social: SocialStore
    @Environment(\.dismiss) var dismiss
    let item: ShareItem
    @State private var caption = ""
    @State private var query = ""
    @State private var results: [UserCard] = []
    @State private var sent = Set<String>()
    @State private var busy = Set<String>()

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 12) {
                        Cover(path: item.coverPath, seed: item.ref, size: 56, corner: item.kind == "artist" ? 28 : 6, circle: item.kind == "artist")
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title).font(.headline).foregroundColor(.white).lineLimit(1)
                            Text([cardKindName(item.kind), item.subtitle].filter { !$0.isEmpty }.joined(separator: " · ")).font(.subheadline).foregroundColor(Theme.muted).lineLimit(1)
                        }
                    }
                    TextField(tr("Πρόσθεσε ένα μήνυμα (προαιρετικό)"), text: $caption, axis: .vertical).lineLimit(1...3)
                }
                .listRowBackground(Theme.card)

                let q = fold(query.trimmingCharacters(in: .whitespaces))
                let chats = social.chats.filter { q.isEmpty || fold($0.name).contains(q) }
                if !chats.isEmpty {
                    Section(tr("Συνομιλίες")) {
                        ForEach(chats) { c in
                            row(key: "c:" + c.id, name: c.name, path: c.avatarPath, seed: c.avatarSeed, group: c.isGroup) {
                                await social.send(item, toChat: c.id, caption: caption)
                            }
                        }
                    }
                    .listRowBackground(Color.clear)
                }
                let dmIds = Set(social.chats.compactMap { $0.other?.id })
                let people = (q.isEmpty ? social.friends : results).filter { !dmIds.contains($0.id) && $0.id != store.user?.id }
                if !people.isEmpty {
                    Section(q.isEmpty ? tr("Φίλοι") : tr("Άτομα")) {
                        ForEach(people) { u in
                            row(key: "u:" + u.id, name: u.name, path: u.avatarUrl, seed: u.id, group: false) {
                                await social.send(item, toUser: u.id, caption: caption)
                            }
                        }
                    }
                    .listRowBackground(Color.clear)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.bg)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: tr("Αναζήτηση"))
            .autocorrectionDisabled()
            .task(id: query) {
                let q = query.trimmingCharacters(in: .whitespaces)
                guard !q.isEmpty else { return }
                try? await Task.sleep(nanoseconds: 250_000_000)
                if Task.isCancelled { return }
                results = await social.searchPeople(q)
            }
            .task {
                await social.loadFriends()
                if !social.chatsLoaded { await social.loadChats() }
            }
            .navigationTitle(tr("Αποστολή σε…"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button(tr("Τέλος")) { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func row(key: String, name: String, path: String?, seed: String, group: Bool, send: @escaping () async -> Bool) -> some View {
        HStack(spacing: 12) {
            if group && path == nil {
                Image(systemName: "person.3.fill").font(.system(size: 14)).foregroundColor(.white)
                    .frame(width: 40, height: 40).background(Circle().fill(seedColor(seed)))
            } else {
                Avatar(name: name, path: path, seed: seed, size: 40)
            }
            Text(name).foregroundColor(.white).lineLimit(1)
            Spacer()
            if sent.contains(key) {
                Label(tr("Στάλθηκε"), systemImage: "checkmark").font(.caption.weight(.bold)).foregroundColor(Theme.accent2)
            } else if busy.contains(key) {
                ProgressView()
            } else {
                Button(tr("Αποστολή")) {
                    busy.insert(key)
                    Task {
                        if await send() {
                            sent.insert(key)
                            Haptics.success()
                        }
                        busy.remove(key)
                    }
                }
                .font(.caption.weight(.bold))
                .foregroundColor(.black)
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(Capsule().fill(Color.white))
                .buttonStyle(.borderless)
            }
        }
    }
}
